import Foundation
import SwiftUI
import UIKit

@MainActor
final class ControlModel: ObservableObject {
    struct Favorite: Identifiable, Codable {
        let id: UUID
        let name: String
        let color: RGB
        let brightness: Int
        /// Set when the favorite is a white color temperature instead of an RGB color.
        let kelvin: Int?

        var commands: [LANCommand] {
            if let kelvin { return [.white(kelvin), .brightness(brightness)] }
            return [.color(color), .brightness(brightness)]
        }

        var previewColor: RGB { kelvin.map(RGB.kelvin) ?? color }
    }

    @Published private(set) var devices: [LANDevice] = []
    @Published private(set) var nearby: [LANDevice] = []
    @Published private(set) var selected: LANDevice?
    @Published private(set) var state: LightStatus?
    @Published private(set) var busy = false
    @Published private(set) var message = "Enable LAN Control in Govee Home, then connect to your light."
    @Published private(set) var favorites: [Favorite] = []
    @Published private(set) var timer: Date?
    /// The animated scene that is running while the app is open, if any.
    @Published private(set) var runningScene: String? {
        didSet {
            if runningScene == nil {
                effectTask?.cancel()
                effectTask = nil
                effectColor = nil
            }
        }
    }
    /// The color an animated scene is showing right now, for the on-screen preview.
    @Published private(set) var effectColor: RGB?
    @Published private(set) var customScenes: [CustomScene] = []
    /// Set by live modes (wand, music) that drive the lights directly, so the app can glow along.
    @Published var liveOverride: RGB?

    /// The color the lights are showing right now, or nil when they are off or unknown.
    var liveColor: RGB? {
        if let liveOverride { return liveOverride }
        if let effectColor { return effectColor }
        guard let state, state.isOn else { return nil }
        return state.displayColor
    }
    @Published private(set) var lastUpdate: Date?
    @Published var deviceName = "Outdoor lights" {
        didSet { defaults.set(deviceName, forKey: nameKey) }
    }

    private var effectTask: Task<Void, Never>?
    private var handlingClaps = false

    private let defaults = UserDefaults.standard
    private let deviceKey = SavedLights.deviceKey
    private let selectionKey = SavedLights.selectionKey
    private let favoriteKey = SavedLights.favoriteKey
    private let nameKey = "glow.device.name"
    private let customSceneKey = SavedLights.customSceneKey

    init() {
        devices = SavedLights.devices
        selected = SavedLights.selected
        favorites = SavedLights.favorites
        customScenes = SavedLights.customScenes
        if let name = defaults.string(forKey: nameKey), !name.isEmpty {
            deviceName = name
        }
    }

    var statusSummary: String {
        guard let state else {
            if selected == nil { return "Not connected" }
            return busy ? "Connecting…" : "Offline"
        }
        guard state.isOn else { return "Off · Brightness \(state.brightness)%" }
        if let kelvin = state.colorTemInKelvin, state.isWhite {
            return "On · \(kelvin)K white · \(state.brightness)%"
        }
        return "On · Brightness \(state.brightness)%"
    }

