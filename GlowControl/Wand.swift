import CoreMotion
import SwiftUI
import UIKit

/// Turns the iPhone into a wand: while painting, tilting left/right sweeps the rainbow and
/// tipping the top up or down sets brightness. A shake gives a random color or a flash burst.
@MainActor
final class WandController: ObservableObject {
    enum ShakeAction: String, CaseIterable, Identifiable {
        case randomColor = "Random color"
        case flashBurst = "Flash burst"
        var id: String { rawValue }
    }

    @Published private(set) var listening = false
    @Published private(set) var painting = false
    @Published private(set) var hue = 0.0
    @Published private(set) var level = 60.0
    @Published private(set) var color = RGB(r: 255, g: 0, b: 0)
    @Published private(set) var shakes = 0
    @Published private(set) var problem: String?
    @Published var shakeAction = ShakeAction.randomColor
    @Published var keepBrightness = false

    var available: Bool { motion.isDeviceMotionAvailable }

    private let motion = CMMotionManager()
    private var sender: LAN.Sender?
    private var lastSent: (color: RGB, level: Int)?
    private var lastSendTime = Date.distantPast
    private var lastShake = Date.distantPast
    private var burst: Task<Void, Never>?
    private var smoothedHue: Double?
    private var smoothedLevel: Double?

    /// Minimum time between writes; the H7025 handled 80 ms in testing.
    private let sendInterval: TimeInterval = 0.1

    func start(ip: String) {
        guard !listening else { return }
        do {
            sender = try LAN.Sender(ip: ip)
            problem = nil
        } catch {
            problem = error.localizedDescription
            return
        }
        guard motion.isDeviceMotionAvailable else {
            problem = "This iPhone has no motion sensors available."
            return
        }
        listening = true
        motion.deviceMotionUpdateInterval = 1.0 / 30
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let data else { return }
            let roll = data.attitude.roll
            let pitch = data.attitude.pitch
            let acceleration = data.userAcceleration
            let force = (acceleration.x * acceleration.x + acceleration.y * acceleration.y + acceleration.z * acceleration.z).squareRoot()
            MainActor.assumeIsolated {
                self?.handle(roll: roll, pitch: pitch, force: force)
            }
        }
    }

    func stop() {
        motion.stopDeviceMotionUpdates()
        burst?.cancel()
        burst = nil
        listening = false
        painting = false
        sender = nil
        lastSent = nil
        smoothedHue = nil
        smoothedLevel = nil
    }

    func setPainting(_ on: Bool, startLevel: Int?) {
        guard on != painting else { return }
        painting = on
        if on {
            if let startLevel, keepBrightness { level = Double(startLevel) }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            write(force: true)
        } else {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }

    private func handle(roll: Double, pitch: Double, force: Double) {
        // Tilt left/right (about ±70°) sweeps the full rainbow.
        let span = 1.2
        let targetHue = (min(span, max(-span, roll)) + span) / (2 * span)
        // Top tipped up toward vertical is bright, lying flat is dim.
        let targetLevel = 5 + 95 * (min(1.4, max(0.1, pitch)) - 0.1) / 1.3
        let newHue = smoothedHue.map { $0 + (targetHue - $0) * 0.35 } ?? targetHue
        let newLevel = smoothedLevel.map { $0 + (targetLevel - $0) * 0.3 } ?? targetLevel
        smoothedHue = newHue
        smoothedLevel = newLevel

        if force > 1.6, Date.now.timeIntervalSince(lastShake) > 0.9 {
            lastShake = .now
            shake()
            return
        }
        guard burst == nil else { return }
        if painting {
            hue = newHue
            color = RGB.hsv(newHue, 1)
            if !keepBrightness { level = newLevel.rounded() }
            write(force: false)
        }
    }

    private func shake() {
        shakes += 1
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        switch shakeAction {
        case .randomColor:
            hue = Double.random(in: 0..<1)
            color = RGB.hsv(hue, 1)
            write(force: true)
        case .flashBurst:
            burst?.cancel()
            let restore = color
            let restoreLevel = Int(level)
            let flashes = [
                RGB(r: 255, g: 255, b: 255), RGB(r: 255, g: 0, b: 200), RGB(r: 255, g: 255, b: 255),
                RGB(r: 0, g: 220, b: 255), RGB(r: 255, g: 255, b: 255), RGB(r: 255, g: 220, b: 0)
            ]
            burst = Task { [weak self] in
                guard let self else { return }
                self.send(.brightness(100))
                for flash in flashes {
                    guard !Task.isCancelled else { return }
                    self.send(.color(flash))
                    try? await Task.sleep(for: .milliseconds(120))
                }
                self.send(.color(restore))
                self.send(.brightness(max(1, restoreLevel)))
                self.lastSent = (restore, restoreLevel)
                self.burst = nil
            }
        }
    }

    /// Sends the wand's color and brightness, at most every `sendInterval`, skipping tiny changes.
    private func write(force: Bool) {
        let target = (color: color, level: max(1, Int(level)))
        if !force {
            guard Date.now.timeIntervalSince(lastSendTime) >= sendInterval else { return }
            if let lastSent, lastSent.color.distance(to: target.color) < 8, abs(lastSent.level - target.level) < 3 { return }
        }
        if lastSent?.color != target.color || force { send(.color(target.color)) }
        if lastSent?.level != target.level || force { send(.brightness(target.level)) }
        lastSent = target
        lastSendTime = .now
    }

    private func send(_ command: LANCommand) {
        do {
            try sender?.send(command)
            if problem != nil { problem = nil }
        } catch {
            problem = error.localizedDescription
        }
    }
}

