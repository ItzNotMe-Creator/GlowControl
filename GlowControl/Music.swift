import AVFoundation
import UIKit
import SwiftUI

/// Listens to the microphone and reports loudness and bass energy for each audio buffer.
/// Sound is analysed in memory only; nothing is recorded or sent anywhere.
final class SoundListener {
    private let engine = AVAudioEngine()
    private var low: Float = 0

    enum Failure: LocalizedError {
        case noMicrophone
        var errorDescription: String? { "No microphone input is available." }
    }

    /// Called on the audio thread with (loudness RMS, bass RMS).
    var onBuffer: ((Float, Float) -> Void)?

    /// Called on the audio thread with the raw samples and their sample rate.
    var onSamples: ((UnsafeBufferPointer<Float>, Double) -> Void)?

    func start() throws {
        let session = AVAudioSession.sharedInstance()
        // Mix with others so Spotify or YouTube on this iPhone keeps playing.
        try session.setCategory(.playAndRecord, mode: .measurement, options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
        try session.setActive(true)
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw Failure.noMicrophone }
        // One-pole low-pass at about 150 Hz isolates kick drums and bass.
        let alpha = Float(1 - exp(-2 * Double.pi * 150 / format.sampleRate))
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let self, let samples = buffer.floatChannelData?[0] else { return }
            let count = Int(buffer.frameLength)
            guard count > 0 else { return }
            self.onSamples?(UnsafeBufferPointer(start: samples, count: count), format.sampleRate)
            var total: Float = 0
            var bass: Float = 0
            var low = self.low
            for index in 0..<count {
                let sample = samples[index]
                total += sample * sample
                low += alpha * (sample - low)
                bass += low * low
            }
            self.low = low
            self.onBuffer?((total / Float(count)).squareRoot(), (bass / Float(count)).squareRoot())
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
    }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

/// Makes the lights dance to sound picked up by the iPhone's microphone.
@MainActor
final class MusicController: ObservableObject {
    enum Mode: String, CaseIterable, Identifiable {
        case pulse = "Pulse"
        case beat = "Beat"
        case spectrum = "Spectrum"
        case party = "Party"

        var id: String { rawValue }

        var symbol: String {
            switch self {
            case .pulse: "waveform.path"
            case .beat: "metronome.fill"
            case .spectrum: "rainbow"
            case .party: "party.popper.fill"
            }
        }

        var detail: String {
            switch self {
            case .pulse: "Brightness follows the volume"
            case .beat: "Next color on every beat"
            case .spectrum: "Quiet is blue, loud is red"
            case .party: "Random flash on each beat"
            }
        }
    }

    @Published private(set) var listening = false
    @Published private(set) var level = 0.0
    @Published private(set) var beats = 0
    @Published private(set) var color = RGB(r: 0, g: 200, b: 255)
    @Published private(set) var brightness = 50
    @Published private(set) var problem: String?
    @Published var mode = Mode.beat
    /// 0 is calm, 1 reacts to the quietest sounds.
    @Published var sensitivity = 0.6

    private let listener = SoundListener()
    private var sender: LAN.Sender?
    private var bassAverage: Float = 0
    private var lastBeat = Date.distantPast
    private var hue = 0.55
    private var punch = 0.0
    private var lastSent: (color: RGB, level: Int)?
    private var lastSendTime = Date.distantPast
    private let beatColors: [RGB] = [
        RGB(r: 255, g: 0, b: 90), RGB(r: 0, g: 200, b: 255), RGB(r: 255, g: 200, b: 0),
        RGB(r: 140, g: 0, b: 255), RGB(r: 0, g: 255, b: 120), RGB(r: 255, g: 90, b: 0)
    ]

    func start(ip: String) async {
        guard !listening else { return }
        guard await AVAudioApplication.requestRecordPermission() else {
            problem = "Allow the microphone for Glow Control in Settings → Privacy & Security → Microphone."
            return
        }
        do {
            sender = try LAN.Sender(ip: ip)
            listener.onBuffer = { [weak self] loudness, bass in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.process(loudness: loudness, bass: bass) }
                }
            }
            try listener.start()
            listening = true
            problem = nil
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        } catch {
            listener.onBuffer = nil
            sender = nil
            problem = error.localizedDescription
        }
    }

    func stop() {
        guard listening else { return }
        listener.onBuffer = nil
        listener.stop()
        listening = false
        level = 0
        sender = nil
        lastSent = nil
    }

    private func process(loudness: Float, bass: Float) {
        guard listening else { return }
        // Loudness in dB mapped onto 0…1; higher sensitivity lowers the floor.
        let decibels = 20 * log10(Double(max(loudness, 0.000_001)))
        let floor = -62 + 26 * (1 - sensitivity)
        let target = min(1, max(0, (decibels - floor) / 42))
        level = target > level ? target : level * 0.88 + target * 0.12

        // A beat is a bass burst well above the recent bass average.
        let threshold = Float(1.35 + 0.7 * (1 - sensitivity))
        let isBeat = bass > bassAverage * threshold && bass > 0.004 && Date.now.timeIntervalSince(lastBeat) > 0.22
        bassAverage = bassAverage == 0 ? bass : bassAverage * 0.95 + bass * 0.05
        if isBeat {
            lastBeat = .now
            beats += 1
            punch = 1
        } else {
            punch *= 0.86
        }

        switch mode {
        case .pulse:
            hue = (hue + 0.0015).truncatingRemainder(dividingBy: 1)
            color = RGB.hsv(hue, 1)
            brightness = Int(8 + 92 * level)
        case .beat:
            if isBeat { color = beatColors[beats % beatColors.count] }
            brightness = Int(35 + 65 * max(punch, level * 0.6))
        case .spectrum:
            color = RGB.hsv(0.66 * (1 - level), 1)
            brightness = Int(25 + 75 * level)
        case .party:
            if isBeat { color = RGB.hsv(Double.random(in: 0..<1), 1) }
            brightness = Int(10 + 90 * punch)
        }
        write(force: isBeat)
    }

    private func write(force: Bool) {
        let target = (color: color, level: min(100, max(1, brightness)))
        if !force {
            guard Date.now.timeIntervalSince(lastSendTime) >= 0.1 else { return }
            if let lastSent, lastSent.color.difference(from: target.color) < 10, abs(lastSent.level - target.level) < 4 { return }
        }
        do {
            if lastSent?.color != target.color { try sender?.send(.color(target.color)) }
            if lastSent?.level != target.level { try sender?.send(.brightness(target.level)) }
            lastSent = target
            lastSendTime = .now
        } catch {
            problem = error.localizedDescription
        }
    }
}