    func discover() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            nearby = try await LAN.discover()
            message = nearby.isEmpty
                ? "No H7025 replied. Check LAN Control, Wi-Fi, and the multicast entitlement, or enter its IP."
                : "Choose the H7025 you own or have permission to control."
        } catch is CancellationError {
        } catch {
            message = "\(error.localizedDescription) Discovery requires Apple’s multicast entitlement. You can connect by IP."
        }
    }

    func connect(_ device: LANDevice) async {
        guard await acquire() else { return }
        defer { busy = false }
        message = "Connecting to \(device.ip)…"
        let clock = ContinuousClock()
        let start = clock.now
        while true {
            do {
                let response = try await LAN.exchange(ip: device.ip)
                timer = nil
                runningScene = nil
                remember(device)
                update(response)
                message = "Connected. Live status received over Wi-Fi."
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                return
            } catch is CancellationError {
                return
            } catch LANError.localNetworkDenied where clock.now - start < .seconds(45) {
                // The first send fails while iOS shows the Local Network prompt. Keep trying until it is allowed.
                message = "Tap Allow when iOS asks for Local Network access. Waiting…"
            } catch LANError.timeout where clock.now - start < .seconds(12) {
                message = "No reply yet from \(device.ip). Trying again…"
            } catch {
                message = error.localizedDescription
                return
            }
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
        }
    }

    func refresh() async {
        guard let device = selected, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            update(try await LAN.exchange(ip: device.ip))
            if message.hasPrefix("No status") || message == "Reconnecting…" || message.hasPrefix("Wi-Fi unavailable") {
                message = "Connection restored."
            }
        } catch is CancellationError {
        } catch {
            state = nil
            guard device.device != nil, let nearby = try? await LAN.discover(),
                  let updated = nearby.first(where: { $0.id == device.id && $0.ip != device.ip }),
                  let status = try? await LAN.exchange(ip: updated.ip) else {
                message = "Wi-Fi unavailable · \(error.localizedDescription)"
                return
            }
            remember(updated)
            update(status)
            message = "Reconnected at \(updated.ip)."
        }
    }

    /// Sends commands; color, white and brightness changes switch the string on first so they are visible.
    func apply(_ commands: [LANCommand]) async {
        await send(state?.isOn == false ? [.power(true)] + commands : commands)
    }

    func setPower(_ on: Bool) async {
        await send([.power(on)])
    }

    /// Two claps switch the lights, three pick a clearly different random color.
    func clapped(_ count: Int) async {
        // Skip claps while the wand is painting or an earlier clap is still being handled.
        guard selected != nil, liveOverride == nil, !handlingClaps else { return }
        handlingClaps = true
        defer { handlingClaps = false }
        guard let state else {
            message = "Heard your claps, but the lights are offline."
            return
        }
        if count == 2 {
            await setPower(!state.isOn)
        } else {
            let hue = (liveColor ?? state.displayColor).hsv.h + Double.random(in: 0.2...0.8)
            await apply([.color(RGB.hsv(hue, 1))])
        }
    }

    func play(_ scene: LightScene) async {
        switch scene.kind {
        case .color(let rgb, let level):
            await apply([.color(rgb), .brightness(level)])
        case .white(let kelvin, let level):
            await apply([.white(kelvin), .brightness(level)])
        case .effect(let effect):
            if runningScene == scene.id {
                runningScene = nil
                message = "\(scene.name) stopped."
                return
            }
            await startEffect(effect, id: scene.id)
            if runningScene == scene.id {
                message = "\(scene.name) runs while Glow Control is open."
            }
        }
    }

    /// Runs an animated effect with fire-and-forget writes, about ten frames a second when fading.
    func startEffect(_ effect: Effect, id: String) async {
        runningScene = nil
        guard let device = selected, !effect.colors.isEmpty else { return }
        if state?.isOn == false { await send([.power(true)], feedback: false) }
        let sender: LAN.Sender
        do {
            sender = try LAN.Sender(ip: device.ip)
        } catch {
            message = error.localizedDescription
            return
        }
        runningScene = id
        UISelectionFeedbackGenerator().selectionChanged()
        let colors = effect.colors
        let seconds = max(0.15, effect.seconds)
        let frame = 0.1
        effectTask = Task { [weak self] in
            var index = 0
            var from = colors[0]
            var last: RGB?
            func nextIndex() -> Int {
                guard colors.count > 1 else { return 0 }
                if effect.shuffle {
                    var pick = Int.random(in: 0..<colors.count)
                    while pick == index { pick = Int.random(in: 0..<colors.count) }
                    return pick
                }
                return (index + 1) % colors.count
            }
            while !Task.isCancelled {
                index = nextIndex()
                let to = colors[index]
                let steps = effect.fade ? max(1, Int((seconds / frame).rounded())) : 1
                for step in 1...steps {
                    guard !Task.isCancelled else { return }
                    let color = effect.fade ? from.mixed(with: to, amount: Double(step) / Double(steps)) : to
                    if last.map({ $0.difference(from: color) >= 6 }) ?? true {
                        try? sender.send(.color(color))
                        last = color
                        self?.effectColor = color
                    }
                    try? await Task.sleep(for: .seconds(effect.fade ? frame : seconds))
                }
                from = to
            }
        }
    }

    func saveCustomScene(_ scene: CustomScene) {
        if let index = customScenes.firstIndex(where: { $0.id == scene.id }) {
            customScenes[index] = scene
        } else {
            customScenes.append(scene)
        }
        defaults.set(try? JSONEncoder().encode(customScenes), forKey: customSceneKey)
        GlowShortcuts.updateAppShortcutParameters()
    }

    func deleteCustomScene(_ scene: CustomScene) {
        if runningScene == scene.scene.id { runningScene = nil }
        customScenes.removeAll { $0.id == scene.id }
        defaults.set(try? JSONEncoder().encode(customScenes), forKey: customSceneKey)
        GlowShortcuts.updateAppShortcutParameters()
    }

    func send(_ commands: [LANCommand], feedback: Bool = true, verify: Bool = true) async {
        guard selected != nil else { return }
        if feedback { runningScene = nil }
        guard await acquire() else { return }
        defer { busy = false }
        guard let selected else { return }
        do {
            var response = try await LAN.exchange(ip: selected.ip, commands: commands)
            // The H7025 status can lag a command by about half a second, so check again before reporting a mismatch.
            var checks = 0
            while verify, !response.matches(commands), checks < 4 {
                checks += 1
                try await Task.sleep(for: .milliseconds(400))
                response = try await LAN.exchange(ip: selected.ip)
            }
            update(response)
            guard verify else { return }
            if response.matches(commands) {
                message = "Light reported the requested setting."
                if feedback { UISelectionFeedbackGenerator().selectionChanged() }
            } else {
                message = "The light replied with different settings. Check the live readings."
            }
        } catch is CancellationError {
        } catch {
            state = nil
            runningScene = nil
            message = error.localizedDescription
        }
    }

    func run() async {
        if selected != nil { message = "Reconnecting…" }
        await refresh()
        var elapsed = 0
        while !Task.isCancelled {
            do {
                try await Task.sleep(for: .seconds(2))
            } catch { return }
            elapsed += 2
            guard selected != nil, !busy else { continue }
            if let timer, timer <= .now {
                self.timer = nil
                runningScene = nil
                await send([.power(false)], feedback: false)
            } else if elapsed >= 6 {
                await refresh()
                elapsed = 0
            }
        }
    }

    func pause() {
        timer = nil
        runningScene = nil
    }

    /// Stops an animated scene so live control (the wand) is not overwritten.
    func stopScene() {
        runningScene = nil
    }

    /// Takes over what Siri or a shortcut just did, so the app shows it straight away.
    func adopt(_ status: LightStatus) {
        update(status)
        message = "Changed by Siri or a shortcut."
    }

    func setTimer(minutes: Int) {
        timer = Date.now.addingTimeInterval(Double(minutes) * 60)
    }

    func cancelTimer() { timer = nil }

    /// Saves the light's current color (or white temperature) and brightness.
    func saveFavorite(name: String) {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let state else { return }
        let kelvin = state.isWhite ? state.colorTemInKelvin : nil
        favorites.append(Favorite(id: UUID(), name: title, color: state.color, brightness: max(1, state.brightness), kelvin: kelvin))
        persistFavorites()
    }

    func removeFavorite(_ favorite: Favorite) {
        favorites.removeAll { $0.id == favorite.id }
        persistFavorites()
    }

    func forget() {
        guard let selected, !busy else { return }
        devices.removeAll { $0.id == selected.id }
        defaults.set(try? JSONEncoder().encode(devices), forKey: deviceKey)
        defaults.removeObject(forKey: selectionKey)
        self.selected = nil
        state = nil
        pause()
        message = "Light removed from this iPhone."
    }

    /// Waits briefly for a status poll to finish so a tap is not dropped.
    private func acquire() async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(5)
        while busy {
            guard clock.now < deadline, !Task.isCancelled else { return false }
            try? await Task.sleep(for: .milliseconds(100))
        }
        busy = true
        return true
    }

    private func update(_ status: LightStatus) {
        state = status
        lastUpdate = .now
    }

    private func remember(_ device: LANDevice) {
        devices.removeAll { $0.id == device.id || $0.ip == device.ip }
        devices.append(device)
        selected = device
        defaults.set(try? JSONEncoder().encode(devices), forKey: deviceKey)
        defaults.set(device.id, forKey: selectionKey)
    }

    private func persistFavorites() {
        defaults.set(try? JSONEncoder().encode(favorites), forKey: favoriteKey)
        GlowShortcuts.updateAppShortcutParameters()
    }
}

