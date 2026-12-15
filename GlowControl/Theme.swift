import Foundation
import SwiftUI

enum Theme {
    static let background = Color(red: 0.055, green: 0.063, blue: 0.082)
    /// Glass: translucent so the live background glows through.
    static let card = Color.white.opacity(0.08)
    static let cardRaised = Color.white.opacity(0.17)
    static let glassStroke = LinearGradient(colors: [.white.opacity(0.28), .white.opacity(0.05)], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let accent = Color(red: 0.25, green: 0.78, blue: 0.96)
    static let secondaryText = Color.white.opacity(0.6)
    static let online = Color(red: 0.30, green: 0.85, blue: 0.45)
}

private struct CardBackground: ViewModifier {
    var padding: CGFloat

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.white.opacity(0.03)))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Theme.glassStroke, lineWidth: 1))
                    .shadow(color: .black.opacity(0.25), radius: 14, y: 8)
            }
    }
}

/// The aurora behind every screen, tinted with the color the lights are showing right now.
/// When the lights are off it falls back to a calm, dim night palette.
struct LiveBackground: View {
    var tint: RGB?

    var body: some View {
        AuroraBackground(colors: Self.palette(for: tint), intensity: tint == nil ? 0.3 : 0.62)
            .animation(.easeInOut(duration: 0.8), value: tint)
    }

    static func palette(for tint: RGB?) -> [Color] {
        guard let tint else {
            return [Color(red: 0.12, green: 0.25, blue: 0.70), Color(red: 0.35, green: 0.18, blue: 0.65),
                    Color(red: 0.45, green: 0.15, blue: 0.45), Color(red: 0.05, green: 0.40, blue: 0.45)]
        }
        let hsv = tint.hsv
        let saturation = max(0.3, hsv.s)
        return [
            RGB.hsv(hsv.h, saturation),
            RGB.hsv(hsv.h + 0.07, saturation * 0.9),
            RGB.hsv(hsv.h - 0.08, saturation),
            RGB.hsv(hsv.h + 0.5, saturation * 0.55, 0.6)
        ].map(\.swiftUIColor)
    }
}

extension View {
    func card(padding: CGFloat = 16) -> some View {
        modifier(CardBackground(padding: padding))
    }
}

extension RGB {
    init(unit red: Double, _ green: Double, _ blue: Double) {
        func byte(_ value: Double) -> UInt8 {
            UInt8((max(0, min(1, value)) * 255).rounded())
        }
        self.init(r: byte(red), g: byte(green), b: byte(blue))
    }

    var swiftUIColor: Color {
        Color(red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255)
    }

    /// Hue and saturation in 0...1, value in 0...1.
    var hsv: (h: Double, s: Double, v: Double) {
        let red = Double(r) / 255, green = Double(g) / 255, blue = Double(b) / 255
        let high = max(red, green, blue)
        let low = min(red, green, blue)
        let delta = high - low
        var hue = 0.0
        if delta > 0 {
            if high == red {
                hue = (green - blue) / delta
            } else if high == green {
                hue = (blue - red) / delta + 2
            } else {
                hue = (red - green) / delta + 4
            }
            hue /= 6
            if hue < 0 { hue += 1 }
        }
        return (hue, high == 0 ? 0 : delta / high, high)
    }

    static func hsv(_ hue: Double, _ saturation: Double, _ value: Double = 1) -> RGB {
        let wrapped = hue - floor(hue)
        let sector = wrapped * 6
        let index = Int(sector) % 6
        let fraction = sector - floor(sector)
        let p = value * (1 - saturation)
        let q = value * (1 - saturation * fraction)
        let t = value * (1 - saturation * (1 - fraction))
        let rgb: (Double, Double, Double)
        switch index {
        case 0: rgb = (value, t, p)
        case 1: rgb = (q, value, p)
        case 2: rgb = (p, value, t)
        case 3: rgb = (p, q, value)
        case 4: rgb = (t, p, value)
        default: rgb = (value, p, q)
        }
        return RGB(unit: rgb.0, rgb.1, rgb.2)
    }

    /// Approximate on-screen color of a white color temperature.
    static func kelvin(_ kelvin: Int) -> RGB {
        let temperature = Double(min(40000, max(1000, kelvin))) / 100
        let red = temperature <= 66 ? 255 : 329.698727446 * pow(temperature - 60, -0.1332047592)
        let green = temperature <= 66
            ? 99.4708025861 * log(temperature) - 161.1195681661
            : 288.1221695283 * pow(temperature - 60, -0.0755148492)
        let blue: Double
        if temperature >= 66 {
            blue = 255
        } else if temperature <= 19 {
            blue = 0
        } else {
            blue = 138.5177312231 * log(temperature - 10) - 305.0447927307
        }
        return RGB(unit: red / 255, green / 255, blue / 255)
    }
}

extension LightStatus {
    /// What the string looks like: the RGB color, or the tint of its white temperature.
    var displayColor: RGB {
        if isWhite, let kelvin = colorTemInKelvin { return RGB.kelvin(kelvin) }
        return color
    }
}
