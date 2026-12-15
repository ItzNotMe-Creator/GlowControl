import AVFoundation
import SwiftUI
import UIKit

/// Runs the clap detector on the audio thread.
private final class ClapWorker: @unchecked Sendable {
    private let lock = NSLock()
    private var detector: ClapDetector?
    private var sensitivity: Double

    init(sensitivity: Double) { self.sensitivity = sensitivity }

    func setSensitivity(_ value: Double) {
        lock.lock()
        defer { lock.unlock() }
        sensitivity = value
        detector?.sensitivity = value
    }

    func process(_ samples: UnsafeBufferPointer<Float>, sampleRate: Double) -> [ClapDetector.Event] {
        lock.lock()
        defer { lock.unlock() }
        if detector == nil { detector = ClapDetector(sampleRate: sampleRate, sensitivity: sensitivity) }
        return detector?.process(samples) ?? []
    }
}

/// Listens for claps while Glow Control is open and unlocked. It gives up the microphone for Music mode
/// and whenever another app or a lock screen is in front.
@MainActor
final class ClapController: ObservableObject {
    /// What the user chose. It starts switched off each time the app is opened fresh.
    @Published private(set) var enabled = false
    /// Whether the microphone is really being used right now.
    @Published private(set) var listening = false
    /// Claps heard so far in the current group.
    @Published private(set) var heard = 0
    /// Goes up with every clap, for the animation.
    @Published private(set) var pulse = 0
    /// The last finished group, shown for a moment.
    @Published private(set) var lastGroup: Int?
    @Published private(set) var problem: String?
    /// Practice shows the claps but never touches the lights.
    @Published var practice: Bool {
        didSet { defaults.set(practice, forKey: practiceKey) }
    }
    @Published var sensitivity: Double {
        didSet {
            defaults.set(sensitivity, forKey: sensitivityKey)
            worker?.setSensitivity(sensitivity)
        }
    }

    /// Called with 2 or 3 when the lights should react.
    var onGroup: ((Int) -> Void)?
    var appReady = false {
        didSet { if appReady != oldValue { update() } }
    }
    var musicOn = false {
        didSet { if musicOn != oldValue { update() } }
    }

    private let defaults = UserDefaults.standard
    private let practiceKey = "glow.clap.practice"
    private let sensitivityKey = "glow.clap.sensitivity"
    private let listener = SoundListener()
    private var worker: ClapWorker?
    private var startedAt = Date.distantPast
    private var resetTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    init() {
        practice = defaults.object(forKey: practiceKey) as? Bool ?? true
        sensitivity = defaults.object(forKey: sensitivityKey) as? Double ?? 0.5
        let center = NotificationCenter.default
        // A phone call or another app takes the microphone.
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let began = raw == AVAudioSession.InterruptionType.began.rawValue
            MainActor.assumeIsolated {
                if began { self?.stopListening() } else { self?.update() }
            }
        })
        // Headphones or a speaker were connected: the microphone may have changed, so start again.
        observers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.listening, Date.now.timeIntervalSince(self.startedAt) > 1 else { return }
                self.stopListening()
                self.update()
            }
        })
    }

    func turnOn() async {
        guard !enabled else { return }
        guard await AVAudioApplication.requestRecordPermission() else {
            problem = "Allow the microphone for Glow Control in Settings → Privacy & Security → Microphone."
            return
        }
        problem = nil
        enabled = true
        update()
    }

    func turnOff() {
        enabled = false
        update()
    }

    private func update() {
        let wanted = enabled && appReady && !musicOn
        if wanted, !listening {
            startListening()
        } else if !wanted, listening {
            stopListening()
        }
    }

    private func startListening() {
        let worker = ClapWorker(sensitivity: sensitivity)
        self.worker = worker
        listener.onSamples = { [weak self] samples, sampleRate in
            let events = worker.process(samples, sampleRate: sampleRate)
            guard !events.isEmpty else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.handle(events) }
            }
        }
        do {
            try listener.start()
            listening = true
            startedAt = .now
            problem = nil
            // The iPhone would otherwise lock itself on the table and stop listening.
            UIApplication.shared.isIdleTimerDisabled = true
        } catch {
            listener.onSamples = nil
            self.worker = nil
            enabled = false
            problem = error.localizedDescription
        }
    }

    private func stopListening() {
        guard listening else { return }
        listener.onSamples = nil
        listener.stop()
        worker = nil
        listening = false
        heard = 0
        lastGroup = nil
        resetTask?.cancel()
        UIApplication.shared.isIdleTimerDisabled = false
    }

    private func handle(_ events: [ClapDetector.Event]) {
        guard listening else { return }
        for event in events {
            switch event {
            case .clap(let number):
                heard = number
                pulse += 1
                lastGroup = nil
                reset(after: 1)
            case .group(let count):
                heard = 0
                lastGroup = count
                reset(after: 2.5)
                if !practice { onGroup?(count) }
            }
        }
    }

    private func reset(after seconds: Double) {
        resetTask?.cancel()
        resetTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.heard = 0
            self?.lastGroup = nil
        }
    }
}

