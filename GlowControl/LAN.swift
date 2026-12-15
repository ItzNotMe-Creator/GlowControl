import Darwin
import Foundation

struct RGB: Codable, Hashable {
    let r: UInt8
    let g: UInt8
    let b: UInt8
}

struct LightStatus: Codable, Equatable {
    let onOff: Int
    let brightness: Int
    let color: RGB
    let colorTemInKelvin: Int?

    var isOn: Bool { onOff == 1 }
    /// True when the light runs a white color temperature instead of RGB.
    var isWhite: Bool { (colorTemInKelvin ?? 0) > 0 }

    /// Whether the light reports everything the commands asked for.
    func matches(_ commands: [LANCommand]) -> Bool {
        commands.allSatisfy { command in
            switch command {
            case .power(let on): return isOn == on
            case .brightness(let value): return brightness == value
            case .color(let rgb): return color == rgb && !isWhite
            case .white(let kelvin): return colorTemInKelvin == LANCommand.clampKelvin(kelvin)
            case .scan, .status: return true
            }
        }
    }
}

struct LANDevice: Codable, Identifiable {
    let ip: String
    let device: String?
    var id: String { device ?? ip }
}

enum LANCommand {
    case scan, status, power(Bool), brightness(Int), color(RGB), white(Int)

    func encode() throws -> Data {
        let name: String
        let fields: [String: Any]
        switch self {
        case .scan:
            name = "scan"
            fields = ["account_topic": "reserve"]
        case .status:
            name = "devStatus"
            fields = [:]
        case .power(let on):
            name = "turn"
            fields = ["value": on ? 1 : 0]
        case .brightness(let value):
            name = "brightness"
            fields = ["value": min(100, max(1, value))]
        case .color(let rgb):
            name = "colorwc"
            fields = ["color": ["r": rgb.r, "g": rgb.g, "b": rgb.b], "colorTemInKelvin": 0]
        case .white(let kelvin):
            // A non-zero colorTemInKelvin switches the H7025 to white; verified at 2700 K and 6500 K.
            name = "colorwc"
            fields = ["color": ["r": 0, "g": 0, "b": 0], "colorTemInKelvin": LANCommand.clampKelvin(kelvin)]
        }
        return try JSONSerialization.data(withJSONObject: ["msg": ["cmd": name, "data": fields]])
    }

    static let kelvinRange = 2200...6500

    static func clampKelvin(_ kelvin: Int) -> Int {
        min(kelvinRange.upperBound, max(kelvinRange.lowerBound, kelvin))
    }
}

enum LANError: LocalizedError {
    case invalidAddress, wifiUnavailable, timeout, localNetworkDenied, socket(String, Int32)

    var errorDescription: String? {
        switch self {
        case .invalidAddress:
            return "Enter the light’s private IPv4 address."
        case .wifiUnavailable:
            return "Connect your iPhone to the same Wi-Fi network as the light."
        case .timeout:
            return "No status reply on UDP 4002. Check LAN Control, the device IP, Local Network permission, and Wi-Fi client isolation."
        case .localNetworkDenied:
            return "iOS is blocking local network access. Tap Allow when asked, or turn on Glow Control under Settings → Privacy & Security → Local Network. Also check that Wi-Fi is on."
        case .socket(let operation, let code):
            return "\(operation): \(String(cString: strerror(code))) (\(code)). Check Wi-Fi and the app’s Local Network permission."
        }
    }
}

enum LAN {
    private struct Reply<Payload: Decodable>: Decodable {
        struct Message: Decodable {
            let cmd: String
            let data: Payload
        }
        let msg: Message
    }

    private struct Scan: Decodable {
        let ip: String
        let device: String
        let sku: String
    }

    static func isPrivateAddress(_ ip: String) -> Bool {
        var address = in_addr()
        guard inet_pton(AF_INET, ip, &address) == 1 else { return false }
        let host = UInt32(bigEndian: address.s_addr)
        return host >> 24 == 10 || host >> 20 == 0xAC1 || host >> 16 == 0xC0A8
    }

