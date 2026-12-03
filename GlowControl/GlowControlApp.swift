import SwiftUI
import UIKit

@main struct GlowControlApp: App {
    var body: some Scene { WindowGroup { LocalControlView().preferredColorScheme(.dark) } }
}
@MainActor final class Controller: ObservableObject {
    @Published var devices: [GoveeDevice] = []
    @Published var selected: GoveeDevice?
    @Published var busy = false
    @Published var message = "Connect an authorized Govee account to begin."
    @Published var power: Bool? = nil
    @Published var brightness = 50.0
    @Published var color = Color(red: 1, green: 0.72, blue: 0.38)
    private var api: GoveeAPI?
    func connect(_ key: String) async {
        guard !busy else { return }; busy = true; defer { busy = false }
        devices = []; selected = nil; api = nil; power = nil
        let client = GoveeAPI(key: key.trimmingCharacters(in: .whitespacesAndNewlines))
        do {
            devices = try await client.devices(); api = client
            message = devices.isEmpty ? "No H7025 available to this API key." : "Choose your outdoor lights."
        } catch { message = error.localizedDescription }
    }
    func select(_ device: GoveeDevice) async {
        guard !busy else { return }; selected = device; power = nil; brightness = 50; await refresh()
    }
    func refresh() async {
        guard let api, let selected, !busy else { return }; busy = true; defer { busy = false }
        do {
            let state = try await api.state(selected)
            if let v = state["powerSwitch"] { power = v != 0 } else { power = nil }
            if let b = state["brightness"] { brightness = Double(max(1,min(100,b))) }
            if let rgb = state["colorRgb"] { color = Color(red: Double((rgb >> 16) & 255)/255, green: Double((rgb >> 8) & 255)/255, blue: Double(rgb & 255)/255) }
            message = "Status received from Govee."
        } catch { message = error.localizedDescription }
    }
    func send(_ instance: String, _ value: Int) async {
        guard let api, let selected, !busy else { return }; busy = true; defer { busy = false }
        do {
            try await api.control(selected, instance: instance, value: value)
            if instance == "powerSwitch" { power = value != 0 }
            if instance == "brightness" { brightness = Double(value) }
            message = "Command accepted by Govee. Refresh to verify device state."
        } catch { message = error.localizedDescription }
    }
    func applyColor(_ c: Color) async {
        color = c
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard UIColor(c).getRed(&r, green: &g, blue: &b, alpha: &a) else { message = "Color could not be converted."; return }
        let rgb = (Int(r * 255) << 16) | (Int(g * 255) << 8) | Int(b * 255)
        await send("colorRgb", rgb)
    }
    func disconnect() { guard !busy else { return }; api = nil; selected = nil; devices = []; power = nil; message = "Disconnected. API key cleared from memory." }
}
struct ContentView: View {
    @StateObject private var model = Controller()
    @State private var key = ""
    private let accent = Color(red: 0.32, green: 0.76, blue: 1)
    private let presets: [(String, Color, String)] = [("Candlelight",Color(red:1,green:0.66,blue:0.27),"flame.fill"),("Ocean",.cyan,"water.waves"),("Lavender",.purple,"moon.stars.fill"),("Holiday red",.red,"gift.fill"),("Evergreen",.green,"tree.fill"),("Ice",.white,"snowflake")]
    var body: some View {
        TabView {
            NavigationStack {
                ScrollView { VStack(alignment: .leading, spacing: 18) {
                    HStack { VStack(alignment: .leading, spacing: 5) { Text("MY HOME").font(.caption.weight(.semibold)).tracking(3).foregroundStyle(accent); Text("Outdoor lights").font(.largeTitle.bold()); Text("Govee H7025 · Wi-Fi cloud control").font(.subheadline).foregroundStyle(.secondary) }; Spacer() }
                    hero
                    if let d = model.selected {
                        HStack { Text(d.name).font(.headline); Spacer(); Button { Task { await model.refresh() } } label: { Image(systemName: "arrow.clockwise") }.disabled(model.busy) }
                        if d.supports("powerSwitch") { HStack { Button { Task { await model.send("powerSwitch",1) } } label: { Label("On",systemImage:"power") }.buttonStyle(.borderedProminent); Button { Task { await model.send("powerSwitch",0) } } label: { Text("Off") }.buttonStyle(.bordered) }.disabled(model.busy) }
                        if d.supports("brightness") { panel { HStack { Label("Brightness", systemImage:"sun.max.fill"); Spacer(); Text("\(Int(model.brightness))%").monospacedDigit() }; Slider(value:$model.brightness,in:1...100,step:1); Button("Apply brightness") { Task { await model.send("brightness",Int(model.brightness)) } }.buttonStyle(.borderedProminent).disabled(model.busy) } }
                        if d.supports("colorRgb") { panel { ColorPicker("Custom color", selection:$model.color,supportsOpacity:false); Button("Apply color") { Task { await model.applyColor(model.color) } }.buttonStyle(.borderedProminent).disabled(model.busy) } }
                    } else { panel { Text("Connect your lights").font(.headline); SecureField("Authorized Govee API key",text:$key).textContentType(.password).textInputAutocapitalization(.never).autocorrectionDisabled().padding(12).background(.black.opacity(0.25),in:RoundedRectangle(cornerRadius:12)); Button { let entered = key; key = ""; Task { await model.connect(entered) } } label: { Label("Find my H7025",systemImage:"wifi").frame(maxWidth:.infinity) }.buttonStyle(.borderedProminent).disabled(key.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || model.busy); ForEach(model.devices) { d in Button { Task { await model.select(d) } } label: { HStack { Image(systemName:"lightbulb.led.fill"); Text(d.name); Spacer(); Image(systemName:"chevron.right") } }.disabled(model.busy) } } }
                    status
                }.padding(20) }.background(background).navigationBarHidden(true)
            }.tabItem { Label("Device",systemImage:"lightbulb.led") }
            NavigationStack { ScrollView { VStack(alignment:.leading,spacing:18) { Text("Color moods").font(.largeTitle.bold()); Text("Static color presets for the whole string.").foregroundStyle(.secondary); LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:12) { ForEach(presets.indices,id:\.self) { i in let p = presets[i]; Button { Task { await model.applyColor(p.1) } } label: { VStack(alignment:.leading,spacing:24) { Image(systemName:p.2).font(.title2); Text(p.0).font(.headline) }.frame(maxWidth:.infinity,alignment:.leading).padding(18).background(p.1.opacity(0.20),in:RoundedRectangle(cornerRadius:20)).overlay(RoundedRectangle(cornerRadius:20).strokeBorder(p.1.opacity(0.4))) }.buttonStyle(.plain).disabled(model.busy || model.selected?.supports("colorRgb") != true) } }; status }.padding(20) }.background(background).navigationBarHidden(true) }.tabItem { Label("Moods",systemImage:"paintpalette") }
            NavigationStack { Form { Section("Connection") { Text(model.selected?.name ?? "No light selected"); Text("Official Govee cloud API · H7025 only"); Button("Disconnect",role:.destructive) { model.disconnect(); key = "" }.disabled(model.busy) }; Section("Privacy") { Text("Your API key is kept in app memory only. Re-enter it after restarting. Use a key that the account owner has authorized for this use.") }; Section("About") { Text("Glow Control 1.0 · Independent controller, not an official Govee app.") } }.navigationTitle("Settings") }.tabItem { Label("Settings",systemImage:"gearshape") }
        }.tint(accent)
    }
    var background: some View { LinearGradient(colors:[Color(red:0.035,green:0.065,blue:0.12),Color(red:0.06,green:0.10,blue:0.16)],startPoint:.topLeading,endPoint:.bottomTrailing).ignoresSafeArea() }
    var hero: some View { VStack(alignment:.leading,spacing:18) { HStack { Label(model.power.map { $0 ? "ON" : "OFF" } ?? "UNKNOWN",systemImage:"circle.fill").font(.caption.bold()).foregroundStyle(model.power == true ? Color.green : Color.secondary); Spacer(); Text("H7025").font(.caption.monospaced()).foregroundStyle(.secondary) }; Canvas { ctx,size in var wire=Path(); wire.move(to:CGPoint(x:0,y:18)); wire.addQuadCurve(to:CGPoint(x:size.width,y:18),control:CGPoint(x:size.width/2,y:100)); ctx.stroke(wire,with:.color(.gray),lineWidth:1.5); for i in 0..<8 { let t=CGFloat(i+1)/9; let x=size.width*t; let y=18+164*t*(1-t); let rect=CGRect(x:x-7,y:y+4,width:14,height:24); if model.power == true { ctx.fill(Path(ellipseIn:rect.insetBy(dx:-10,dy:-10)),with:.color(model.color.opacity(0.16))) }; ctx.fill(Path(roundedRect:CGRect(x:x-4,y:y,width:8,height:8),cornerRadius:2),with:.color(.gray)); ctx.fill(Path(ellipseIn:rect),with:.color(model.power == true ? model.color : .gray.opacity(0.5))) } }.frame(height:126); Text("Light preview").font(.caption).foregroundStyle(.secondary) }.padding(20).background(.white.opacity(0.06),in:RoundedRectangle(cornerRadius:26)).overlay(RoundedRectangle(cornerRadius:26).strokeBorder(.white.opacity(0.1))) }
    var status: some View { HStack(alignment:.top,spacing:10) { if model.busy { ProgressView() } else { Image(systemName:"info.circle").foregroundStyle(accent) }; Text(model.message).font(.footnote).foregroundStyle(.secondary); Spacer(minLength:0) }.padding(12) }
    func panel<V:View>(@ViewBuilder _ content: () -> V) -> some View { VStack(alignment:.leading,spacing:14,content:content).padding(17).frame(maxWidth:.infinity,alignment:.leading).background(.white.opacity(0.06),in:RoundedRectangle(cornerRadius:20)) }
}
