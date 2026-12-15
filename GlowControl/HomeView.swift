import SwiftUI

struct HomeView: View {
    @StateObject private var model = ControlModel()
    @StateObject private var claps = ClapController()
    @EnvironmentObject private var lock: AppLock
    @Environment(\.scenePhase) private var phase
    @State private var showAdd = false
    @State private var path: [String] = []

    var body: some View {
        TabView {
            NavigationStack(path: $path) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        header
                        Text("My devices")
                            .font(.headline)
                            .foregroundStyle(Theme.secondaryText)
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
                            if model.selected != nil { deviceTile }
                            addTile
                        }
                        if model.selected != nil, model.state != nil {
                            quickScenes
                        }
                        if model.selected != nil {
                            NavigationLink(value: "claps") { ClapCard(claps: claps) }
                                .buttonStyle(.plain)
                        }
                        if model.selected == nil {
                            Text("Tap Add device to connect your H7025 over Wi-Fi. No Govee account needed.")
                                .font(.footnote)
                                .foregroundStyle(Theme.secondaryText)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 24)
                }
                .background(LiveBackground(tint: model.liveColor))
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: String.self) { page in
                    if page == "claps" {
                        ClapView(model: model, claps: claps)
                    } else {
                        DeviceView(model: model, claps: claps)
                    }
                }
            }
            .tabItem { Label("Home", systemImage: "house.fill") }

            NavigationStack {
                SettingsView(model: model)
            }
            .tabItem { Label("Me", systemImage: "person.crop.circle.fill") }
        }
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
        .task(id: phase) {
            if phase == .active { await model.run() }
            if phase == .background { model.pause() }
        }
        .onAppear {
            GlowShortcuts.updateAppShortcutParameters()
            claps.onGroup = { [weak model] count in
                Task { await model?.clapped(count) }
            }
        }
        .onChange(of: phase == .active && lock.stage == .unlocked, initial: true) { _, ready in
            claps.appReady = ready
        }
        .onReceive(NotificationCenter.default.publisher(for: .siriWillControlLights)) { _ in
            model.stopScene()
        }
        .onReceive(NotificationCenter.default.publisher(for: .siriDidControlLights)) { note in
            if let status = note.object as? LightStatus { model.adopt(status) }
        }
        .sheet(isPresented: $showAdd) {
            AddDeviceView(model: model) { path = ["device"] }
        }
        .onChange(of: model.selected?.id) { _, id in
            if id == nil { path = [] }
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Glow Control").font(.largeTitle.bold())
                Text(greeting).font(.subheadline).foregroundStyle(Theme.secondaryText)
            }
            Spacer()
            Button { showAdd = true } label: {
                Image(systemName: "plus")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(Theme.card, in: Circle())
            }
            .accessibilityLabel("Add device")
        }
        .padding(.top, 12)
    }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: .now) {
        case 5..<12: return "Good morning"
        case 12..<18: return "Good afternoon"
        default: return "Good evening"
        }
    }

    private var deviceTile: some View {
        let status = model.state
        let isOn = status?.isOn == true
        let tint = status.map { $0.displayColor.swiftUIColor } ?? Theme.accent
        return ZStack(alignment: .topTrailing) {
            Button { path = ["device"] } label: {
                VStack(alignment: .leading, spacing: 10) {
                    StringLightsPreview(color: model.effectColor?.swiftUIColor ?? tint, isOn: isOn, bulbs: 4)
                        .frame(width: 70, height: 40)
                        .padding(.top, 8)
                    Spacer(minLength: 0)
                    Text(model.deviceName)
                        .font(.headline)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    HStack(spacing: 5) {
                        Circle()
                            .fill(status == nil ? Color.orange : Theme.online)
                            .frame(width: 7, height: 7)
                        Text(tileStatus)
                            .font(.caption)
                            .foregroundStyle(Theme.secondaryText)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 130, alignment: .leading)
                .padding(14)
                .background(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Theme.glassStroke, lineWidth: 1))
                        .overlay(
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .fill(LinearGradient(colors: [tint.opacity(isOn ? 0.28 : 0), .clear], startPoint: .topLeading, endPoint: .bottomTrailing))
                        )
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(model.deviceName), \(tileStatus)")
            .accessibilityHint("Opens the light's controls")

            PowerToggle(isOn: isOn, tint: tint, size: 40) {
                Task { await model.setPower(!isOn) }
            }
            .disabled(status == nil)
            .opacity(status == nil ? 0.4 : 1)
            .padding(12)
        }
    }

    private var homeTint: Color {
        if let effect = model.effectColor { return effect.swiftUIColor }
        return model.state.map { $0.displayColor.swiftUIColor } ?? Theme.accent
    }

    private var quickScenes: some View {
        let scenes = model.customScenes.map(\.scene) + LightScene.all.filter {
            ["sunset", "cozy", "aurora", "rainbow", "party", "fire", "night", "candy"].contains($0.id)
        }
        return VStack(alignment: .leading, spacing: 10) {
            Text("Quick scenes")
                .font(.headline)
                .foregroundStyle(Theme.secondaryText)
                .padding(.top, 6)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(scenes) { scene in
                        let active = scene.isShowing(on: model.state, running: model.runningScene)
                        Button {
                            Task { await model.play(scene) }
                        } label: {
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(LinearGradient(colors: scene.tileColors, startPoint: .topLeading, endPoint: .bottomTrailing))
                                    .frame(width: 28, height: 28)
                                    .overlay(Image(systemName: scene.symbol).font(.caption.weight(.bold)).foregroundStyle(.white))
                                Text(scene.name).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                            }
                            .padding(.leading, 6)
                            .padding(.trailing, 14)
                            .padding(.vertical, 6)
                            .background(Theme.card, in: Capsule())
                            .overlay(Capsule().stroke(active ? Theme.accent : .clear, lineWidth: 2))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
                    }
                }
            }
        }
    }

    private var tileStatus: String {
        guard let status = model.state else { return model.statusSummary }
        return status.isOn ? "On · \(status.brightness)%" : "Off"
    }

    private var addTile: some View {
        Button { showAdd = true } label: {
            VStack(spacing: 10) {
                Image(systemName: "plus.circle.fill").font(.system(size: 34))
                Text("Add device").font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(Theme.accent)
            .frame(maxWidth: .infinity, minHeight: 130)
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(Theme.accent.opacity(0.4), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
            )
        }
        .buttonStyle(.plain)
    }
}

