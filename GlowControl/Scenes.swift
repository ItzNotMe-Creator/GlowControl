import SwiftUI

struct NamedColor: Identifiable {
    let name: String
    let rgb: RGB
    var id: String { name }

    static let palette = [
        NamedColor(name: "Red", rgb: RGB(r: 255, g: 0, b: 0)),
        NamedColor(name: "Orange", rgb: RGB(r: 255, g: 110, b: 0)),
        NamedColor(name: "Yellow", rgb: RGB(r: 255, g: 210, b: 0)),
        NamedColor(name: "Green", rgb: RGB(r: 0, g: 255, b: 0)),
        NamedColor(name: "Cyan", rgb: RGB(r: 0, g: 230, b: 255)),
        NamedColor(name: "Blue", rgb: RGB(r: 0, g: 0, b: 255)),
        NamedColor(name: "Purple", rgb: RGB(r: 140, g: 0, b: 255)),
        NamedColor(name: "Pink", rgb: RGB(r: 255, g: 40, b: 160))
    ]
}

struct WhitePreset: Identifiable {
    let name: String
    let kelvin: Int
    var id: Int { kelvin }

    static let all = [
        WhitePreset(name: "Candle", kelvin: 2200),
        WhitePreset(name: "Warm", kelvin: 2700),
        WhitePreset(name: "Soft", kelvin: 3500),
        WhitePreset(name: "Neutral", kelvin: 4500),
        WhitePreset(name: "Cool", kelvin: 6500)
    ]
}

/// An animated scene: the whole string moves through `colors`, fading or cutting between them.
struct Effect: Codable, Hashable {
    var colors: [RGB]
    /// Seconds spent on each color.
    var seconds: Double
    var fade: Bool
    var shuffle = false
}

/// A scene the user made in the scene maker.
struct CustomScene: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var effect: Effect

    var scene: LightScene {
        let sceneID = "custom-\(id.uuidString)"
        if effect.colors.count == 1 {
            return LightScene(id: sceneID, name: name, symbol: "paintbrush.pointed.fill", kind: .color(effect.colors[0], 100))
        }
        return LightScene(id: sceneID, name: name, symbol: "paintbrush.pointed.fill", kind: .effect(effect))
    }
}

struct LightScene: Identifiable {
    enum Kind {
        case color(RGB, Int)
        case white(Int, Int)
        case effect(Effect)
    }

    let id: String
    let name: String
    let symbol: String
    let kind: Kind

    var isEffect: Bool {
        if case .effect = kind { return true }
        return false
    }

    var tileColors: [Color] {
        switch kind {
        case .color(let rgb, _):
            return [rgb.swiftUIColor, rgb.swiftUIColor.opacity(0.45)]
        case .white(let kelvin, _):
            let tint = RGB.kelvin(kelvin).swiftUIColor
            return [tint, tint.opacity(0.45)]
        case .effect(let effect):
            return effect.colors.map(\.swiftUIColor)
        }
    }

    /// Whether the light's live status shows this scene.
    func isShowing(on status: LightStatus?, running: String?) -> Bool {
        switch kind {
        case .effect:
            return running == id
        case .color(let rgb, let level):
            guard let status, status.isOn, running == nil else { return false }
            return !status.isWhite && status.color == rgb && status.brightness == level
        case .white(let kelvin, let level):
            guard let status, status.isOn, running == nil else { return false }
            return status.colorTemInKelvin == kelvin && status.brightness == level
        }
    }

