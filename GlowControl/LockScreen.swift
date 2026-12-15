import SwiftUI
import UIKit

// MARK: - Look

/// Slowly drifting blurred lights in the app's colors.
struct AuroraBackground: View {
    static let defaultColors = [
        Color(red: 0.20, green: 0.72, blue: 1.00), Color(red: 0.55, green: 0.32, blue: 1.00),
        Color(red: 1.00, green: 0.30, blue: 0.70), Color(red: 0.10, green: 0.90, blue: 0.75)
    ]

    var colors: [Color] = AuroraBackground.defaultColors
    var intensity = 0.5

    private let blobs: [(x: Double, y: Double, speed: Double, size: CGFloat)] = [
        (0.20, 0.22, 0.21, 360), (0.85, 0.30, 0.17, 380), (0.70, 0.85, 0.13, 340), (0.15, 0.80, 0.19, 320)
    ]

    var body: some View {
        GeometryReader { proxy in
            TimelineView(.animation(minimumInterval: 1 / 30)) { timeline in
                let time = timeline.date.timeIntervalSinceReferenceDate
                ZStack {
                    Color(red: 0.02, green: 0.03, blue: 0.08)
                    ForEach(blobs.indices, id: \.self) { index in
                        let blob = blobs[index]
                        Circle()
                            .fill(colors[index % max(1, colors.count)])
                            .frame(width: blob.size, height: blob.size)
                            .position(
                                x: proxy.size.width * (blob.x + 0.14 * sin(time * blob.speed + Double(index))),
                                y: proxy.size.height * (blob.y + 0.09 * cos(time * blob.speed * 1.3 + Double(index) * 2))
                            )
                            .opacity(intensity)
                    }
                }
                .blur(radius: 90)
                .overlay(Color.black.opacity(0.25))
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// A string of multicolored bulbs that twinkle.
struct GlowString: View {
    var colors: [Color] = [
        Color(red: 0.25, green: 0.80, blue: 1.00), Color(red: 0.60, green: 0.45, blue: 1.00),
        Color(red: 1.00, green: 0.40, blue: 0.75), Color(red: 1.00, green: 0.78, blue: 0.30),
        Color(red: 0.30, green: 1.00, blue: 0.75), Color(red: 0.25, green: 0.80, blue: 1.00),
        Color(red: 0.60, green: 0.45, blue: 1.00)
    ]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                let top: CGFloat = 8
                let sag = size.height * 0.75
                var wire = Path()
                wire.move(to: CGPoint(x: 0, y: top))
                wire.addQuadCurve(to: CGPoint(x: size.width, y: top), control: CGPoint(x: size.width / 2, y: sag))
                context.stroke(wire, with: .color(.white.opacity(0.35)), lineWidth: 1.5)
                let count = colors.count
                for index in 0..<count {
                    let t = CGFloat(index + 1) / CGFloat(count + 1)
                    let x = size.width * t
                    let y = top + 2 * t * (1 - t) * (sag - top)
                    let color = colors[index]
                    let glow = 0.55 + 0.3 * sin(time * 1.8 + Double(index) * 1.3) + 0.15 * sin(time * 4.7 + Double(index))
                    let bulb = CGRect(x: x - 7, y: y + 4, width: 14, height: 21)
                    context.fill(Path(ellipseIn: bulb.insetBy(dx: -22, dy: -18)), with: .radialGradient(
                        Gradient(colors: [color.opacity(glow), color.opacity(0)]),
                        center: CGPoint(x: bulb.midX, y: bulb.midY), startRadius: 2, endRadius: 30
                    ))
                    context.fill(Path(CGRect(x: x - 3.5, y: y, width: 7, height: 6)), with: .color(.white.opacity(0.5)))
                    context.fill(Path(roundedRect: bulb, cornerRadius: 7), with: .color(color))
                    context.fill(Path(roundedRect: CGRect(x: bulb.minX + 3, y: bulb.minY + 4, width: 2.5, height: 7), cornerRadius: 1.25),
                                 with: .color(.white.opacity(0.8)))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

private struct Shake: GeometryEffect {
    var animatableData: CGFloat
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 12 * sin(animatableData * .pi * 4), y: 0))
    }
}

private struct KeyStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Circle().fill(.white.opacity(configuration.isPressed ? 0.32 : 0)))
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - Keypad

struct PasscodeEntry: View {
    enum LeftKey {
        case none
        case biometrics(symbol: String, action: () -> Void)
        case cancel(action: () -> Void)
    }

    let title: String
    let message: String?
    let isError: Bool
    @Binding var digits: String
    let shakes: Int
    var leftKey = LeftKey.none
    var disabled = false
    let onComplete: () -> Void

    private let rows = [["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"]]
    private let letters = ["1": " ", "2": "ABC", "3": "DEF", "4": "GHI", "5": "JKL", "6": "MNO", "7": "PQRS", "8": "TUV", "9": "WXYZ", "0": " "]

    var body: some View {
        VStack(spacing: 26) {
            VStack(spacing: 18) {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .contentTransition(.opacity)
                HStack(spacing: 22) {
                    ForEach(0..<4, id: \.self) { index in
                        let filled = index < digits.count
                        Circle()
                            .fill(filled
                                  ? AnyShapeStyle(LinearGradient(colors: [Color(red: 0.3, green: 0.85, blue: 1), Color(red: 0.7, green: 0.45, blue: 1)],
                                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                                  : AnyShapeStyle(Color.clear))
                            .overlay(Circle().stroke(.white.opacity(filled ? 0 : 0.6), lineWidth: 1.5))
                            .frame(width: 15, height: 15)
                            .shadow(color: Color(red: 0.4, green: 0.7, blue: 1).opacity(filled ? 0.9 : 0), radius: 8)
                            .scaleEffect(filled ? 1.15 : 1)
                            .animation(.spring(duration: 0.25, bounce: 0.5), value: filled)
                    }
                }
                .modifier(Shake(animatableData: CGFloat(shakes)))
                .accessibilityElement()
                .accessibilityLabel("\(digits.count) of 4 digits entered")
                Text(message ?? " ")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(isError ? Color(red: 1, green: 0.45, blue: 0.5) : .white.opacity(0.7))
                    .frame(height: 18)
            }

            VStack(spacing: 16) {
                ForEach(rows, id: \.self) { row in
                    HStack(spacing: 26) {
                        ForEach(row, id: \.self) { digit in key(digit) }
                    }
                }
                HStack(spacing: 26) {
                    leftKeyView
                    key("0")
                    Button {
                        guard !digits.isEmpty else { return }
                        digits.removeLast()
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    } label: {
                        Image(systemName: "delete.left")
                            .font(.title2)
                            .frame(width: 78, height: 78)
                            .contentShape(Circle())
                    }
                    .buttonStyle(KeyStyle())
                    .opacity(digits.isEmpty ? 0 : 1)
                    .disabled(digits.isEmpty)
                    .accessibilityLabel("Delete")
                }
            }
            .disabled(disabled)
            .opacity(disabled ? 0.4 : 1)
        }
        .foregroundStyle(.white)
    }

    private func key(_ digit: String) -> some View {
        Button {
            guard digits.count < 4 else { return }
            digits.append(digit)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            if digits.count == 4 { onComplete() }
        } label: {
            VStack(spacing: -2) {
                Text(digit).font(.system(size: 34, weight: .regular, design: .rounded))
                Text(letters[digit] ?? " ").font(.system(size: 9, weight: .bold)).kerning(1.5).opacity(0.7)
            }
            .frame(width: 78, height: 78)
            .background(.ultraThinMaterial, in: Circle())
            .overlay(Circle().stroke(.white.opacity(0.18), lineWidth: 1))
        }
        .buttonStyle(KeyStyle())
        .accessibilityLabel(digit)
    }

    @ViewBuilder
    private var leftKeyView: some View {
        switch leftKey {
        case .none:
            Color.clear.frame(width: 78, height: 78)
        case .biometrics(let symbol, let action):
            Button(action: action) {
                Image(systemName: symbol)
                    .font(.system(size: 30))
                    .frame(width: 78, height: 78)
                    .contentShape(Circle())
            }
            .buttonStyle(KeyStyle())
            .accessibilityLabel("Unlock with Face ID")
        case .cancel(let action):
            Button(action: action) {
                Text("Cancel")
                    .font(.headline)
                    .frame(width: 78, height: 78)
                    .contentShape(Circle())
            }
            .buttonStyle(KeyStyle())
        }
    }
}

// MARK: - Lock screen

struct LockScreen: View {
    @ObservedObject var lock: AppLock
    @Environment(\.scenePhase) private var phase
    @State private var digits = ""
    @State private var firstEntry: String?
    @State private var message: String?
    @State private var isError = false
    @State private var shakes = 0

    private var title: String {
        switch lock.stage {
        case .creating: firstEntry == nil ? "Create a passcode" : "Confirm your passcode"
        default: "Enter passcode"
        }
    }

    var body: some View {
        ZStack {
            AuroraBackground()
            VStack(spacing: 0) {
                GlowString()
                    .frame(height: 80)
                    .padding(.horizontal, 30)
                    .padding(.top, 20)
                VStack(spacing: 6) {
                    Image(systemName: lock.stage == .creating ? "lock.badge.plus" : "lock.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .padding(.bottom, 4)
                    Text("Glow Control")
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                    Text(lock.stage == .creating ? "Choose 4 digits to protect your lights" : "Welcome back")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.7))
                }
                .foregroundStyle(.white)
                .padding(.top, 8)
                Spacer(minLength: 16)
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    PasscodeEntry(
                        title: title,
                        message: lock.waitSeconds > 0 ? "Too many tries. Wait \(lock.waitSeconds) s." : message,
                        isError: isError || lock.waitSeconds > 0,
                        digits: $digits,
                        shakes: shakes,
                        leftKey: leftKey,
                        disabled: lock.waitSeconds > 0 || lock.authenticating,
                        onComplete: complete
                    )
                }
                Spacer(minLength: 24)
            }
        }
        .task {
            if phase == .active { await lock.autoUnlock() }
        }
        .onChange(of: phase) { _, phase in
            if phase == .active { Task { await lock.autoUnlock() } }
        }
        .onChange(of: lock.stage) { _, _ in
            digits = ""
            firstEntry = nil
            message = nil
            isError = false
        }
    }

    private var leftKey: PasscodeEntry.LeftKey {
        switch lock.stage {
        case .locked where lock.biometricsEnabled && lock.biometryName != nil:
            return .biometrics(symbol: lock.biometrySymbol) { Task { await lock.unlockWithBiometrics() } }
        case .creating where !lock.enabled:
            return .cancel { lock.cancelCreating() }
        default:
            return .none
        }
    }

    private func complete() {
        let code = digits
        Task {
            // Let the fourth dot fill before reacting.
            try? await Task.sleep(for: .milliseconds(180))
            switch lock.stage {
            case .locked:
                if !lock.tryUnlock(with: code) { fail("Wrong passcode") }
            case .creating:
                if let firstEntry {
                    if firstEntry == code {
                        if lock.biometryName != nil { _ = await lock.enableBiometrics() }
                        lock.setPasscode(code)
                    } else {
                        self.firstEntry = nil
                        fail("Those didn't match. Start again.")
                    }
                } else {
                    firstEntry = code
                    digits = ""
                    isError = false
                    message = "Enter the same 4 digits again"
                }
            case .unlocked:
                break
            }
        }
    }

    private func fail(_ text: String) {
        message = text
        isError = true
        withAnimation(.linear(duration: 0.4)) { shakes += 1 }
        digits = ""
    }
}

/// Covers the app in the app switcher and when Control Center is open.
struct PrivacyCover: View {
    var body: some View {
        ZStack {
            AuroraBackground()
            VStack(spacing: 12) {
                GlowString().frame(width: 220, height: 70)
                Text("Glow Control").font(.system(size: 26, weight: .bold, design: .rounded)).foregroundStyle(.white)
            }
        }
    }
}

// MARK: - Settings flows

/// Change the passcode or turn the lock off; both start by checking the current code.
struct PasscodeSheet: View {
    enum Purpose: Identifiable {
        case change, turnOff
        var id: Self { self }
    }
    enum Step { case current, new, confirm }

    let purpose: Purpose
    @ObservedObject var lock: AppLock
    @Environment(\.dismiss) private var dismiss
    @State private var step = Step.current
    @State private var digits = ""
    @State private var newCode = ""
    @State private var message: String?
    @State private var isError = false
    @State private var shakes = 0

    private var title: String {
        switch step {
        case .current: "Enter your current passcode"
        case .new: "Enter a new passcode"
        case .confirm: "Confirm the new passcode"
        }
    }

    var body: some View {
        ZStack {
            AuroraBackground()
            VStack {
                Spacer()
                PasscodeEntry(title: title, message: message, isError: isError, digits: $digits, shakes: shakes,
                              leftKey: .cancel { dismiss() }, onComplete: complete)
                Spacer()
            }
        }
        .preferredColorScheme(.dark)
    }

    private func complete() {
        let code = digits
        Task {
            try? await Task.sleep(for: .milliseconds(180))
            switch step {
            case .current:
                guard lock.verify(code) else { return fail("Wrong passcode") }
                if purpose == .turnOff {
                    lock.turnOff()
                    dismiss()
                } else {
                    next(.new, message: nil)
                }
            case .new:
                newCode = code
                next(.confirm, message: "Enter the same 4 digits again")
            case .confirm:
                guard code == newCode else {
                    next(.new, message: nil)
                    return fail("Those didn't match. Start again.")
                }
                lock.setPasscode(code)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                dismiss()
            }
        }
    }

    private func next(_ step: Step, message: String?) {
        self.step = step
        self.message = message
        isError = false
        digits = ""
    }

    private func fail(_ text: String) {
        message = text
        isError = true
        UINotificationFeedbackGenerator().notificationOccurred(.error)
        withAnimation(.linear(duration: 0.4)) { shakes += 1 }
        digits = ""
    }
}
