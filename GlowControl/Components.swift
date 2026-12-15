import SwiftUI

struct PowerToggle: View {
    let isOn: Bool
    let tint: Color
    var size: CGFloat = 52
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "power")
                .font(.system(size: size * 0.38, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(isOn ? tint : Color.white.opacity(0.12), in: Circle())
                .overlay(Circle().stroke(Color.white.opacity(isOn ? 0.35 : 0.1), lineWidth: 1))
                .shadow(color: isOn ? tint.opacity(0.55) : .clear, radius: 10)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isOn ? "Turn off" : "Turn on")
    }
}

/// A drawing of the outdoor string in its live color.
struct StringLightsPreview: View {
    let color: Color
    let isOn: Bool
    var bulbs = 9

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20, paused: !isOn)) { timeline in
            lights(time: timeline.date.timeIntervalSinceReferenceDate)
        }
        .accessibilityHidden(true)
    }

    private func lights(time: Double) -> some View {
        Canvas { context, size in
            let top: CGFloat = 6
            let sag = size.height * 0.9
            var wire = Path()
            wire.move(to: CGPoint(x: 0, y: top))
            wire.addQuadCurve(to: CGPoint(x: size.width, y: top), control: CGPoint(x: size.width / 2, y: sag))
            context.stroke(wire, with: .color(.white.opacity(0.3)), lineWidth: 1.5)
            let bulbWidth = min(12, size.width / CGFloat(bulbs * 3))
            for index in 1...max(1, bulbs) {
                let t = CGFloat(index) / CGFloat(bulbs + 1)
                let x = size.width * t
                let y = top + 2 * t * (1 - t) * (sag - top)
                let bulb = CGRect(x: x - bulbWidth / 2, y: y + 2, width: bulbWidth, height: bulbWidth * 1.6)
                if isOn {
                    // Each bulb breathes on its own rhythm so the string twinkles gently.
                    let twinkle = 0.5 + 0.25 * sin(time * 2.1 + Double(index) * 1.7) + 0.1 * sin(time * 5.3 + Double(index))
                    let halo = bulb.insetBy(dx: -bulbWidth * 1.3, dy: -bulbWidth)
                    context.fill(Path(ellipseIn: halo), with: .radialGradient(
                        Gradient(colors: [color.opacity(twinkle), color.opacity(0)]),
                        center: CGPoint(x: bulb.midX, y: bulb.midY), startRadius: 1, endRadius: bulbWidth * 1.8
                    ))
                }
                context.fill(Path(roundedRect: bulb, cornerRadius: bulbWidth / 2), with: .color(isOn ? color : .gray.opacity(0.5)))
            }
        }
    }
}

/// Hue around the edge, saturation from the center. Commits when the finger lifts.
struct ColorWheel: View {
    @Binding var hue: Double
    @Binding var saturation: Double
    @Binding var editing: Bool
    var onCommit: () -> Void

    private static let hues = (0...6).map { Color(hue: Double($0) / 6, saturation: 1, brightness: 1) }

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            let radius = side / 2
            ZStack {
                Circle().fill(AngularGradient(gradient: Gradient(colors: Self.hues), center: .center))
                Circle().fill(RadialGradient(colors: [.white, .white.opacity(0)], center: .center, startRadius: 0, endRadius: radius))
                Circle()
                    .fill(RGB.hsv(hue, saturation).swiftUIColor)
                    .frame(width: 34, height: 34)
                    .overlay(Circle().stroke(Color.white, lineWidth: 3))
                    .shadow(color: .black.opacity(0.45), radius: 4)
                    .position(thumb(radius: radius))
            }
            .frame(width: side, height: side)
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        editing = true
                        pick(drag.location, radius: radius)
                    }
                    .onEnded { drag in
                        pick(drag.location, radius: radius)
                        editing = false
                        onCommit()
                    }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel("Color wheel")
        .accessibilityValue("Hue \(Int(hue * 360)) degrees, saturation \(Int(saturation * 100)) percent")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: hue = (hue + 1.0 / 12).truncatingRemainder(dividingBy: 1)
            case .decrement: hue = (hue - 1.0 / 12 + 1).truncatingRemainder(dividingBy: 1)
            @unknown default: break
            }
            onCommit()
        }
    }

    private func thumb(radius: CGFloat) -> CGPoint {
        let angle = hue * 2 * .pi
        let distance = saturation * Double(radius)
        return CGPoint(x: Double(radius) + cos(angle) * distance, y: Double(radius) + sin(angle) * distance)
    }

    private func pick(_ location: CGPoint, radius: CGFloat) {
        let dx = Double(location.x - radius)
        let dy = Double(location.y - radius)
        var angle = atan2(dy, dx)
        if angle < 0 { angle += 2 * .pi }
        hue = angle / (2 * .pi)
        saturation = min(1, (dx * dx + dy * dy).squareRoot() / Double(radius))
    }
}

