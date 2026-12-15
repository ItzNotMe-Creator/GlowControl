import Foundation

/// Finds groups of two or three hand claps in microphone sound. It only looks at loudness over time;
/// no sound is kept. A clap is a short, bright crack that starts suddenly, dies out fast and clearly
/// stands out from what comes before, between and after it. Talking, music and applause do not.
struct ClapDetector {
    enum Event: Equatable {
        /// A clap was heard; the number is its place in the current group.
        case clap(Int)
        /// A finished group of exactly two or three claps.
        case group(Int)
    }

    /// 0 needs loud claps close by, 1 also hears soft ones.
    var sensitivity: Double {
        didSet { threshold = Self.threshold(for: sensitivity) }
    }

    private struct Candidate {
        var age = 0
        var high: Float
        var full: Float
        var tail: Float = 0
        let start: Int
        let before: Float
    }

    // One frame is 5 ms.
    private static let peakFrames = 4
    private static let tailStart = 19
    private static let candidateFrames = 24
    private static let groupEnd = 120
    private static let ringSize = 120

    private let frameLength: Int
    private let lowAlpha: Float
    private var threshold: Float
    private var low: Float = 0
    private var filled = 0
    private var highSum: Float = 0
    private var fullSum: Float = 0

    private var time = 0
    private var background: Float = 0.001
    private var recentHigh = [Float](repeating: 0, count: 4)
    private var ring = [Float](repeating: 0, count: ClapDetector.ringSize)
    private var candidate: Candidate?
    private var lastSound = 0
    private var count = 0
    private var spoiled = false
    private var peakHigh: Float = 0
    private var peakFull: Float = 0
    private var between: Float = 0

    init(sampleRate: Double, sensitivity: Double = 0.5) {
        frameLength = max(1, Int(sampleRate * 0.005))
        // Everything above about 1.2 kHz counts as bright.
        lowAlpha = Float(1 - exp(-2 * Double.pi * 1200 / sampleRate))
        self.sensitivity = sensitivity
        threshold = Self.threshold(for: sensitivity)
    }

    private static func threshold(for sensitivity: Double) -> Float {
        Float(0.05 * pow(0.002 / 0.05, min(1, max(0, sensitivity))))
    }

    mutating func process(_ samples: UnsafeBufferPointer<Float>) -> [Event] {
        var events: [Event] = []
        for sample in samples {
            low += lowAlpha * (sample - low)
            let high = sample - low
            highSum += high * high
            fullSum += sample * sample
            filled += 1
            if filled == frameLength {
                let length = Float(frameLength)
                frame(high: (highSum / length).squareRoot(), full: (fullSum / length).squareRoot(), events: &events)
                filled = 0
                highSum = 0
                fullSum = 0
            }
        }
        return events
    }

    private mutating func frame(high: Float, full: Float, events: inout [Event]) {
        time += 1
        let inGroup = count > 0 || spoiled
        if var current = candidate {
            current.age += 1
            if current.age <= Self.peakFrames {
                current.high = max(current.high, high)
                current.full = max(current.full, full)
            } else if current.age >= Self.tailStart {
                current.tail = max(current.tail, full)
            }
            if current.age == Self.candidateFrames {
                candidate = nil
                judge(current, events: &events)
            } else {
                candidate = current
            }
        } else if high > threshold, high > background * 5, high > 3 * (recentHigh.min() ?? 0) {
            // Skip the last two frames: they can already hold the start of this sound.
            let before = inGroup ? between : (ring.dropLast(2).max() ?? 0)
            candidate = Candidate(high: high, full: full, start: time, before: before)
        } else {
            between = max(between, ring[ring.count - 3])
            background += (high - background) * (high < background * 5 ? 0.02 : 0.004)
        }
        recentHigh.removeFirst()
        recentHigh.append(high)
        ring.removeFirst()
        ring.append(full)

        if count > 0 || spoiled, candidate == nil, time - lastSound > Self.groupEnd {
            if !spoiled, count == 2 || count == 3, between < peakFull * 0.3 {
                events.append(.group(count))
            }
            count = 0
            spoiled = false
        }
    }

    private mutating func judge(_ sound: Candidate, events: inout [Event]) {
        var isClap = sound.tail < sound.full * 0.35      // dies out fast
            && sound.high > sound.full * 0.45            // bright, unlike a door or a drum
            && sound.before < sound.full * 0.3           // stands out from what came before
        if count > 0 {
            isClap = isClap && sound.high > peakHigh / 4 && sound.high < peakHigh * 4
        }
        if isClap {
            if count == 0 {
                peakHigh = sound.high
                peakFull = sound.full
            }
            count += 1
            if !spoiled { events.append(.clap(count)) }
        } else {
            spoiled = true
        }
        lastSound = sound.start
        between = 0
        ring = [Float](repeating: 0, count: Self.ringSize)
    }
}
