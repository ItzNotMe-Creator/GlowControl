import SwiftUI
import Network
import UIKit

private final class LocalSender {
    private var connection: NWConnection?
    private var token = UUID()
    func send(to ip: String, command: String, data: [String: Any], completion: @escaping (String) -> Void) {
        connection?.cancel()
        let current = UUID()
        token = current
        guard let address = IPv4Address(ip), let payload = try? JSONSerialization.data(withJSONObject: ["msg": ["cmd": command, "data": data]]) else {
            completion("Invalid device address or command."); return
        }
        let parameters = NWParameters.udp
        parameters.requiredInterfaceType = .wifi
        let c = NWConnection(host: .ipv4(address), port: 4003, using: parameters)
        connection = c
        func finish(_ message: String) {
            guard self.token == current else { return }
            self.token = UUID()
            c.stateUpdateHandler = nil
            c.cancel()
            self.connection = nil
            completion(message)
        }
        c.stateUpdateHandler = { state in
            switch state {
            case .ready:
                c.send(content: payload, completion: .contentProcessed { error in
                    finish(error.map { $0.localizedDescription } ?? "Sent via Wi-Fi. Check the physical lights; UDP does not confirm execution.")
                })
            case .failed(let error): finish(error.localizedDescription)
            default: break
            }
        }
        c.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { finish("Connection timed out. Check Wi-Fi and Local Network permission.") }
    }
}

struct LocalControlView: View {
    @State private var address = ""
    @State private var connectedAddress: String?
    @State private var authorized = false
    @State private var brightness = 75.0
    @State private var color = Color(red: 1, green: 0.7, blue: 0.35)
    @State private var status = "Ask the device owner to enable LAN Control and provide the H7025 local address."
    @State private var sending = false
    @State private var sender = LocalSender()
    private let accent = Color.cyan
    private var validAddress: Bool {
        let parts = address.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        let n = parts.compactMap { UInt8($0) }
        guard n.count == 4, n[3] != 0, n[3] != 255 else { return false }
        return n[0] == 10 || (n[0] == 172 && (16...31).contains(n[1])) || (n[0] == 192 && n[1] == 168)
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("LOCAL WI-FI").font(.caption.bold()).tracking(3).foregroundStyle(accent)
                    Text("Outdoor lights").font(.largeTitle.bold())
                    Text("Govee H7025 · Direct control").foregroundStyle(.secondary)
                    VStack(spacing: 12) {
                        Image(systemName: "lightbulb.led.fill").font(.system(size: 60)).foregroundStyle(color).shadow(color: color.opacity(0.65), radius: 25)
                        Text(connectedAddress == nil ? "Set up local access" : "Local address configured").font(.headline)
                        Text("Color preview · not live device state").font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity).padding(26).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 24))
                    if connectedAddress == nil {
                        VStack(alignment: .leading, spacing: 14) {
                            Text("Owner-approved setup").font(.headline)
                            Text("Enable LAN Control in the owner's Govee Home device settings. Enter the local IP supplied by the owner.")
                                .font(.subheadline).foregroundStyle(.secondary)
                            TextField("Device IPv4 address", text: $address).keyboardType(.numbersAndPunctuation).autocorrectionDisabled().textInputAutocapitalization(.never).textFieldStyle(.roundedBorder)
                            Toggle("Owner approved LAN control for this device", isOn: $authorized)
                            Button("Configure local connection") {
                                connectedAddress = address
                                status = "Address configured. Use the controls to test the physical device."
                            }.buttonStyle(.borderedProminent).disabled(!authorized || !validAddress)
                        }.padding(17).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 20))
                    } else {
                        HStack {
                            Button { send("turn", ["value": 1]) } label: { Label("On", systemImage: "power").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent)
                            Button { send("turn", ["value": 0]) } label: { Text("Off").frame(maxWidth: .infinity) }.buttonStyle(.bordered)
                        }.disabled(sending)
                        VStack(alignment: .leading, spacing: 14) {
                            HStack { Label("Brightness", systemImage: "sun.max.fill"); Spacer(); Text("\(Int(brightness))%") }
                            Slider(value: $brightness, in: 1...100, step: 1)
                            Button("Apply brightness") { send("brightness", ["value": Int(brightness)]) }.buttonStyle(.borderedProminent)
                        }.padding(17).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 20)).disabled(sending)
                        VStack(alignment: .leading, spacing: 14) {
                            ColorPicker("Light color", selection: $color, supportsOpacity: false)
                            HStack {
                                ForEach([Color.red, .orange, .green, .cyan, .purple, .white].indices, id: \.self) { i in
                                    let colors: [Color] = [.red, .orange, .green, .cyan, .purple, .white]
                                    Button { color = colors[i] } label: { Circle().fill(colors[i]).frame(width: 30, height: 30) }.buttonStyle(.plain)
                                }
                            }
                            Button("Apply color") {
                                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                                if UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a) {
                                    send("colorwc", ["color": ["r": Int(r * 255), "g": Int(g * 255), "b": Int(b * 255)], "colorTemInKelvin": 0])
                                }
                            }.buttonStyle(.borderedProminent)
                        }.padding(17).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 20)).disabled(sending)
                        Button("Disconnect", role: .destructive) {
                            connectedAddress = nil; authorized = false; address = ""; status = "Disconnected."
                        }.disabled(sending)
                    }
                    HStack(alignment: .top) { if sending { ProgressView() }; Text(status).font(.footnote).foregroundStyle(.secondary) }
                }.padding(20)
            }.background(Color(red: 0.04, green: 0.07, blue: 0.12).ignoresSafeArea()).toolbar(.hidden, for: .navigationBar)
        }.tint(accent)
    }
    private func send(_ command: String, _ data: [String: Any]) {
        guard authorized, let ip = connectedAddress, !sending else { return }
        sending = true
        status = "Sending locally…"
        sender.send(to: ip, command: command, data: data) { result in
            status = result
            sending = false
        }
    }
}
