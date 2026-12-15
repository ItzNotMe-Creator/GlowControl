// Checks ClapDetector on generated sounds. Runs on the Mac build machine; no microphone or lights involved.
//   swiftc -O GlowControl/ClapDetector.swift Tests/main.swift -o claptest && ./claptest
import Foundation

struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

struct Sounds {
    var rng: Seeded
    let rate: Double

    mutating func random(_ range: ClosedRange<Double>) -> Double { Double.random(in: range, using: &rng) }

    mutating func gauss() -> Double {
        (-2 * log(random(1e-12...1))).squareRoot() * cos(2 * .pi * random(0...1))
    }

    mutating func noise(_ seconds: Double, _ level: Double) -> [Double] {
        (0..<Int(seconds * rate)).map { _ in gauss() * level }
    }

    func add(_ sound: [Double], to track: inout [Double], at time: Double) {
        let start = Int(time * rate)
        for (k, value) in sound.enumerated() where start + k >= 0 && start + k < track.count { track[start + k] += value }
    }

    /// A noise burst through a band-pass filter with a short echo.
    mutating func burst(_ level: Double, _ pitch: Double, _ decay: Double, echo: Double = 0.1, echoDecay: Double = 0.09) -> [Double] {
        let w = 2 * Double.pi * pitch / rate, al = sin(w) / 1.2
        let b0 = al / (1 + al), a1 = -2 * cos(w) / (1 + al), a2 = (1 - al) / (1 + al)
        var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
        var out: [Double] = []
        for k in 0..<Int(0.45 * rate) {
            let t = Double(k) / rate
            let n = gauss() * min(1, t / 0.001) * (exp(-t / decay) + echo * exp(-t / echoDecay))
            let y = b0 * (n - x2) - a1 * y1 - a2 * y2
            (x2, x1, y2, y1) = (x1, n, y1, y)
            out.append(y)
        }
        let peak = out.map(abs).max() ?? 1
        return out.map { $0 / peak * level }
    }

    mutating func clap(_ level: Double) -> [Double] {
        burst(level * random(0.7...1.3), random(1300...2600), random(0.006...0.014), echo: random(0.03...0.15), echoDecay: random(0.05...0.12))
    }

    mutating func claps(_ times: [Double], _ level: Double, background: Double = 0.002) -> [Double] {
        var track = noise((times.last ?? 0) + 1.2, background)
        for time in times { add(clap(level), to: &track, at: time) }
        return track
    }

    mutating func speech(_ seconds: Double, _ level: Double) -> [Double] {
        var track = noise(seconds, 0.002)
        var t = 0.3
        while t < seconds - 0.5 {
            let length = random(0.1...0.25), pitch = random(110...230)
            if random(0...1) < 0.6 { add(burst(level * 0.5, 3500, 0.012, echo: 0), to: &track, at: t - 0.03) }
            let syllable = (0..<Int(length * rate)).map { k -> Double in
                let u = Double(k) / rate
                let voice = (1..<14).reduce(0.0) { $0 + sin(2 * .pi * pitch * Double($1) * u) / Double($1) }
                return level * 0.4 * min(1, u / 0.02, (length - u) / 0.04) * voice
            }
            add(syllable, to: &track, at: t)
            t += length + [0.04, 0.08, 0.3].randomElement(using: &rng)!
        }
        return track
    }

    mutating func music(_ seconds: Double, _ level: Double, bpm: Double) -> [Double] {
        var track = noise(seconds, 0.002)
        var t = 0.2, i = 0
        while t < seconds - 0.3 {
            if i % 4 == 0 {
                add((0..<Int(0.3 * rate)).map { level * exp(-Double($0) / rate / 0.09) * sin(2 * .pi * 55 * Double($0) / rate) }, to: &track, at: t)
            }
            if i % 4 == 2 { add(burst(level, 1800, 0.05), to: &track, at: t) }
            add(burst(level * 0.4, 8000, 0.02, echo: 0), to: &track, at: t)
            t += 30 / bpm
            i += 1
        }
        return track
    }
}

var total = 0, missed = 0, clapTracks = 0, falseAlarms = 0
func check(_ name: String, _ track: [Double], rate: Double, buffer: Int, expect: [Int]) {
    var detector = ClapDetector(sampleRate: rate)
    let samples = track.map { Float($0) }
    var groups: [Int] = []
    var start = 0
    while start < samples.count {
        let end = min(samples.count, start + buffer)
        samples[start..<end].withUnsafeBufferPointer { part in
            for case .group(let count) in detector.process(part) { groups.append(count) }
        }
        start = end
    }
    total += 1
    if !expect.isEmpty { clapTracks += 1 }
    if groups != expect {
        // Reacting wrongly is worse than missing a very soft clap.
        if groups.isEmpty { missed += 1 } else { falseAlarms += 1 }
        print("\(groups.isEmpty ? "MISSED" : "WRONG") \(name) @\(Int(rate)): expected \(expect), got \(groups)")
    }
}

for seed in 1...6 {
    let rate = seed % 2 == 0 ? 44100.0 : 48000.0
    let buffer = seed % 3 == 0 ? 4800 : 1024
    var s = Sounds(rng: Seeded(state: UInt64(seed)), rate: rate)
    func run(_ name: String, _ track: [Double], _ expect: [Int]) { check("\(name) seed \(seed)", track, rate: rate, buffer: buffer, expect: expect) }
    for gap in [0.18, 0.3, 0.45, 0.55] {
        for level in [0.08, 0.12, 0.4, 0.9] {
            run("2 claps gap \(gap) level \(level)", s.claps([0.8, 0.8 + gap], level), [2])
            run("3 claps gap \(gap) level \(level)", s.claps([0.8, 0.8 + gap, 0.8 + 2 * gap], level), [3])
        }
    }
    run("1 clap", s.claps([0.8], 0.4), [])
    run("4 claps", s.claps([0.8, 1.1, 1.4, 1.7], 0.4), [])
    run("2 slow claps", s.claps([0.8, 1.8], 0.4), [])
    var applause: [Double] = []
    for _ in 0..<60 { applause.append(s.random(0.3...5)) }
    run("applause", s.claps(applause.sorted(), 0.3), [])
    run("silence", s.noise(3, 0.002), [])
    run("wind", s.noise(3, 0.03), [])
    var door = s.noise(2.5, 0.002)
    for time in [0.8, 1.2] { s.add(s.burst(0.8, 180, 0.05, echo: 0.2), to: &door, at: time) }
    run("door", door, [])
    for level in [0.1, 0.2, 0.4, 0.6] { run("talking \(level)", s.speech(6, level), []) }
    for bpm in [80.0, 100, 120, 140, 174] { run("music \(bpm)", s.music(8, s.random(0.1...0.6), bpm: bpm), []) }
    var quietMusic = s.music(4, 0.04, bpm: 120)
    for time in [1.6, 1.95] { s.add(s.clap(0.5), to: &quietMusic, at: time) }
    run("2 claps over quiet music", quietMusic, [2])
    var quietTalk = s.speech(5, 0.05)
    for time in [2.0, 2.35] { s.add(s.clap(0.6), to: &quietTalk, at: time) }
    run("2 claps over soft talking", quietTalk, [2])
}
print("\(total - missed - falseAlarms) of \(total) clap checks passed, \(missed) missed, \(falseAlarms) wrong")
exit(falseAlarms == 0 && missed * 50 <= clapTracks ? 0 : 1)