    static let all: [LightScene] = [
        LightScene(id: "sunset", name: "Sunset", symbol: "sun.horizon.fill", kind: .color(RGB(r: 255, g: 94, b: 32), 80)),
        LightScene(id: "candle", name: "Candlelight", symbol: "flame.fill", kind: .white(2200, 45)),
        LightScene(id: "cozy", name: "Cozy", symbol: "cup.and.saucer.fill", kind: .white(2700, 70)),
        LightScene(id: "reading", name: "Reading", symbol: "book.fill", kind: .white(4500, 100)),
        LightScene(id: "daylight", name: "Daylight", symbol: "sun.max.fill", kind: .white(6500, 100)),
        LightScene(id: "ocean", name: "Ocean", symbol: "water.waves", kind: .color(RGB(r: 0, g: 105, b: 255), 75)),
        LightScene(id: "forest", name: "Forest", symbol: "leaf.fill", kind: .color(RGB(r: 20, g: 200, b: 70), 70)),
        LightScene(id: "romance", name: "Romance", symbol: "heart.fill", kind: .color(RGB(r: 255, g: 30, b: 90), 50)),
        LightScene(id: "movie", name: "Movie", symbol: "film.fill", kind: .color(RGB(r: 40, g: 40, b: 200), 20)),
        LightScene(id: "night", name: "Night light", symbol: "moon.stars.fill", kind: .color(RGB(r: 255, g: 120, b: 30), 5)),
        LightScene(id: "aurora", name: "Aurora", symbol: "sparkles", kind: .effect(Effect(colors: [
            RGB(r: 47, g: 194, b: 255), RGB(r: 109, g: 89, b: 255),
            RGB(r: 224, g: 88, b: 202), RGB(r: 33, g: 229, b: 197)
        ], seconds: 3, fade: true))),
        LightScene(id: "rainbow", name: "Rainbow", symbol: "rainbow", kind: .effect(Effect(colors: [
            RGB(r: 255, g: 0, b: 0), RGB(r: 255, g: 120, b: 0), RGB(r: 255, g: 220, b: 0),
            RGB(r: 0, g: 220, b: 0), RGB(r: 0, g: 90, b: 255), RGB(r: 150, g: 0, b: 255)
        ], seconds: 2, fade: true))),
        LightScene(id: "festive", name: "Festive", symbol: "gift.fill", kind: .effect(Effect(colors: [
            RGB(r: 255, g: 0, b: 0), RGB(r: 0, g: 200, b: 40), RGB(r: 255, g: 170, b: 60)
        ], seconds: 1.5, fade: false))),
        LightScene(id: "party", name: "Party", symbol: "party.popper.fill", kind: .effect(Effect(colors: [
            RGB(r: 255, g: 0, b: 140), RGB(r: 0, g: 220, b: 255), RGB(r: 255, g: 230, b: 0), RGB(r: 120, g: 0, b: 255)
        ], seconds: 0.5, fade: false, shuffle: true))),
        LightScene(id: "fire", name: "Campfire", symbol: "fireplace.fill", kind: .effect(Effect(colors: [
            RGB(r: 255, g: 60, b: 0), RGB(r: 255, g: 110, b: 10), RGB(r: 255, g: 40, b: 0), RGB(r: 255, g: 150, b: 30)
        ], seconds: 0.4, fade: true, shuffle: true))),
        LightScene(id: "breeze", name: "Ocean breeze", symbol: "wind", kind: .effect(Effect(colors: [
            RGB(r: 0, g: 60, b: 255), RGB(r: 0, g: 200, b: 255), RGB(r: 0, g: 255, b: 170)
        ], seconds: 4, fade: true))),
        LightScene(id: "strobe", name: "Strobe", symbol: "light.beacon.max.fill", kind: .effect(Effect(colors: [
            RGB(r: 255, g: 0, b: 0), RGB(r: 0, g: 40, b: 255)
        ], seconds: 0.3, fade: false))),
        LightScene(id: "candy", name: "Candy", symbol: "birthday.cake.fill", kind: .effect(Effect(colors: [
            RGB(r: 255, g: 80, b: 180), RGB(r: 140, g: 90, b: 255), RGB(r: 80, g: 220, b: 255), RGB(r: 255, g: 200, b: 80)
        ], seconds: 2.5, fade: true)))
    ]
}
