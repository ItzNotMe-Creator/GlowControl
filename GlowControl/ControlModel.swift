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
    }

    @Published private(set) var devices: [LANDevice] = []
    @Published private(set) var nearby: [LANDevice] = []
    @Published private(set) var selected: LANDevice?
    @Published private(set) var state: LightStatus?
    @Published private(set) var busy = false
    @Published private(set) var message = "Enable LAN Control in Govee Home, then connect to your light."
    @Published private(set) var favorites: [Favorite] = []
    @Published private(set) var timer: Date?
    @Published private(set) var ambient = false
    private var effectStep = 0

    private let defaults = UserDefaults.standard
    private let deviceKey = "glow.lan.devices"
    private let selectionKey = "glow.lan.selection"
    private let favoriteKey = "glow.favorites"

    init() {
        if let data = defaults.data(forKey: deviceKey),
           let saved = try? JSONDecoder().decode([LANDevice].self, from: data) {
            devices = saved
            selected = saved.first { $0.id == defaults.string(forKey: selectionKey) }
        }
        if let data = defaults.data(forKey: favoriteKey),
           let saved = try? JSONDecoder().decode([Favorite].self, from: data) {
            favorites = saved
        }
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
                ambient = false
                remember(device)
                state = response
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
            state = try await LAN.exchange(ip: device.ip)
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
            state = status
            message = "Reconnected at \(updated.ip)."
        }
    }

    func send(_ commands: [LANCommand], feedback: Bool = true) async {
        guard selected != nil else { return }
        if feedback { ambient = false }
        guard await acquire() else { return }
        defer { busy = false }
        guard let selected else { return }
        do {
            var response = try await LAN.exchange(ip: selected.ip, commands: commands)
            // The H7025 status can lag a command by about half a second, so check again before reporting a mismatch.
            var checks = 0
            while !matches(response, commands: commands), checks < 4 {
                checks += 1
                try await Task.sleep(for: .milliseconds(400))
                response = try await LAN.exchange(ip: selected.ip)
            }
            state = response
            if matches(response, commands: commands) {
                message = "Light reported the requested setting."
                if feedback { UISelectionFeedbackGenerator().selectionChanged() }
            } else {
                message = "The light replied with different settings. Check the live readings."
            }
        } catch is CancellationError {
        } catch {
            state = nil
            ambient = false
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
                ambient = false
                await send([.power(false)], feedback: false)
            } else if ambient, state?.isOn == true {
                let palette = [
                    RGB(r: 47, g: 194, b: 255), RGB(r: 109, g: 89, b: 255),
                    RGB(r: 224, g: 88, b: 202), RGB(r: 33, g: 229, b: 197)
                ]
                await send([.color(palette[effectStep])], feedback: false)
                effectStep = (effectStep + 1) % palette.count
            } else if elapsed >= 6 {
                await refresh()
                elapsed = 0
            }
        }
    }

    func pause() {
        timer = nil
        ambient = false
    }

    func toggleAmbient() {
        ambient.toggle()
        UISelectionFeedbackGenerator().selectionChanged()
    }

    func setTimer(minutes: Int) {
        timer = Date.now.addingTimeInterval(Double(minutes) * 60)
    }

    func cancelTimer() { timer = nil }

    func addFavorite(name: String, color: RGB, brightness: Int) {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        favorites.append(Favorite(id: UUID(), name: title, color: color, brightness: brightness))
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

    private func remember(_ device: LANDevice) {
        devices.removeAll { $0.id == device.id || $0.ip == device.ip }
        devices.append(device)
        selected = device
        defaults.set(try? JSONEncoder().encode(devices), forKey: deviceKey)
        defaults.set(device.id, forKey: selectionKey)
    }

    private func persistFavorites() {
        defaults.set(try? JSONEncoder().encode(favorites), forKey: favoriteKey)
    }

    private func matches(_ state: LightStatus, commands: [LANCommand]) -> Bool {
        commands.allSatisfy { command in
            switch command {
            case .power(let on): return state.isOn == on
            case .brightness(let value): return state.brightness == value
            case .color(let rgb): return state.color == rgb && (state.colorTemInKelvin ?? 0) == 0
            case .scan, .status: return true
            }
        }
    }
}
