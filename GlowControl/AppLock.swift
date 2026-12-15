import Foundation
import LocalAuthentication
import Security
import UIKit

/// Locks Glow Control behind a 4-digit passcode, with Face ID to unlock automatically.
/// The passcode lives in the iPhone's Keychain; it is never in the app's code or sent anywhere.
@MainActor
final class AppLock: ObservableObject {
    enum Stage: Equatable {
        case unlocked
        case locked
        case creating
    }

    @Published private(set) var stage: Stage
    @Published private(set) var enabled: Bool
    @Published var biometricsEnabled: Bool {
        didSet { defaults.set(biometricsEnabled, forKey: biometricsKey) }
    }
    @Published private(set) var failedAttempts = 0
    @Published private(set) var lockedUntil: Date?
    @Published private(set) var authenticating = false

    private let defaults = UserDefaults.standard
    private let enabledKey = "glow.lock.enabled"
    private let biometricsKey = "glow.lock.biometrics"
    private let installedKey = "glow.lock.installed"
    private var triedBiometricsThisLock = false

    init() {
        // Keychain items survive deleting the app, but UserDefaults do not. Clearing a leftover
        // passcode on a fresh install means deleting and reinstalling the app resets a forgotten code.
        // Siri can start the app before the iPhone is unlocked, when saved settings are unreadable; skip it then.
        if UIApplication.shared.isProtectedDataAvailable, !defaults.bool(forKey: installedKey) {
            PasscodeStore.delete()
            defaults.set(true, forKey: installedKey)
        }
        let enabled = defaults.object(forKey: enabledKey) as? Bool ?? true
        self.enabled = enabled
        biometricsEnabled = defaults.object(forKey: biometricsKey) as? Bool ?? true
        if !enabled {
            stage = .unlocked
        } else {
            stage = PasscodeStore.lookup() == .missing ? .creating : .locked
        }
    }

    // MARK: Biometrics

    /// "Face ID", "Touch ID" or "Optic ID", or nil when the iPhone has none set up.
    var biometryName: String? {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { return nil }
        switch context.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        default: return nil
        }
    }

    var biometrySymbol: String {
        switch LAContext().biometryType {
        case .touchID: "touchid"
        case .opticID: "opticid"
        default: "faceid"
        }
    }

    /// Opens Face ID once each time the app locks, so opening the app unlocks it straight away.
    func autoUnlock() async {
        guard stage == .locked, biometricsEnabled, !triedBiometricsThisLock else { return }
        triedBiometricsThisLock = true
        await unlockWithBiometrics()
    }

    func unlockWithBiometrics() async {
        guard stage == .locked, !authenticating, biometryName != nil else { return }
        let context = LAContext()
        context.localizedFallbackTitle = "Enter passcode"
        authenticating = true
        defer { authenticating = false }
        do {
            if try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: "Unlock Glow Control") {
                unlock()
            }
        } catch {
            // Cancelled or not recognised: the keypad stays available.
        }
    }

    /// Asks for Face ID once, so iOS shows its permission prompt while the user is setting things up.
    func enableBiometrics() async -> Bool {
        let context = LAContext()
        guard biometryName != nil else { return false }
        do {
            let ok = try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: "Use Face ID to unlock Glow Control")
            biometricsEnabled = ok
            return ok
        } catch {
            biometricsEnabled = false
            return false
        }
    }

    // MARK: Passcode

    var waitSeconds: Int {
        guard let lockedUntil else { return 0 }
        return max(0, Int(lockedUntil.timeIntervalSinceNow.rounded(.up)))
    }

    /// Returns true when the code matches. Five wrong codes in a row pause the keypad for 30 seconds.
    func tryUnlock(with code: String) -> Bool {
        guard waitSeconds == 0 else { return false }
        if verify(code) {
            unlock()
            return true
        }
        failedAttempts += 1
        UINotificationFeedbackGenerator().notificationOccurred(.error)
        if failedAttempts % 5 == 0 {
            lockedUntil = Date.now.addingTimeInterval(30)
        }
        return false
    }

    func verify(_ code: String) -> Bool {
        PasscodeStore.lookup() == .found(code)
    }

    func setPasscode(_ code: String) {
        PasscodeStore.save(code)
        enabled = true
        defaults.set(true, forKey: enabledKey)
        if stage == .creating { unlock() }
    }

    func turnOff() {
        PasscodeStore.delete()
        enabled = false
        defaults.set(false, forKey: enabledKey)
        stage = .unlocked
    }

    /// Starts the create-passcode screen (from the Me tab when the lock is off).
    func turnOn() {
        stage = .creating
    }

    func cancelCreating() {
        // Only possible when the lock was switched off before; a first launch must finish setup.
        guard stage == .creating, !enabled else { return }
        stage = .unlocked
    }

    func lock() {
        guard enabled, PasscodeStore.lookup() != .missing else { return }
        stage = .locked
        triedBiometricsThisLock = false
    }

    private func unlock() {
        failedAttempts = 0
        lockedUntil = nil
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        stage = .unlocked
    }
}

/// Keeps the passcode in the Keychain, readable only on this iPhone while it is unlocked.
enum PasscodeStore {
    private static let service = "com.glowcontrol.applock"
    private static let account = "passcode"

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    enum Lookup: Equatable {
        case found(String)
        /// No passcode was ever saved.
        case missing
        /// There may be one, but it can't be read now, for example while the iPhone is locked.
        case unavailable
    }

    static func lookup() -> Lookup {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return .missing }
        guard status == errSecSuccess, let data = result as? Data,
              let code = String(data: data, encoding: .utf8) else { return .unavailable }
        return .found(code)
    }

    static func save(_ code: String) {
        delete()
        var item = query
        item[kSecValueData as String] = Data(code.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }

    static func delete() {
        SecItemDelete(query as CFDictionary)
    }
}
