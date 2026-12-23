import AppKit
import AudioToolbox
import CoreAudio
import os

/// Mono samples for the visualiser, newest last. Written on the audio thread, read on the main thread.
final class SampleRing {
    private var buffer: [Float]
    private var write = 0
    private let lock = OSAllocatedUnfairLock()
    private(set) var lastSignal: TimeInterval = 0

    init(capacity: Int) { buffer = [Float](repeating: 0, count: capacity) }

    func append(_ samples: UnsafePointer<Float>, frames: Int, stride: Int = 1, mix second: UnsafePointer<Float>? = nil, secondStride: Int = 1) {
        var loud = false
        lock.lock()
        buffer.withUnsafeMutableBufferPointer { buf in
            for f in 0..<frames {
                var s = samples[f * stride]
                if let second { s = (s + second[f * secondStride]) * 0.5 }
                if abs(s) > 1e-6 { loud = true }
                buf[write] = s
                write = write + 1 == buf.count ? 0 : write + 1
            }
        }
        lock.unlock()
        if loud { lastSignal = ProcessInfo.processInfo.systemUptime }
    }

    /// Copies the newest `out.count` samples into `out`.
    func latest(into out: inout [Float]) {
        lock.lock()
        let n = min(out.count, buffer.count)
        var r = (write - n + buffer.count) % buffer.count
        for i in 0..<n {
            out[i] = buffer[r]
            r = (r + 1) % buffer.count
        }
        lock.unlock()
    }
}

/// Music's audio, through Musicamp. A Core Audio process tap on the Music app (macOS 14.2+) feeds the visualiser.
/// While the equalizer or balance is in use, the tap also mutes Music's own output and Musicamp plays the processed
/// signal on the same output device instead. Nothing is recorded, and if Musicamp quits or crashes macOS drops the
/// tap and Music plays exactly as before.
final class AudioEngine {
    let ring = SampleRing(capacity: 8192)
    let dsp = EqualizerDSP()
    private(set) var sampleRate: Double = 48_000
    private(set) var isRunning = false
    private(set) var isProcessing = false

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var tapDescription: CATapDescription?
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let ioQueue = DispatchQueue(label: "musicamp.audio", qos: .userInteractive)
    private let route = OSAllocatedUnfairLock(initialState: false)
    private var outputListener: AudioObjectPropertyListenerBlock?
    private static let scratchFrames = 16_384
    private let scratch = UnsafeMutablePointer<Float>.allocate(capacity: scratchFrames)

    enum EngineError: Error { case musicNotRunning, osStatus(String, OSStatus) }

    deinit { scratch.deallocate() }

    func start(processing: Bool) throws {
        stop()
        let description: CATapDescription
        if #available(macOS 26.0, *) {
            // Follows Music by bundle ID, so the tap survives Music quitting and relaunching.
            description = CATapDescription(stereoMixdownOfProcesses: [])
            description.bundleIDs = [MusicController.bundleID]
            description.isProcessRestoreEnabled = true
        } else {
            let objects = NSRunningApplication.runningApplications(withBundleIdentifier: MusicController.bundleID)
                .compactMap { Self.processObject(for: $0.processIdentifier) }
            guard !objects.isEmpty else { throw EngineError.musicNotRunning }
            description = CATapDescription(stereoMixdownOfProcesses: objects)
        }
        description.uuid = UUID()
        description.name = "Musicamp"
        description.isPrivate = true
        description.muteBehavior = processing ? .mutedWhenTapped : .unmuted
        try check("create tap", AudioHardwareCreateProcessTap(description, &tapID))
        tapDescription = description

        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        try check("tap format", AudioObjectGetPropertyData(tapID, &addr, 0, nil, &size, &format))
        guard format.mFormatFlags & kAudioFormatFlagIsFloat != 0, format.mBitsPerChannel == 32 else {
            throw EngineError.osStatus("tap format is not 32-bit float", -1)
        }
        let tapChannels = max(1, Int(format.mChannelsPerFrame))
        let tapInterleaved = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0

