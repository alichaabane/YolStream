#if !targetEnvironment(simulator)
import SwiftUI
import UIKit

/// Diagnostic-only page: registers the external-display scene accessory and
/// records every system event without rendering any media. It is reachable from
/// Settings & Diagnostics and starts disabled.
@MainActor
struct ExternalDisplayDiagnosticView: View {
    @State private var model = ExternalDisplayDiagnosticModel()
    @State private var accessoryEnabled = false
    @ObservedObject private var car = NavigationDiagnostics.shared

    var body: some View {
        List {
            Section("Control") {
                Toggle("Enable external display diagnostic", isOn: accessoryBinding)
                    .disabled(car.connected)
                HStack {
                    Button("Refresh", systemImage: "arrow.clockwise") { refresh() }
                    Button("Clear history", systemImage: "trash") { model.clearEvents() }
                    Button("Copy report", systemImage: "doc.on.doc") {
                        UIPasteboard.general.setItems([["public.utf8-plain-text": model.report()]],
                                                      options: [.localOnly: true])
                    }
                }
                .buttonStyle(.bordered)
                Text("Disconnect from any vehicle before enabling. This test renders no video, browser, IPTV or captured frames.")
                    .font(.footnote)
                    .foregroundStyle(CarStreamTheme.muted)
            }
            Section("Accessory") {
                LabeledContent("Enabled", value: model.enabled ? "Yes" : "No")
                LabeledContent("Availability", value: model.available ? "Available" : "Not available")
                LabeledContent("External scene", value: model.attachmentStatus)
            }
            Section("Scene") {
                LabeledContent("Scene role", value: model.role ?? "—")
                LabeledContent("Activation state", value: model.activationState ?? "—")
                LabeledContent("Display points", value: model.pointsSize ?? "—")
                LabeledContent("Native pixels", value: model.nativeSize ?? "—")
                LabeledContent("Scale", value: model.scale ?? "—")
            }
            Section("Receiver") {
                LabeledContent("Connected scene roles", value: model.connectedRoles.isEmpty ? "—" : model.connectedRoles.joined(separator: ", "))
                LabeledContent("CarPlay connection", value: model.carPlayConnected ? "Scene connected" : "Not connected")
                LabeledContent("Receiver video capability", value: model.videoCapabilityLabel)
            }
            if model.attached {
                Section("Result") {
                    Label("External display diagnostic · system scene attached", systemImage: "externaldisplay.connected.to.line.below")
                        .foregroundStyle(CarStreamTheme.success)
                }
            }
            Section("Events") {
                if model.events.isEmpty {
                    Text("No events yet.").foregroundStyle(CarStreamTheme.muted)
                } else {
                    ForEach(model.events) { event in
                        Text(event.label)
                            .font(.footnote.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("External Display Test")
        .onAppear { refresh() }
        .onChange(of: car.connected) { _, connected in
            if connected { accessoryBinding.wrappedValue = false }
            refresh()
        }
        .onChange(of: car.videoCapability) { _, _ in refresh() }
        .onDisappear { accessoryBinding.wrappedValue = false }
        .sceneAccessory {
            ExternalNonInteractiveAccessory(isEnabled: accessoryBinding) {
                ExternalDisplayDiagnosticAttachment(model: model)
            }
            .onAvailabilityChange { available in
                model.setAvailable(available)
            }
        }
    }

    private var accessoryBinding: Binding<Bool> {
        Binding(get: { accessoryEnabled }, set: { value in
            let enabled = value && !car.connected
            model.setEnabled(enabled)
            accessoryEnabled = enabled
        })
    }

    private func refresh() {
        let roles = UIApplication.shared.connectedScenes.map { $0.session.role.rawValue }
        model.snapshot(connectedRoles: roles,
                       carPlayConnected: NavigationDiagnostics.shared.connected,
                       videoCapability: NavigationDiagnostics.shared.videoCapability)
    }
}

@MainActor
private struct ExternalDisplayDiagnosticAttachment: UIViewRepresentable {
    let model: ExternalDisplayDiagnosticModel

    func makeUIView(context: Context) -> ExternalDisplayAttachmentView {
        let view = ExternalDisplayAttachmentView()
        view.onChange = { [weak model] view, attached in
            guard let model else { return }
            if attached {
                model.attach(token: view.token, role: view.role ?? "", activation: view.activationLabel,
                             points: view.pointsLabel, native: view.nativeLabel, scale: view.scaleLabel)
            } else {
                model.detach(token: view.token)
            }
        }
        return view
    }

    func updateUIView(_ view: ExternalDisplayAttachmentView, context: Context) {}

    static func dismantleUIView(_ view: ExternalDisplayAttachmentView, coordinator: ()) {
        view.onChange?(view, false)
        view.onChange = nil
    }
}

@MainActor
private final class ExternalDisplayAttachmentView: UIView {
    let token = UUID()
    var onChange: ((ExternalDisplayAttachmentView, Bool) -> Void)?

    override init(frame: CGRect = .zero) {
        super.init(frame: frame)
        backgroundColor = .black
        isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    var role: String? { window?.windowScene?.session.role.rawValue }
    var isEligible: Bool { window?.windowScene?.session.role == .windowExternalDisplayNonInteractive }
    var activationLabel: String { (window?.windowScene?.activationState).map { String(describing: $0) } ?? "—" }
    var pointsLabel: String? {
        (window?.windowScene?.screen).map { "\(Int($0.bounds.width))x\(Int($0.bounds.height))" }
    }
    var nativeLabel: String? {
        (window?.windowScene?.screen).map { "\(Int($0.nativeBounds.width))x\(Int($0.nativeBounds.height))" }
    }
    var scaleLabel: String? {
        (window?.windowScene?.screen).map { String(format: "%.2f", $0.scale) }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        let attached = window != nil && isEligible
        onChange?(self, attached)
    }
}
#endif
