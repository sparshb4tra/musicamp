import Foundation
import os

/// Winamp's equalizer, applied to Music's audio: preamp, ten peaking bands at Winamp's centre frequencies
/// (so the labels printed on every skin are true) and balance.
///
/// The main thread sets parameters; the audio thread picks them up at the start of each buffer and glides
/// towards them, so dragging a slider or flicking ON never clicks. Turning the EQ off glides every band back
/// to 0 dB, where a peaking filter is an exact pass-through.
final class EqualizerDSP {
    static let frequencies: [Double] = [60, 170, 310, 600, 1000, 3000, 6000, 12000, 14000, 16000]
    static let bandCount = 10
    private static let q = 1.2
    private static let glideSeconds = 0.04

    struct Params: Equatable {
        var enabled = false
        /// dB, -12...12.
        var preamp: Float = 0
        /// dB, -12...12; lanes 0..<10 are the bands.
        var bands = SIMD16<Float>()
        /// -1 (left only) ... 1 (right only).
        var balance: Float = 0
    }

    private let shared = OSAllocatedUnfairLock(initialState: Params())

    /// Main thread.
    func set(_ p: Params) { shared.withLock { $0 = p } }

    // MARK: Audio-thread state (allocated once, never resized)

    private var sampleRate = 48_000.0
    private var target = Params()
    private let db = UnsafeMutablePointer<Double>.allocate(capacity: bandCount)
    /// b0, b1, b2, a1, a2 per band (normalised by a0).
    private let coef = UnsafeMutablePointer<Double>.allocate(capacity: bandCount * 5)
    /// z1, z2 per band for left, then right.
    private let z = UnsafeMutablePointer<Double>.allocate(capacity: bandCount * 4)
    private var preGain = 1.0, leftGain = 1.0, rightGain = 1.0

    init() {
        db.initialize(repeating: 0, count: Self.bandCount)
        z.initialize(repeating: 0, count: Self.bandCount * 4)
        coef.initialize(repeating: 0, count: Self.bandCount * 5)
        for b in 0..<Self.bandCount { coef[b * 5] = 1 }
    }

    deinit {
        db.deallocate()
        coef.deallocate()
        z.deallocate()
    }

    /// Call before audio starts (or while it is stopped).
    func prepare(sampleRate: Double) {
        self.sampleRate = sampleRate > 0 ? sampleRate : 48_000
        z.update(repeating: 0, count: Self.bandCount * 4)
        for b in 0..<Self.bandCount { updateCoefficients(b) }
    }

    /// RBJ peaking EQ. A band too close to Nyquist (16 kHz at a 32 kHz rate) stays flat.
    private func updateCoefficients(_ b: Int) {
        let c = coef + b * 5
        let f0 = Self.frequencies[b]
        guard abs(db[b]) > 0.0005, f0 < sampleRate * 0.45 else {
            c[0] = 1; c[1] = 0; c[2] = 0; c[3] = 0; c[4] = 0
            return
        }
        let a = pow(10, db[b] / 40)
        let w0 = 2 * Double.pi * f0 / sampleRate
        let alpha = sin(w0) / (2 * Self.q)
        let cosw = cos(w0)
        let a0 = 1 + alpha / a
        c[0] = (1 + alpha * a) / a0
        c[1] = -2 * cosw / a0
        c[2] = (1 - alpha * a) / a0
        c[3] = -2 * cosw / a0
        c[4] = (1 - alpha / a) / a0
    }

    /// Processes one buffer. Input and output are separate; strides are in samples, so both interleaved and
    /// planar layouts work. `mono` (optional) receives (L + R) / 2 of the output for the visualiser.
    func process(frames: Int,
                 inL: UnsafePointer<Float>, inLStride: Int, inR: UnsafePointer<Float>, inRStride: Int,
                 outL: UnsafeMutablePointer<Float>, outLStride: Int, outR: UnsafeMutablePointer<Float>, outRStride: Int,
                 mono: UnsafeMutablePointer<Float>?) {
        guard frames > 0 else { return }
        if let p = shared.withLockIfAvailable({ $0 }) { target = p }

        // Glide every parameter a step towards its target for this buffer.
        let k = 1 - exp(-Double(frames) / (sampleRate * Self.glideSeconds))
        var active = 0
        var activeBands = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
        withUnsafeMutableBytes(of: &activeBands) { raw in
            let list = raw.bindMemory(to: Int.self)
            for b in 0..<Self.bandCount {
                let goal = target.enabled ? Double(max(-12, min(12, target.bands[b]))) : 0
                let old = db[b]
                let diff = goal - old
                db[b] = abs(diff) < 0.01 ? goal : old + diff * k
                if db[b] != old {
                    updateCoefficients(b)
                    if db[b] == 0 { (z + b * 4).update(repeating: 0, count: 4) }
                }
                if db[b] != 0 { list[active] = b; active += 1 }
            }
        }
        func glide(_ current: Double, _ goal: Double) -> Double { abs(goal - current) < 1e-4 ? goal : current + (goal - current) * k }
        let preGoal = target.enabled ? pow(10, Double(max(-12, min(12, target.preamp))) / 20) : 1
        let bal = Double(max(-1, min(1, target.balance)))
        let pre0 = preGain, l0 = leftGain, r0 = rightGain
        preGain = glide(preGain, preGoal)
        leftGain = glide(leftGain, bal > 0 ? 1 - bal : 1)
        rightGain = glide(rightGain, bal < 0 ? 1 + bal : 1)
        let n = Double(frames)
        let dPre = (preGain - pre0) / n, dL = (leftGain - l0) / n, dR = (rightGain - r0) / n

        var pre = pre0, gl = l0, gr = r0
        withUnsafeBytes(of: &activeBands) { raw in
            let list = raw.bindMemory(to: Int.self)
            for f in 0..<frames {
                pre += dPre; gl += dL; gr += dR
                var l = Double(inL[f * inLStride]) * pre
                var r = Double(inR[f * inRStride]) * pre
                for i in 0..<active {
                    let b = list[i]
                    let c = coef + b * 5, s = z + b * 4
                    let yl = c[0] * l + s[0]
                    s[0] = c[1] * l - c[3] * yl + s[1]
                    s[1] = c[2] * l - c[4] * yl
                    l = yl
                    let yr = c[0] * r + s[2]
                    s[2] = c[1] * r - c[3] * yr + s[3]
                    s[3] = c[2] * r - c[4] * yr
                    r = yr
                }
                let ol = Self.softClip(l * gl), or = Self.softClip(r * gr)
                outL[f * outLStride] = ol
                outR[f * outRStride] = or
                mono?[f] = (ol + or) * 0.5
            }
        }
    }

    /// Transparent up to -0.9 dBFS, then rounds off towards full scale instead of clipping hard.
    @inline(__always) private static func softClip(_ x: Double) -> Float {
        let a = abs(x)
        guard a > 0.9 else { return Float(x) }
        let y = 0.9 + 0.1 * tanh((a - 0.9) / 0.1)
        return Float(x < 0 ? -y : y)
    }
}
