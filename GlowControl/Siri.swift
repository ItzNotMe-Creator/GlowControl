import AppIntents
import Foundation
import SwiftUI

// Siri and Shortcuts actions. They run in the background without opening the app, so a sunset
// automation also works while the iPhone is locked. That means the app's own passcode does not
// apply to them. Spoken text is translated in en.lproj and nl.lproj.

extension Notification.Name {
    /// Sent before Siri changes the lights, so a running scene or Music mode stops fighting it.
    static let siriWillControlLights = Notification.Name("glow.siri.will")
    /// Sent afterwards with the light's new `LightStatus`.
    static let siriDidControlLights = Notification.Name("glow.siri.did")
}

enum SiriLightError: Error, CustomLocalizedStringResourceConvertible {
    case notConnected, noReply, sceneGone

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .notConnected:
            return "Open Glow Control and connect your lights first."
        case .noReply:
            return "The lights did not answer. Check that they have power and that your iPhone is on your home Wi-Fi."
        case .sceneGone:
            return "That scene no longer exists in Glow Control."
        }
    }
}

enum SiriLights {
    /// Sends commands and waits for the light to confirm them. Stays well under the 30 seconds iOS allows.
    static func apply(_ commands: [LANCommand]) async throws {
        guard let device = SavedLights.selected else { throw SiriLightError.notConnected }
        await MainActor.run {
            NotificationCenter.default.post(name: .siriWillControlLights, object: nil)
        }
        // Wi-Fi can need a moment to wake up on a locked iPhone, so try a few times.
        for _ in 0..<3 {
            if let status = await confirmed(commands, sending: commands, ip: device.ip) {
                await finish(status)
                return
            }
            try await Task.sleep(for: .milliseconds(500))
        }
        // Replies may not reach a locked iPhone while sending still works, so send without waiting too.
        if let sender = try? LAN.Sender(ip: device.ip) {
            for _ in 0..<3 {
                for command in commands {
                    try? sender.send(command)
                    try await Task.sleep(for: .milliseconds(150))
                }
            }
        }
        guard let status = await confirmed(commands, sending: [], ip: device.ip) else {
            throw SiriLightError.noReply
        }
        await finish(status)
    }

    private static func confirmed(_ wanted: [LANCommand], sending: [LANCommand], ip: String) async -> LightStatus? {
        guard var status = try? await LAN.exchange(ip: ip, commands: sending) else { return nil }
        // The H7025 status can lag a command by about half a second.
        for _ in 0..<3 where !status.matches(wanted) {
            try? await Task.sleep(for: .milliseconds(400))
            guard let next = try? await LAN.exchange(ip: ip) else { return nil }
            status = next
        }
        return status.matches(wanted) ? status : nil
    }

    private static func finish(_ status: LightStatus) async {
        await MainActor.run {
            NotificationCenter.default.post(name: .siriDidControlLights, object: status)
        }
    }
}

// MARK: Scenes and colors Siri knows

/// A still scene, a saved favorite, or a one-color scene from the scene maker.
/// Animated scenes are left out: iOS does not let the app keep animating in the background.
struct SiriScene: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Light scene"
    static var defaultQuery = SiriSceneQuery()

    let id: String
    let name: String
    let symbol: String
    let synonyms: [String]
    let commands: [LANCommand]

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(name)",
            image: .init(systemName: symbol),
            synonyms: synonyms.map { "\($0)" }
        )
    }

    static var available: [SiriScene] {
        let favorites = SavedLights.favorites.map {
            SiriScene(id: "favorite-\($0.id.uuidString)", name: $0.name, symbol: "star.fill",
                      synonyms: [], commands: [.power(true)] + $0.commands)
        }
        let scenes = (SavedLights.customScenes.map(\.scene) + LightScene.all).compactMap(SiriScene.init(scene:))
        return favorites + scenes
    }

    /// Dutch names, so Siri in Dutch understands the built-in scenes too.
    static let dutchNames: [String: [String]] = [
        "sunset": ["Zonsondergang"],
        "candle": ["Kaarslicht"],
        "cozy": ["Gezellig", "Knus"],
        "reading": ["Lezen"],
        "daylight": ["Daglicht"],
        "ocean": ["Oceaan", "Zee"],
        "forest": ["Bos"],
        "romance": ["Romantisch", "Romantiek"],
        "movie": ["Film"],
        "night": ["Nachtlamp", "Nachtlampje"]
    ]
}

extension SiriScene {
    init?(scene: LightScene) {
        let commands: [LANCommand]
        switch scene.kind {
        case .color(let rgb, let level): commands = [.power(true), .color(rgb), .brightness(level)]
        case .white(let kelvin, let level): commands = [.power(true), .white(kelvin), .brightness(level)]
        case .effect: return nil
        }
        self.init(id: scene.id, name: scene.name, symbol: scene.symbol,
                  synonyms: Self.dutchNames[scene.id] ?? [], commands: commands)
    }
}