extension RGB {
    func mixed(with other: RGB, amount: Double) -> RGB {
        let t = min(1, max(0, amount))
        func blend(_ a: UInt8, _ b: UInt8) -> UInt8 { UInt8((Double(a) + (Double(b) - Double(a)) * t).rounded()) }
        return RGB(r: blend(r, other.r), g: blend(g, other.g), b: blend(b, other.b))
    }

    func difference(from other: RGB) -> Int {
        abs(Int(r) - Int(other.r)) + abs(Int(g) - Int(other.g)) + abs(Int(b) - Int(other.b))
    }
}

/// What the app saved on this iPhone. Siri reads the same data without opening the app.
enum SavedLights {
    static let deviceKey = "glow.lan.devices"
    static let selectionKey = "glow.lan.selection"
    static let favoriteKey = "glow.favorites"
    static let customSceneKey = "glow.customScenes"

    static var devices: [LANDevice] { read(deviceKey) }
    static var favorites: [ControlModel.Favorite] { read(favoriteKey) }
    static var customScenes: [CustomScene] { read(customSceneKey) }
    static var selected: LANDevice? {
        let id = UserDefaults.standard.string(forKey: selectionKey)
        return devices.first { $0.id == id }
    }

    private static func read<T: Decodable>(_ key: String) -> [T] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([T].self, from: data)) ?? []
    }
}