struct MusicTab: View {
    @ObservedObject var model: ControlModel
    /// Shares the microphone: clap control pauses while Music mode runs.
    let claps: ClapController
    @StateObject private var music = MusicController()
    @Environment(\.scenePhase) private var phase

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 18) {
                visualizer
                Button {
                    if music.listening {
                        music.stop()
                        Task { await model.refresh() }
                    } else {
                        start()
                    }
                } label: {
                    Label(music.listening ? "Stop" : "Start Music mode", systemImage: music.listening ? "stop.fill" : "music.note")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(music.listening ? Theme.cardRaised : Theme.accent, in: Capsule())
                        .foregroundStyle(music.listening ? Color.white : Color.black)
                }
                .buttonStyle(.plain)
            }
            .card(padding: 18)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(MusicController.Mode.allCases) { mode in
                    Button { music.mode = mode } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Image(systemName: mode.symbol).font(.title3)
                                .foregroundStyle(music.mode == mode ? Theme.accent : .white)
                            Text(mode.rawValue).font(.subheadline.weight(.bold))
                            Text(mode.detail).font(.caption).foregroundStyle(Theme.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
                        .padding(14)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .stroke(music.mode == mode ? Theme.accent : .clear, lineWidth: 2)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(music.mode == mode ? [.isButton, .isSelected] : .isButton)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Sensitivity").font(.headline)
                    Spacer()
                    Text("\(Int(music.sensitivity * 100))%").monospacedDigit().foregroundStyle(Theme.secondaryText)
                }
                Slider(value: $music.sensitivity, in: 0...1)
                    .tint(Theme.accent)
                Text("Play music on a speaker near your iPhone, or on the iPhone itself. Sound is analysed on the phone and never recorded or sent anywhere.")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
            }
            .card(padding: 18)

            if let problem = music.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onChange(of: music.color) { _, color in
            if music.listening { model.liveOverride = color }
        }
        .onChange(of: music.listening) { _, listening in
            model.liveOverride = listening ? music.color : nil
            if !listening { claps.musicOn = false }
        }
        .onDisappear {
            model.liveOverride = nil
            if music.listening {
                music.stop()
                Task { await model.refresh() }
            }
            claps.musicOn = false
        }
        .onReceive(NotificationCenter.default.publisher(for: .siriWillControlLights)) { _ in
            music.stop()
        }
        .onChange(of: phase) { _, phase in
            if phase != .active { music.stop() }
        }
    }

    private var visualizer: some View {
        let tint = music.color.swiftUIColor
        let level = music.listening ? music.level : 0
        return ZStack {
            ForEach(0..<3) { ring in
                Circle()
                    .stroke(tint.opacity(0.5 - Double(ring) * 0.13), lineWidth: 3)
                    .frame(width: 120 + CGFloat(ring) * 40, height: 120 + CGFloat(ring) * 40)
                    .scaleEffect(1 + level * (0.18 + Double(ring) * 0.08))
            }
            Circle()
                .fill(RadialGradient(colors: [tint, tint.opacity(0.2)], center: .center, startRadius: 4, endRadius: 70))
                .frame(width: 120, height: 120)
                .scaleEffect(1 + level * 0.12)
                .opacity(music.listening ? 0.35 + 0.65 * Double(music.brightness) / 100 : 0.3)
            VStack(spacing: 4) {
                Image(systemName: music.listening ? "music.note" : "mic.fill").font(.system(size: 30, weight: .semibold))
                Text(music.listening ? "\(music.beats) beats" : "Tap Start").font(.caption.weight(.bold)).monospacedDigit()
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.4), radius: 3)
        }
        .frame(height: 230)
        .animation(.easeOut(duration: 0.12), value: music.level)
        .animation(.easeOut(duration: 0.12), value: music.color)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(music.listening ? "Listening, \(music.beats) beats detected" : "Music mode is off")
    }

    private func start() {
        guard let ip = model.selected?.ip else { return }
        model.stopScene()
        Task {
            if model.state?.isOn == false { await model.setPower(true) }
            claps.musicOn = true
            await music.start(ip: ip)
            if !music.listening { claps.musicOn = false }
        }
    }
}