struct SiriSceneQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [SiriScene] {
        let wanted = Set(identifiers)
        return SiriScene.available.filter { wanted.contains($0.id) }
    }

    func entities(matching string: String) async throws -> [SiriScene] {
        SiriScene.available.filter { scene in
            ([scene.name] + scene.synonyms).contains { $0.localizedCaseInsensitiveContains(string) }
        }
    }

    func suggestedEntities() async throws -> [SiriScene] {
        SiriScene.available
    }
}

enum SiriColor: String, AppEnum {
    case red, orange, yellow, green, cyan, blue, purple, pink

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Light color"
    static var caseDisplayRepresentations: [SiriColor: DisplayRepresentation] = [
        .red: "red",
        .orange: "orange",
        .yellow: "yellow",
        .green: "green",
        .cyan: "cyan",
        .blue: "blue",
        .purple: "purple",
        .pink: "pink"
    ]

    /// The same colors as the app's quick colors.
    var rgb: RGB {
        switch self {
        case .red: RGB(r: 255, g: 0, b: 0)
        case .orange: RGB(r: 255, g: 110, b: 0)
        case .yellow: RGB(r: 255, g: 210, b: 0)
        case .green: RGB(r: 0, g: 255, b: 0)
        case .cyan: RGB(r: 0, g: 230, b: 255)
        case .blue: RGB(r: 0, g: 0, b: 255)
        case .purple: RGB(r: 140, g: 0, b: 255)
        case .pink: RGB(r: 255, g: 40, b: 160)
        }
    }
}

// MARK: Actions

struct TurnLightsOnIntent: AppIntent {
    static var title: LocalizedStringResource = "Turn on the lights"
    static var description = IntentDescription("Turns on your outdoor lights with their last color.")
    static var authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await SiriLights.apply([.power(true)])
        return .result(dialog: "The lights are on.")
    }
}

struct TurnLightsOffIntent: AppIntent {
    static var title: LocalizedStringResource = "Turn off the lights"
    static var description = IntentDescription("Turns off your outdoor lights.")
    static var authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await SiriLights.apply([.power(false)])
        return .result(dialog: "The lights are off.")
    }
}

struct SetLightSceneIntent: AppIntent {
    static var title: LocalizedStringResource = "Set a light scene"
    static var description = IntentDescription("Turns on your outdoor lights in a scene or one of your favorites.")
    static var authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @Parameter(title: "Light scene")
    var scene: SiriScene

    static var parameterSummary: some ParameterSummary {
        Summary("Set the lights to \(\.$scene)")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        // A shortcut keeps a copy of the scene, so look up what it contains now.
        guard let current = SiriScene.available.first(where: { $0.id == scene.id }) else {
            throw SiriLightError.sceneGone
        }
        try await SiriLights.apply(current.commands)
        return .result(dialog: "\(current.name) is on.")
    }
}

struct SetLightColorIntent: AppIntent {
    static var title: LocalizedStringResource = "Set the light color"
    static var description = IntentDescription("Turns on your outdoor lights in a color.")
    static var authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @Parameter(title: "Light color")
    var color: SiriColor

    static var parameterSummary: some ParameterSummary {
        Summary("Make the lights \(\.$color)")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await SiriLights.apply([.power(true), .color(color.rgb)])
        return .result(dialog: "The new color is on.")
    }
}

struct SetLightBrightnessIntent: AppIntent {
    static var title: LocalizedStringResource = "Set the light brightness"
    static var description = IntentDescription("Turns on your outdoor lights at a brightness from 1 to 100 percent.")
    static var authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @Parameter(title: "Brightness percentage", controlStyle: .slider, inclusiveRange: (1, 100))
    var level: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Set the lights to \(\.$level) percent")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await SiriLights.apply([.power(true), .brightness(level)])
        return .result(dialog: "The brightness is set to \(level) percent.")
    }
}