/// The Home screen card that opens clap control and shows whether it is listening.
struct ClapCard: View {
    @ObservedObject var claps: ClapController

    private var status: String {
        guard claps.enabled else { return "Off · tap to set up" }
        if !claps.listening { return "Paused" }
        return claps.practice ? "Practicing · lights stay as they are" : "Listening · 2 claps for on or off"
    }

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "hands.clap.fill")
                .font(.title3)
                .foregroundStyle(claps.listening ? Theme.accent : .white)
                .symbolEffect(.bounce, value: claps.pulse)
                .frame(width: 44, height: 44)
                .background(Theme.cardRaised, in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text("Clap control").font(.headline)
                Text(status).font(.caption).foregroundStyle(Theme.secondaryText)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(Theme.secondaryText)
        }
        .foregroundStyle(.white)
        .card(padding: 14)
        .accessibilityElement(children: .combine)
    }
}

struct ClapView: View {
    @ObservedObject var model: ControlModel
    @ObservedObject var claps: ClapController

    private var tint: Color { (model.liveColor ?? RGB(r: 0, g: 200, b: 255)).swiftUIColor }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                VStack(spacing: 18) {
                    visualizer
                    Button {
                        if claps.enabled {
                            claps.turnOff()
                        } else {
                            Task { await claps.turnOn() }
                        }
                    } label: {
                        Label(claps.enabled ? "Stop listening" : "Start listening", systemImage: claps.enabled ? "stop.fill" : "hands.clap.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(claps.enabled ? Theme.cardRaised : Theme.accent, in: Capsule())
                            .foregroundStyle(claps.enabled ? Color.white : Color.black)
                    }
                    .buttonStyle(.plain)
                }
                .card(padding: 18)

                VStack(alignment: .leading, spacing: 12) {
                    Picker("Mode", selection: $claps.practice) {
                        Text("Practice").tag(true)
                        Text("Control lights").tag(false)
                    }
                    .pickerStyle(.segmented)
                    Text(claps.practice
                         ? "Practice shows what Glow Control hears. Your lights do not change."
                         : "Claps change your real lights.")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryText)
                }
                .card(padding: 18)

                VStack(alignment: .leading, spacing: 14) {
                    Label("2 claps: lights on or off", systemImage: "power")
                    Label("3 claps: random color", systemImage: "paintpalette.fill")
                    Text("Clap at a steady speed, about as fast as a slow “one, two”. Glow Control waits a moment after the last clap to count them.")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryText)
                }
                .font(.subheadline.weight(.semibold))
                .card(padding: 18)

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Sensitivity").font(.headline)
                        Spacer()
                        Text("\(Int(claps.sensitivity * 100))%").monospacedDigit().foregroundStyle(Theme.secondaryText)
                    }
                    Slider(value: $claps.sensitivity, in: 0...1).tint(Theme.accent)
                    Text("Turn it up if claps from far away are missed, and down if other sounds count as claps.")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryText)
                }
                .card(padding: 18)

                Text("Works while Glow Control is open; the screen stays on meanwhile, so plug in your iPhone for a long evening. It pauses during Music mode. Sound is checked on the phone and never recorded or sent anywhere.")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if let problem = claps.problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(16)
        }
        .background(LiveBackground(tint: model.liveColor))
        .navigationTitle("Clap control")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var caption: String {
        if let group = claps.lastGroup {
            if group == 3 { return claps.practice ? "3 claps: random color" : "New color!" }
            return claps.practice ? "2 claps: on or off" : "Switching!"
        }
        if claps.heard > 0 { return claps.heard == 1 ? "1 clap…" : "\(claps.heard) claps…" }
        if claps.listening { return "Clap now" }
        return claps.enabled ? "Paused" : "Tap Start"
    }

    private var visualizer: some View {
        ZStack {
            ForEach(0..<3) { ring in
                Circle()
                    .stroke(tint.opacity(claps.listening ? 0.5 - Double(ring) * 0.13 : 0.12), lineWidth: 3)
                    .frame(width: 130 + CGFloat(ring) * 36, height: 130 + CGFloat(ring) * 36)
                    .scaleEffect(claps.heard > ring ? 1.1 : 1)
            }
            Circle()
                .fill(RadialGradient(colors: [tint, tint.opacity(0.2)], center: .center, startRadius: 4, endRadius: 75))
                .frame(width: 130, height: 130)
                .opacity(claps.lastGroup != nil ? 1 : claps.listening ? 0.6 : 0.25)
                .scaleEffect(claps.lastGroup != nil ? 1.12 : 1)
            VStack(spacing: 6) {
                Image(systemName: "hands.clap.fill")
                    .font(.system(size: 34, weight: .semibold))
                    .symbolEffect(.bounce, value: claps.pulse)
                Text(caption)
                    .font(.caption.weight(.bold))
                    .multilineTextAlignment(.center)
                    .frame(width: 112)
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.4), radius: 3)
        }
        .frame(height: 230)
        .animation(.spring(duration: 0.25, bounce: 0.5), value: claps.heard)
        .animation(.spring(duration: 0.3, bounce: 0.4), value: claps.lastGroup)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(caption)
    }
}