    /// Only one socket can listen on UDP 4002, so the app and Siri take turns.
    private actor Turn {
        private var taken = false
        private var waiting: [CheckedContinuation<Void, Never>] = []

        func take() async {
            guard taken else {
                taken = true
                return
            }
            await withCheckedContinuation { waiting.append($0) }
        }

        func give() {
            if waiting.isEmpty { taken = false } else { waiting.removeFirst().resume() }
        }
    }

    private static let turn = Turn()

    private static func takingTurns<T>(_ work: () async throws -> T) async throws -> T {
        await turn.take()
        do {
            let result = try await work()
            await turn.give()
            return result
        } catch {
            await turn.give()
            throw error
        }
    }

    static func discover() async throws -> [LANDevice] {
        try await takingTurns { try await scan() }
    }

    private static func scan() async throws -> [LANDevice] {
        let socket = try Socket()
        try socket.joinDiscoveryGroup()
        var devices: [String: LANDevice] = [:]
        let clock = ContinuousClock()
        for _ in 0..<2 {
            try socket.send(.scan, ip: "239.255.255.250", port: 4001)
            let deadline = clock.now + .milliseconds(850)
            while clock.now < deadline {
                try Task.checkCancellation()
                if let packet = try socket.receive() {
                    guard let reply = try? JSONDecoder().decode(Reply<Scan>.self, from: packet.data),
                          reply.msg.cmd == "scan", reply.msg.data.sku == "H7025",
                          reply.msg.data.ip == packet.ip, isPrivateAddress(packet.ip),
                          !reply.msg.data.device.isEmpty else { continue }
                    let device = LANDevice(ip: packet.ip, device: reply.msg.data.device)
                    devices[device.id] = device
                } else {
                    try await Task.sleep(for: .milliseconds(50))
                }
            }
        }
        return devices.values.sorted { $0.ip < $1.ip }
    }

    static func exchange(ip: String, commands: [LANCommand] = []) async throws -> LightStatus {
        guard isPrivateAddress(ip) else { throw LANError.invalidAddress }
        return try await takingTurns { try await converse(ip: ip, commands: commands) }
    }

    private static func converse(ip: String, commands: [LANCommand]) async throws -> LightStatus {
        try Task.checkCancellation()
        let socket = try Socket()
        if !commands.isEmpty {
            // Require a fresh reply from the selected address before sending writes.
            _ = try await readStatus(socket, ip: ip)
        }
        for command in commands {
            try Task.checkCancellation()
            try socket.send(command, ip: ip, port: 4003)
            try await Task.sleep(for: .milliseconds(180))
        }
        return try await readStatus(socket, ip: ip)
    }

    private static func readStatus(_ socket: Socket, ip: String) async throws -> LightStatus {
        let clock = ContinuousClock()
        for _ in 0..<2 {
            try Task.checkCancellation()
            for _ in 0..<32 {
                guard try socket.receive() != nil else { break }
            }
            try socket.send(.status, ip: ip, port: 4003)
            let deadline = clock.now + .milliseconds(1000)
            while clock.now < deadline {
                try Task.checkCancellation()
                if let packet = try socket.receive() {
                    guard packet.ip == ip,
                          let reply = try? JSONDecoder().decode(Reply<LightStatus>.self, from: packet.data),
                          reply.msg.cmd == "devStatus", (0...1).contains(reply.msg.data.onOff),
                          (0...100).contains(reply.msg.data.brightness) else { continue }
                    return reply.msg.data
                }
                try await Task.sleep(for: .milliseconds(50))
            }
        }
        throw LANError.timeout
    }

    /// Fire-and-forget writes for live control (the magic wand). It never binds UDP 4002, so it
    /// can run next to status reads. The H7025 kept up with 24 color writes at 80 ms intervals.
    final class Sender {
        private let socket: Socket
        let ip: String

        init(ip: String) throws {
            guard LAN.isPrivateAddress(ip) else { throw LANError.invalidAddress }
            socket = try Socket(bindStatusPort: false)
            self.ip = ip
        }

        func send(_ command: LANCommand) throws {
            try socket.send(command, ip: ip, port: 4003)
        }
    }