/// A wide pill slider for brightness, applied when the finger lifts.
struct BrightnessBar: View {
    @Binding var value: Double
    var tint: Color
    var onEditingChanged: (Bool) -> Void
    @State private var dragging = false

    var body: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width)
            let fraction = (value - 1) / 99
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.1))
                Capsule()
                    .fill(LinearGradient(colors: [tint.opacity(0.45), tint], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(52, width * fraction))
                HStack {
                    Image(systemName: "sun.min.fill")
                    Spacer()
                    Text("\(Int(value))%").monospacedDigit()
                    Image(systemName: "sun.max.fill")
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.4), radius: 2)
                .padding(.horizontal, 16)
            }
            .contentShape(Capsule())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        if !dragging {
                            dragging = true
                            onEditingChanged(true)
                        }
                        value = (1 + 99 * min(1, max(0, drag.location.x / width))).rounded()
                    }
                    .onEnded { _ in
                        dragging = false
                        onEditingChanged(false)
                    }
            )
        }
        .frame(height: 52)
        .accessibilityElement()
        .accessibilityLabel("Brightness")
        .accessibilityValue("\(Int(value)) percent")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value = min(100, value + 10)
            case .decrement: value = max(1, value - 10)
            @unknown default: break
            }
            onEditingChanged(false)
        }
    }
}

/// Warm-to-cool white slider, applied when the finger lifts.
struct TemperatureBar: View {
    @Binding var kelvin: Double
    var onEditingChanged: (Bool) -> Void
    @State private var dragging = false

    private static let low = Double(LANCommand.kelvinRange.lowerBound)
    private static let high = Double(LANCommand.kelvinRange.upperBound)

    var body: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width)
            let fraction = (kelvin - Self.low) / (Self.high - Self.low)
            ZStack(alignment: .leading) {
                Capsule().fill(LinearGradient(
                    colors: [2200, 3200, 4500, 6500].map { RGB.kelvin($0).swiftUIColor },
                    startPoint: .leading, endPoint: .trailing
                ))
                Circle()
                    .fill(RGB.kelvin(Int(kelvin)).swiftUIColor)
                    .frame(width: 40, height: 40)
                    .overlay(Circle().stroke(Color.white, lineWidth: 3))
                    .shadow(color: .black.opacity(0.4), radius: 3)
                    .offset(x: 6 + (width - 52) * fraction)
            }
            .contentShape(Capsule())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        if !dragging {
                            dragging = true
                            onEditingChanged(true)
                        }
                        let position = min(1, max(0, drag.location.x / width))
                        kelvin = ((Self.low + (Self.high - Self.low) * position) / 100).rounded() * 100
                    }
                    .onEnded { _ in
                        dragging = false
                        onEditingChanged(false)
                    }
            )
        }
        .frame(height: 52)
        .accessibilityElement()
        .accessibilityLabel("White color temperature")
        .accessibilityValue("\(Int(kelvin)) kelvin")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: kelvin = min(Self.high, kelvin + 300)
            case .decrement: kelvin = max(Self.low, kelvin - 300)
            @unknown default: break
            }
            onEditingChanged(false)
        }
    }
}

struct SceneTile: View {
    let scene: LightScene
    let active: Bool

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle().fill(LinearGradient(colors: scene.tileColors, startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: scene.symbol)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.35), radius: 2)
            }
            .frame(width: 54, height: 54)
            Text(scene.name)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(active ? (scene.isEffect ? "Running" : "Active") : (scene.isEffect ? "Animated" : " "))
                .font(.caption2)
                .foregroundStyle(active ? Theme.accent : Theme.secondaryText)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(active ? Theme.accent : Color.clear, lineWidth: 2)
        )
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
    }
}