private extension RGB {
    func distance(to other: RGB) -> Int {
        abs(Int(r) - Int(other.r)) + abs(Int(g) - Int(other.g)) + abs(Int(b) - Int(other.b))
    }
}

struct WandTab: View {
    @ObservedObject var model: ControlModel
    @StateObject private var wand = WandController()

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 18) {
                ZStack {
                    Circle()
                        .fill(RadialGradient(
                            colors: [wand.color.swiftUIColor.opacity(wand.painting ? 0.9 : 0.35), .clear],
                            center: .center, startRadius: 10, endRadius: 140
                        ))
                        .frame(width: 260, height: 260)
                        .animation(.easeOut(duration: 0.15), value: wand.color)
                    Circle()
                        .fill(wand.painting ? wand.color.swiftUIColor : Theme.cardRaised)
                        .frame(width: 150, height: 150)
                        .overlay(Circle().stroke(Color.white.opacity(wand.painting ? 0.9 : 0.25), lineWidth: 3))
                        .overlay(
                            VStack(spacing: 6) {
                                Image(systemName: "wand.and.stars").font(.system(size: 34, weight: .semibold))
                                Text(wand.painting ? "Painting…" : "Hold to paint").font(.subheadline.weight(.bold))
                            }
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.4), radius: 3)
                        )
                        .scaleEffect(wand.painting ? 1.06 : 1)
                        .animation(.spring(duration: 0.25), value: wand.painting)
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { _ in begin() }
                                .onEnded { _ in end() }
                        )
                        .accessibilityElement()
                        .accessibilityLabel("Paint with the wand")
                        .accessibilityHint("Touch and hold, then tilt the phone to change color and brightness.")
                        .accessibilityAddTraits(.isButton)
                }
                .frame(height: 260)

                HStack {
                    Label("\(Int(wand.hue * 360))°", systemImage: "paintpalette.fill")
                    Spacer()
                    Label("\(Int(wand.level))%", systemImage: "sun.max.fill")
                    Spacer()
                    Label("\(wand.shakes)", systemImage: "iphone.radiowaves.left.and.right")
                }
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(Theme.secondaryText)
            }
            .card(padding: 18)

            VStack(alignment: .leading, spacing: 12) {
                Text("How it works").font(.headline)
                Label("Hold the circle and tilt left or right to sweep through the rainbow.", systemImage: "arrow.left.and.right")
                Label("Tip the top of the phone up for bright, down for dim.", systemImage: "arrow.up.and.down")
                Label("Shake the phone any time for a surprise.", systemImage: "sparkles")
                Divider()
                Picker("Shake", selection: $wand.shakeAction) {
                    ForEach(WandController.ShakeAction.allCases) { action in
                        Text(action.rawValue).tag(action)
                    }
                }
                .pickerStyle(.segmented)
                Toggle("Keep current brightness", isOn: $wand.keepBrightness)
            }
            .font(.subheadline)
            .card(padding: 18)

            if let problem = wand.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onAppear {
            if let ip = model.selected?.ip { wand.start(ip: ip) }
        }
        .onChange(of: wand.color) { _, color in
            if wand.painting { model.liveOverride = color }
        }
        .onChange(of: wand.painting) { _, painting in
            model.liveOverride = painting ? wand.color : nil
        }
        .onDisappear {
            model.liveOverride = nil
            wand.stop()
            Task { await model.refresh() }
        }
    }

    private func begin() {
        guard !wand.painting else { return }
        model.stopScene()
        if model.state?.isOn == false {
            Task { await model.setPower(true) }
        }
        wand.setPainting(true, startLevel: model.state?.brightness)
    }

    private func end() {
        wand.setPainting(false, startLevel: nil)
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            await model.refresh()
        }
    }
}