    fileprivate final class Socket {
        let fd: Int32
        let interface: UInt32

        init(bindStatusPort: Bool = true) throws {
            // en0 is the infrastructure Wi-Fi interface on iPhone.
            interface = if_nametoindex("en0")
            guard interface != 0 else { throw LANError.wifiUnavailable }
            let fd = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
            guard fd >= 0 else { throw LANError.socket("Open UDP socket", errno) }
            do {
                var index = interface
                guard setsockopt(fd, IPPROTO_IP, IP_BOUND_IF, &index, socklen_t(MemoryLayout.size(ofValue: index))) == 0 else {
                    throw LANError.socket("Select Wi-Fi interface", errno)
                }
                guard fcntl(fd, F_SETFL, O_NONBLOCK) >= 0 else {
                    throw LANError.socket("Configure UDP socket", errno)
                }
                if bindStatusPort {
                var address = Self.endpoint(ip: "0.0.0.0", port: 4002)
                let result = withUnsafePointer(to: &address) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
                guard result == 0 else { throw LANError.socket("Listen on UDP 4002", errno) }
                }
            } catch {
                Darwin.close(fd)
                throw error
            }
            self.fd = fd
        }

        deinit { Darwin.close(fd) }

        func joinDiscoveryGroup() throws {
            var addresses: UnsafeMutablePointer<ifaddrs>?
            guard getifaddrs(&addresses) == 0, let addresses else { throw LANError.wifiUnavailable }
            defer { freeifaddrs(addresses) }
            let wifi = sequence(first: addresses, next: { $0.pointee.ifa_next }).first {
                String(cString: $0.pointee.ifa_name) == "en0" && $0.pointee.ifa_addr?.pointee.sa_family == sa_family_t(AF_INET)
            }
            guard let address = wifi?.pointee.ifa_addr else { throw LANError.wifiUnavailable }
            var local = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            guard setsockopt(fd, IPPROTO_IP, IP_MULTICAST_IF, &local, socklen_t(MemoryLayout.size(ofValue: local))) == 0 else {
                throw LANError.socket("Select multicast interface", errno)
            }
            var membership = ip_mreq()
            membership.imr_interface = local
            inet_pton(AF_INET, "239.255.255.250", &membership.imr_multiaddr)
            guard setsockopt(fd, IPPROTO_IP, IP_ADD_MEMBERSHIP, &membership, socklen_t(MemoryLayout.size(ofValue: membership))) == 0 else {
                throw LANError.socket("Join discovery multicast", errno)
            }
        }

        func send(_ command: LANCommand, ip: String, port: UInt16) throws {
            let data = try command.encode()
            var address = Self.endpoint(ip: ip, port: port)
            let result = withUnsafePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { target in
                    data.withUnsafeBytes {
                        Darwin.sendto(fd, $0.baseAddress, $0.count, 0, target, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
            guard result == data.count else {
                let code = errno
                // iOS reports a missing Local Network permission as an unreachable host.
                if code == EHOSTUNREACH || code == ENETUNREACH || code == EPERM || code == EACCES {
                    throw LANError.localNetworkDenied
                }
                throw LANError.socket("Send UDP to \(ip):\(port)", code)
            }
        }

        func receive() throws -> (data: Data, ip: String)? {
            var sender = sockaddr_in()
            var size = socklen_t(MemoryLayout<sockaddr_in>.size)
            var buffer = [UInt8](repeating: 0, count: 4096)
            let capacity = buffer.count
            let count = withUnsafeMutablePointer(to: &sender) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.recvfrom(fd, &buffer, capacity, 0, $0, &size)
                }
            }
            if count < 0 {
                let code = errno
                if code == EAGAIN || code == EWOULDBLOCK || code == EINTR { return nil }
                throw LANError.socket("Receive UDP", code)
            }
            guard count > 0 else { return nil }
            var address = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &sender.sin_addr, &address, socklen_t(INET_ADDRSTRLEN)) != nil else { return nil }
            return (Data(buffer.prefix(count)), String(cString: address))
        }

        private static func endpoint(ip: String, port: UInt16) -> sockaddr_in {
            var address = sockaddr_in()
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = port.bigEndian
            inet_pton(AF_INET, ip, &address.sin_addr)
            return address
        }
    }
}