struct AddDeviceView: View {
    @ObservedObject var model: ControlModel
    var onConnected: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var approved = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Before you connect").font(.headline)
                        Label("Turn on LAN Control for the light in Govee Home.", systemImage: "1.circle.fill")
                        Label("Join the same Wi-Fi network as the light.", systemImage: "2.circle.fill")
                        Label("Enter the light’s IP address below.", systemImage: "3.circle.fill")
                    }
                    .font(.subheadline)
                    .card()

                    VStack(alignment: .leading, spacing: 14) {
                        Toggle("I have permission to control this light", isOn: $approved)
                        TextField("Light IP address, e.g. 192.168.1.50", text: $address)
                            .keyboardType(.numbersAndPunctuation)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .padding(12)
                            .background(Theme.cardRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        Button {
                            connect(LANDevice(ip: enteredIP, device: nil))
                        } label: {
                            HStack {
                                if model.busy { ProgressView().tint(.white) }
                                Text("Connect by IP").fontWeight(.semibold)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(!approved || !LAN.isPrivateAddress(enteredIP) || model.busy)
                    }
                    .card()

                    VStack(alignment: .leading, spacing: 12) {
                        Button("Find nearby H7025 lights", systemImage: "wifi") {
                            Task { await model.discover() }
                        }
                        .disabled(!approved || model.busy)
                        ForEach(model.nearby) { device in
                            Button("Connect to H7025 · \(device.ip)") { connect(device) }
                                .disabled(!approved || model.busy)
                        }
                        ForEach(model.devices.filter { $0.id != model.selected?.id }) { device in
                            Button("Reconnect · \(device.ip)") { connect(device) }
                                .disabled(model.busy)
                        }
                        Text("Finding lights automatically needs Apple’s multicast permission, which sideloaded apps usually don’t have. Connect by IP always works.")
                            .font(.footnote)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    .card()

                    Label(model.message, systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryText)
                }
                .padding(16)
            }
            .background(LiveBackground(tint: model.liveColor))
            .navigationTitle("Add device")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            if address.isEmpty, let ip = model.selected?.ip ?? model.devices.last?.ip { address = ip }
        }
    }

    private var enteredIP: String { address.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func connect(_ device: LANDevice) {
        Task {
            await model.connect(device)
            if model.selected?.id == device.id && model.state != nil {
                dismiss()
                onConnected()
            }
        }
    }
}
