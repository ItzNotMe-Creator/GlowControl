import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct GoveeDevice: Identifiable, Decodable {
    struct Capability: Decodable { let type: String; let instance: String }
    let sku: String
    let device: String
    let deviceName: String?
    let capabilities: [Capability]
    var id: String { device }
    var name: String { deviceName ?? "Outdoor string lights" }
    func supports(_ instance: String) -> Bool { capabilities.contains { $0.instance == instance } }
}
struct GoveeError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
struct GoveeAPI {
    let key: String
    private let base = "https://openapi.api.govee.com/router/api/v1/"
    private func request(_ path: String, payload: [String: Any]? = nil) async throws -> [String: Any] {
        var req = URLRequest(url: URL(string: base + path)!)
        req.timeoutInterval = 15
        req.setValue(key, forHTTPHeaderField: "Govee-API-Key")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let payload {
            req.httpMethod = "POST"
            req.httpBody = try JSONSerialization.data(withJSONObject: ["requestId": UUID().uuidString, "payload": payload])
        }
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw GoveeError(message: "No HTTP response.") }
        guard (200...299).contains(http.statusCode) else { throw GoveeError(message: "Govee HTTP error \(http.statusCode). Check your key or try again later.") }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any], let code = json["code"] as? Int, code == 200 else { throw GoveeError(message: "Govee rejected the request.") }
        return json
    }
    func devices() async throws -> [GoveeDevice] {
        let json = try await request("user/devices")
        guard let data = json["data"] else { throw GoveeError(message: "Missing device list.") }
        return try JSONDecoder().decode([GoveeDevice].self, from: JSONSerialization.data(withJSONObject: data)).filter { $0.sku == "H7025" }
    }
    func state(_ d: GoveeDevice) async throws -> [String: Int] {
        let json = try await request("device/state", payload: ["sku":d.sku,"device":d.device])
        guard let p = json["payload"] as? [String: Any], let caps = p["capabilities"] as? [[String: Any]] else { throw GoveeError(message: "No device status returned.") }
        var values: [String:Int] = [:]
        for c in caps {
            if let i = c["instance"] as? String, let s = c["state"] as? [String:Any], let v = s["value"] as? Int { values[i] = v }
        }
        return values
    }
    func control(_ d: GoveeDevice, instance: String, value: Int) async throws {
        guard d.sku == "H7025", let capability = d.capabilities.first(where: { $0.instance == instance }) else { throw GoveeError(message: "This light does not advertise that control.") }
        _ = try await request("device/control", payload: ["sku":d.sku,"device":d.device,"capability":["type":capability.type,"instance":instance,"value":value]])
    }
}