        let outputUID = try Self.defaultOutputUID()
        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Musicamp",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true, kAudioSubTapUIDKey: description.uuid.uuidString]],
        ]
        try check("aggregate device", AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateID))

        var rate = Float64(0)
        size = UInt32(MemoryLayout<Float64>.size)
        addr.mSelector = kAudioDevicePropertyNominalSampleRate
        if AudioObjectGetPropertyData(aggregateID, &addr, 0, nil, &size, &rate) != noErr || rate <= 0 { rate = format.mSampleRate }
        sampleRate = rate > 0 ? rate : 48_000
        dsp.prepare(sampleRate: sampleRate)
        route.withLock { $0 = processing }
        isProcessing = processing

        let ring = self.ring, dsp = self.dsp, route = self.route, scratch = self.scratch
        var routing = processing
        try check("io proc", AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, ioQueue) { _, input, _, output, _ in
            let ins = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            let outs = UnsafeMutableAudioBufferListPointer(output)
            if let r = route.withLockIfAvailable({ $0 }) { routing = r }

            // The tap's stream comes after any input streams of the output device itself.
            guard let tap = Self.channels(ins, last: tapChannels, interleaved: tapInterleaved) else { return }
            var frames = tap.frames
            if !routing {
                ring.append(tap.left, frames: frames, stride: tap.leftStride, mix: tap.right, secondStride: tap.rightStride)
                return
            }
            for b in outs { if let d = b.mData { memset(d, 0, Int(b.mDataByteSize)) } }
            guard let out = Self.outputChannels(outs) else { return }
            frames = min(frames, out.frames)
            var done = 0
            while done < frames {
                let n = min(Self.scratchFrames, frames - done)
                dsp.process(frames: n,
                            inL: tap.left + done * tap.leftStride, inLStride: tap.leftStride,
                            inR: tap.right + done * tap.rightStride, inRStride: tap.rightStride,
                            outL: out.left + done * out.leftStride, outLStride: out.leftStride,
                            outR: out.right + done * out.rightStride, outRStride: out.rightStride,
                            mono: scratch)
                if out.mono { // One-channel device: left holds the mix.
                    for f in 0..<n { out.left[(done + f) * out.leftStride] = scratch[f] }
                }
                ring.append(scratch, frames: n)
                done += n
            }
        })
        try check("start", AudioDeviceStart(aggregateID, procID))
        isRunning = true
        watchOutputDevice()
    }

    /// Switches between listening only and replacing Music's output with the processed signal, without
    /// rebuilding the tap. The order leaves a few milliseconds of overlap rather than a gap.
    func setProcessing(_ on: Bool) throws {
        guard isRunning, on != isProcessing, let description = tapDescription else { return }
        if on { route.withLock { $0 = true } }
        description.muteBehavior = on ? .mutedWhenTapped : .unmuted
        var ref: Unmanaged<CATapDescription> = .passUnretained(description)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyDescription, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let status = AudioObjectSetPropertyData(tapID, &addr, 0, nil, UInt32(MemoryLayout<Unmanaged<CATapDescription>>.size), &ref)
        if !on { route.withLock { $0 = false } }
        if status != noErr {
            try start(processing: on)
            return
        }
        isProcessing = on
    }

    func stop() {
        if aggregateID != kAudioObjectUnknown {
            if let procID {
                AudioDeviceStop(aggregateID, procID)
                AudioDeviceDestroyIOProcID(aggregateID, procID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        procID = nil
        tapDescription = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
        isRunning = false
        isProcessing = false
    }

    // MARK: Buffer layout

    private struct Channels {
        var left: UnsafeMutablePointer<Float>, leftStride: Int
        var right: UnsafeMutablePointer<Float>, rightStride: Int
        var frames: Int
        var mono = false
    }

    /// The last `count` channels of the input list as left/right (a mono tap feeds both sides).
    private static func channels(_ list: UnsafeMutableAudioBufferListPointer, last count: Int, interleaved: Bool) -> Channels? {
        guard let lastBuffer = list.last, let data = lastBuffer.mData else { return nil }
        if interleaved || count == 1 {
            let n = max(1, Int(lastBuffer.mNumberChannels))
            let p = data.assumingMemoryBound(to: Float.self)
            return Channels(left: p, leftStride: n, right: n > 1 ? p + 1 : p, rightStride: n, frames: Int(lastBuffer.mDataByteSize) / (4 * n))
        }
        guard list.count >= 2, let l = list[list.count - 2].mData else { return nil }
        return Channels(left: l.assumingMemoryBound(to: Float.self), leftStride: 1, right: data.assumingMemoryBound(to: Float.self), rightStride: 1,
                        frames: Int(lastBuffer.mDataByteSize) / 4)
    }

    /// The first two output channels, whichever way the device lays them out.
    private static func outputChannels(_ list: UnsafeMutableAudioBufferListPointer) -> Channels? {
        guard let first = list.first, let data = first.mData else { return nil }
        let n = max(1, Int(first.mNumberChannels))
        let p = data.assumingMemoryBound(to: Float.self)
        let frames = Int(first.mDataByteSize) / (4 * n)
        if n >= 2 { return Channels(left: p, leftStride: n, right: p + 1, rightStride: n, frames: frames) }
        if list.count >= 2, let r = list[1].mData {
            return Channels(left: p, leftStride: 1, right: r.assumingMemoryBound(to: Float.self), rightStride: 1, frames: frames)
        }
        // Mono device: process into the scratch-backed right channel and copy the mix to left afterwards.
        return Channels(left: p, leftStride: 1, right: p, rightStride: 1, frames: frames, mono: true)
    }

    // MARK: Devices

    /// Rebuilds everything when the output device changes (headphones plugged in, AirPods connected, ...).
    private func watchOutputDevice() {
        guard outputListener == nil else { return }
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self, self.isRunning else { return }
            try? self.start(processing: self.isProcessing)
        }
        outputListener = block
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, .main, block)
    }

    private func check(_ what: String, _ status: OSStatus) throws {
        guard status == noErr else {
            stop()
            throw EngineError.osStatus(what, status)
        }
    }

    static func processObject(for pid: pid_t) -> AudioObjectID? {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var p = pid
        var obj = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, UInt32(MemoryLayout<pid_t>.size), &p, &size, &obj)
        return status == noErr && obj != kAudioObjectUnknown ? obj : nil
    }

    static func defaultOutputUID() throws -> String {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &device)
        guard status == noErr else { throw EngineError.osStatus("default output", status) }
        addr.mSelector = kAudioDevicePropertyDeviceUID
        var uid: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        status = AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &uid)
        guard status == noErr, let uid else { throw EngineError.osStatus("device uid", status) }
        return uid.takeRetainedValue() as String
    }
}