struct GlowShortcuts: AppShortcutsProvider {
    static var shortcutTileColor: ShortcutTileColor = .purple

    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: TurnLightsOnIntent(),
            phrases: [
                "Turn on the lights with \(.applicationName)",
                "Turn on \(.applicationName)",
                "\(.applicationName) on"
            ],
            shortTitle: "Lights on",
            systemImageName: "lightbulb.fill"
        )
        AppShortcut(
            intent: TurnLightsOffIntent(),
            phrases: [
                "Turn off the lights with \(.applicationName)",
                "Turn off \(.applicationName)",
                "\(.applicationName) off"
            ],
            shortTitle: "Lights off",
            systemImageName: "lightbulb.slash.fill"
        )
        AppShortcut(
            intent: SetLightSceneIntent(),
            phrases: [
                "Set \(\.$scene) with \(.applicationName)",
                "Set a scene with \(.applicationName)"
            ],
            shortTitle: "Set a scene",
            systemImageName: "sparkles"
        )
        AppShortcut(
            intent: SetLightColorIntent(),
            phrases: [
                "Make the lights \(\.$color) with \(.applicationName)",
                "Change the color with \(.applicationName)"
            ],
            shortTitle: "Change color",
            systemImageName: "paintpalette.fill"
        )
        AppShortcut(
            intent: SetLightBrightnessIntent(),
            phrases: [
                "Set the brightness with \(.applicationName)",
                "Dim the lights with \(.applicationName)"
            ],
            shortTitle: "Set brightness",
            systemImageName: "sun.max.fill"
        )
    }
}

// MARK: Help screen

/// Explains the voice commands and the sunset automation, with the button names iOS shows in Dutch or English.
struct SiriView: View {
    var tint: RGB?

    private let dutch = Locale.preferredLanguages.first?.hasPrefix("nl") ?? false

    private var phrases: [(symbol: String, text: String)] {
        dutch ? [
            ("lightbulb.fill", "Zet de lampen aan met Glow Control"),
            ("lightbulb.slash.fill", "Zet de lampen uit met Glow Control"),
            ("sparkles", "Zet Zonsondergang aan met Glow Control"),
            ("paintpalette.fill", "Maak de lampen blauw met Glow Control"),
            ("sun.max.fill", "Dim de lampen met Glow Control")
        ] : [
            ("lightbulb.fill", "Turn on the lights with Glow Control"),
            ("lightbulb.slash.fill", "Turn off the lights with Glow Control"),
            ("sparkles", "Set Sunset with Glow Control"),
            ("paintpalette.fill", "Make the lights blue with Glow Control"),
            ("sun.max.fill", "Dim the lights with Glow Control")
        ]
    }

    private var steps: [String] {
        dutch ? [
            "Open the Opdrachten app and go to Automatisering.",
            "Tap +, then choose Tijdstip.",
            "Choose Zonsondergang and Dagelijks.",
            "Choose Voer onmiddellijk uit, so it never asks first. Then tap Volgende.",
            "Search for Glow Control and pick Stel een lichtscène in or Zet de lampen aan."
        ] : [
            "Open the Shortcuts app and go to Automation.",
            "Tap +, then choose Time of Day.",
            "Choose Sunset and Daily.",
            "Choose Run Immediately, so it never asks first. Then tap Next.",
            "Search for Glow Control and pick Set a light scene or Turn on the lights."
        ]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 14) {
                    Label("Say “Hey Siri…”", systemImage: "mic.fill").font(.headline)
                    ForEach(phrases, id: \.text) { phrase in
                        HStack(spacing: 12) {
                            Image(systemName: phrase.symbol)
                                .foregroundStyle(Theme.accent)
                                .frame(width: 26)
                            Text(phrase.text).font(.subheadline)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    Text(dutch
                         ? "These are for Siri in Dutch. If your Siri speaks English, say “Turn on the lights with Glow Control”."
                         : "Siri also knows your favorites by name.")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryText)
                }
                .card()

                VStack(alignment: .leading, spacing: 14) {
                    Label("On by itself at sunset", systemImage: "sunset.fill").font(.headline)
                    ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text("\(index + 1)")
                                .font(.footnote.weight(.bold))
                                .frame(width: 26, height: 26)
                                .background(Theme.accent.opacity(0.25), in: Circle())
                            Text(step).font(.subheadline)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    Text("Make a second one at your bedtime that turns the lights off.")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryText)
                    ShortcutsLink()
                        .shortcutsLinkStyle(.darkOutline)
                        .frame(maxWidth: .infinity)
                }
                .card()

                VStack(alignment: .leading, spacing: 12) {
                    Label("Good to know", systemImage: "info.circle.fill").font(.headline)
                    Label("Your iPhone has to be home on Wi-Fi, and the lights need power.", systemImage: "wifi")
                    Label("Siri and automations work without your Glow Control passcode.", systemImage: "lock.open.fill")
                    Label("Moving scenes like Aurora and Party only run inside the app.", systemImage: "sparkles")
                }
                .font(.subheadline)
                .card()
            }
            .padding(16)
        }
        .background(LiveBackground(tint: tint))
        .navigationTitle("Siri & sunset")
        .navigationBarTitleDisplayMode(.inline)
    }
}
