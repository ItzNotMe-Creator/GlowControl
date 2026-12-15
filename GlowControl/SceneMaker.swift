import SwiftUI
import UIKit

/// Lets the user build an animated scene from their own colors, try it live and save it.
struct SceneMaker: View {
    @ObservedObject var model: ControlModel
    @Environment(\.dismiss) private var dismiss
    @State private var draft: CustomScene
    @State private var custom = Color(red: 1, green: 0.4, blue: 0.7)
    private let isNew: Bool

    private static let choices: [RGB] = NamedColor.palette.map(\.rgb) + [
        RGB(r: 255, g: 255, b: 255), RGB(r: 255, g: 140, b: 60), RGB(r: 120, g: 255, b: 0), RGB(r: 0, g: 255, b: 190)
    ]

    init(model: ControlModel, editing: CustomScene? = nil) {
        self.model = model
        isNew = editing == nil
        _draft = State(initialValue: editing ?? CustomScene(
            name: "My scene",
            effect: Effect(colors: [RGB(r: 255, g: 0, b: 90), RGB(r: 0, g: 200, b: 255)], seconds: 2, fade: true)
        ))
    }

    private var previewID: String { "preview-\(draft.id.uuidString)" }
    private var previewing: Bool { model.runningScene == previewID }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    preview
                    colorsCard
                    motionCard
                    TextField("Scene name", text: $draft.name)
                        .padding(14)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .padding(16)
            }
            .background(LiveBackground(tint: draft.effect.colors.first ?? model.liveColor))
            .navigationTitle(isNew ? "New scene" : "Edit scene")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { close() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var scene = draft
                        scene.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
                        if scene.name.isEmpty { scene.name = "My scene" }
                        model.saveCustomScene(scene)
                        close()
                        // Restart it with the new settings, even if the old version was running.
                        model.stopScene()
                        Task { await model.play(scene.scene) }
                    }
                    .disabled(draft.effect.colors.isEmpty)
                }
            }
        }
        .preferredColorScheme(.dark)
        .onChange(of: draft.effect) { _, effect in
            // Keep a running preview in step with the edits.
            if previewing { Task { await model.startEffect(effect, id: previewID) } }
        }
    }

    private var preview: some View {
        VStack(spacing: 14) {
            TimelineView(.animation) { context in
                let colors = draft.effect.colors.map(\.swiftUIColor)
                let shift = context.date.timeIntervalSinceReferenceDate / max(0.3, draft.effect.seconds * Double(max(1, colors.count)))
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(colors.count > 1
                          ? AnyShapeStyle(AngularGradient(colors: colors + [colors[0]], center: .center, angle: .degrees(shift * 360)))
                          : AnyShapeStyle(colors.first ?? .gray))
                    .frame(height: 110)
                    .overlay(
                        Image(systemName: "paintbrush.pointed.fill")
                            .font(.largeTitle)
                            .foregroundStyle(.white)
                            .shadow(radius: 4)
                    )
            }
            Button {
                Task {
                    if previewing { model.stopScene() } else { await model.startEffect(draft.effect, id: previewID) }
                }
            } label: {
                Label(previewing ? "Stop preview" : "Try it on the lights", systemImage: previewing ? "stop.fill" : "play.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(previewing ? Theme.cardRaised : Theme.accent, in: Capsule())
                    .foregroundStyle(previewing ? Color.white : Color.black)
            }
            .buttonStyle(.plain)
            .disabled(model.state == nil || draft.effect.colors.isEmpty)
        }
        .card(padding: 16)
    }

    private var colorsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Colors").font(.headline)
                Spacer()
                Text("\(draft.effect.colors.count) of 8").font(.footnote).foregroundStyle(Theme.secondaryText)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Array(draft.effect.colors.enumerated()), id: \.offset) { index, color in
                        Button {
                            draft.effect.colors.remove(at: index)
                        } label: {
                            Circle()
                                .fill(color.swiftUIColor)
                                .frame(width: 40, height: 40)
                                .overlay(alignment: .topTrailing) {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.footnote)
                                        .foregroundStyle(.white, .black.opacity(0.6))
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove color \(index + 1)")
                    }
                    if draft.effect.colors.isEmpty {
                        Text("Tap colors below to add them.").font(.footnote).foregroundStyle(Theme.secondaryText)
                    }
                }
                .padding(.vertical, 2)
            }
            Divider()
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 12) {
                ForEach(Self.choices, id: \.self) { color in
                    Button { add(color) } label: {
                        Circle().fill(color.swiftUIColor).frame(width: 34, height: 34)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Add color")
                }
                ColorPicker("Custom color", selection: $custom, supportsOpacity: false)
                    .labelsHidden()
                    .frame(width: 34, height: 34)
            }
            Button("Add custom color") { add(RGB(custom)) }
                .font(.footnote.weight(.semibold))
        }
        .card(padding: 18)
    }

    private var motionCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Motion").font(.headline)
            Picker("Style", selection: $draft.effect.fade) {
                Text("Smooth fade").tag(true)
                Text("Jump").tag(false)
            }
            .pickerStyle(.segmented)
            Toggle("Random order", isOn: $draft.effect.shuffle)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Speed")
                    Spacer()
                    Text(String(format: "%.1f s per color", draft.effect.seconds))
                        .monospacedDigit()
                        .foregroundStyle(Theme.secondaryText)
                }
                Slider(value: $draft.effect.seconds, in: 0.3...6, step: 0.1) {
                    Text("Seconds per color")
                } minimumValueLabel: {
                    Image(systemName: "hare.fill")
                } maximumValueLabel: {
                    Image(systemName: "tortoise.fill")
                }
                .tint(Theme.accent)
            }
        }
        .font(.subheadline)
        .card(padding: 18)
    }

    private func add(_ color: RGB) {
        guard draft.effect.colors.count < 8 else { return }
        draft.effect.colors.append(color)
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private func close() {
        if previewing { model.stopScene() }
        dismiss()
    }
}

extension RGB {
    /// Converts a SwiftUI color picked in ColorPicker.
    init(_ color: Color) {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        func byte(_ value: CGFloat) -> UInt8 { UInt8((min(1, max(0, value)) * 255).rounded()) }
        self.init(r: byte(red), g: byte(green), b: byte(blue))
    }
}
