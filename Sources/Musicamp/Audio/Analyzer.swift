import Accelerate
import Foundation

/// Turns the newest samples into Winamp's main-window visualizer data: 19 spectrum bars (0-16 rows, with falling peaks)
/// and a 76-point oscilloscope (rows 0-15).
final class Analyzer {
    static let barCount = 19
    static let scopeWidth = 76

    private let n = 2048
    private let log2n = vDSP_Length(11)
    private let setup: FFTSetup
    private var window: [Float]
    private var samples: [Float]
    private var windowed: [Float]
    private var real: [Float]
    private var imag: [Float]
    private var magnitudes: [Float]
    private var bandBins: [(Int, Int)] = []
    private var bandTilt: [Float] = []
    private var bandSampleRate: Double = 0

    private(set) var bars = [Float](repeating: 0, count: barCount)
    private(set) var peaks = [Float](repeating: 0, count: barCount)
    private var peakVelocity = [Float](repeating: 0, count: barCount)
    private(set) var scope = [Int](repeating: 8, count: scopeWidth)
    private(set) var hasScope = false

    init() {
        setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
        window = [Float](repeating: 0, count: n)
        vDSP_hann_window(&window, vDSP_Length(n), Int32(vDSP_HANN_NORM))
        samples = [Float](repeating: 0, count: n)
        windowed = [Float](repeating: 0, count: n)
        real = [Float](repeating: 0, count: n / 2)
        imag = [Float](repeating: 0, count: n / 2)
        magnitudes = [Float](repeating: 0, count: n / 2)
    }

    deinit { vDSP_destroy_fftsetup(setup) }

    /// Log-spaced bands from 40 Hz to 16 kHz, each at least one FFT bin wide.
    private func prepareBands(sampleRate: Double) {
        guard sampleRate != bandSampleRate else { return }
        bandSampleRate = sampleRate
        let binHz = sampleRate / Double(n)
        let lo = 40.0, hi = min(16_000.0, sampleRate / 2 - binHz)
        bandBins = []
        bandTilt = []
        var lastHigh = 0
        for b in 0..<Self.barCount {
            let f0 = lo * pow(hi / lo, Double(b) / Double(Self.barCount))
            let f1 = lo * pow(hi / lo, Double(b + 1) / Double(Self.barCount))
            var a = max(1, Int((f0 / binHz).rounded(.down)))
            a = max(a, lastHigh)
            let z = max(a + 1, Int((f1 / binHz).rounded(.up)))
            bandBins.append((a, min(z, n / 2)))
            lastHigh = z
            // Music has far less energy up top; tilt +3 dB/octave around 1 kHz so treble bars still move.
            bandTilt.append(Float(3 * log2(sqrt(f0 * f1) / 1000)))
        }
    }

    /// Fixed bars for `--render` snapshots.
    func injectDemoBars() {
        bars = [9, 13, 15, 12, 10, 11, 8, 9, 7, 8, 6, 7, 5, 6, 4, 5, 3, 2, 1]
        peaks = bars.map { min(16, $0 + 2) }
    }

    /// `live` means real audio is arriving; otherwise bars fall back to zero.
    func update(ring: SampleRing, sampleRate: Double, dt: Double, live: Bool) {
        let dt = Float(min(max(dt, 0), 0.1))
        var target = [Float](repeating: 0, count: Self.barCount)
        if live {
            prepareBands(sampleRate: sampleRate)
            ring.latest(into: &samples)
            vDSP_vmul(samples, 1, window, 1, &windowed, 1, vDSP_Length(n))
            real.withUnsafeMutableBufferPointer { re in
                imag.withUnsafeMutableBufferPointer { im in
                    var split = DSPSplitComplex(realp: re.baseAddress!, imagp: im.baseAddress!)
                    windowed.withUnsafeBufferPointer { w in
                        w.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: n / 2) { vDSP_ctoz($0, 2, &split, 1, vDSP_Length(n / 2)) }
                    }
                    vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                    vDSP_zvabs(&split, 1, &magnitudes, 1, vDSP_Length(n / 2))
                }
            }
            // zrip doubles the spectrum; with a normalised Hann window a full-scale sine reads ~n/2 here.
            let norm = Float(n) / 2
            for b in 0..<Self.barCount {
                let (a, z) = bandBins[b]
                var m: Float = 0
                for i in a..<z { m = max(m, magnitudes[i]) }
                let db = 20 * log10(m / norm + 1e-9) + bandTilt[b]
                target[b] = max(0, min(16, (db + 62) / 52 * 16))
            }
            // Oscilloscope: the newest ~12 ms, centered on row 8.
            let span = min(n, Int(sampleRate * 0.012))
            let start = n - span
            for x in 0..<Self.scopeWidth {
                let s = samples[start + x * span / Self.scopeWidth]
                scope[x] = max(0, min(15, Int((8 - s * 10).rounded())))
            }
            hasScope = true
        } else {
            hasScope = false
        }

        for b in 0..<Self.barCount {
            bars[b] = target[b] > bars[b] ? target[b] : max(target[b], bars[b] - 40 * dt)
            if bars[b] >= peaks[b] {
                peaks[b] = bars[b]
                peakVelocity[b] = 0
            } else {
                peakVelocity[b] += 24 * dt
                peaks[b] = max(0, peaks[b] - peakVelocity[b] * dt)
            }
        }
    }
}
