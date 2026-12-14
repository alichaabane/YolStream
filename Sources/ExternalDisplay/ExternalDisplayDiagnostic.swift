import Foundation
import Observation

/// A single timestamped event recorded by the external-display diagnostic.
struct ExternalDisplayEvent: Equatable, Identifiable, Sendable {
    let id: UUID
    let date: Date
    let message: String

    init(message: String, date: Date = Date()) {
        self.id = UUID()
        self.date = date
        self.message = message
    }

    var label: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return "\(formatter.string(from: date))  \(message)"
    }
}

/// Pure, testable state for the external-display diagnostic.
///
/// This type deliberately holds only primitive values and Foundation/Observation
/// types so it compiles and runs on macOS for the regression suite without any
/// UIKit scene type. The owning SwiftUI view feeds it availability, attachment
/// and lifecycle events read from the system window scene.
///
/// Availability and attachment are recorded independently: an accessory can be
/// "available" while nothing is attached, and disabling the test always clears
/// the recorded external output. A stale callback can never report a
/// disconnected scene as connected because attachment is token-guarded and
/// requires both an enabled diagnostic and the exact eligible scene role.
@MainActor
@Observable
final class ExternalDisplayDiagnosticModel {
    /// Raw value of `UISceneSession.Role.windowExternalDisplayNonInteractive`.
    nonisolated static let eligibleRole = "UIWindowSceneSessionRoleExternalDisplayNonInteractive"
    static let eventLimit = 200

    private(set) var enabled = false
    private(set) var available = false
    private(set) var attached = false
    private(set) var role: String?
    private(set) var activationState: String?
    private(set) var pointsSize: String?
    private(set) var nativeSize: String?
    private(set) var scale: String?
    private(set) var connectedRoles: [String] = []
    private(set) var carPlayConnected = false
    private(set) var videoCapability: Bool?
    private(set) var events: [ExternalDisplayEvent] = []
    private var attachmentToken: UUID?

    func setEnabled(_ value: Bool) {
        guard value != enabled else { return }
        enabled = value
        if value {
            event("Diagnostic enabled")
        } else {
            clearAttachment()
            event("Diagnostic disabled · external output cleared")
        }
    }

    func setAvailable(_ value: Bool) {
        guard value != available else { return }
        available = value
        event(value ? "Scene accessory available" : "Scene accessory unavailable")
    }

    func attach(token: UUID, role: String, activation: String, points: String?, native: String?, scale: String?) {
        guard enabled, role == Self.eligibleRole else { return }
        guard attachmentToken == nil || attachmentToken == token else { return }
        if !attached {
            attachmentToken = token
            attached = true
            self.role = role
            self.activationState = activation
            self.pointsSize = points
            self.nativeSize = native
            self.scale = scale
            event("External scene attached · role=\(role)")
        } else {
            self.activationState = activation
            self.pointsSize = points
            self.nativeSize = native
            self.scale = scale
        }
    }

    func detach(token: UUID) {
        guard attachmentToken == token else { return }
        clearAttachment()
        event("External scene disconnected")
    }

    func setActivation(_ state: String) {
        guard attached, state != activationState else { return }
        activationState = state
        event("Scene activation → \(state)")
    }

    func snapshot(connectedRoles: [String], carPlayConnected: Bool, videoCapability: Bool?) {
        self.connectedRoles = connectedRoles
        self.carPlayConnected = carPlayConnected
        self.videoCapability = videoCapability
    }

    func clearEvents() {
        events.removeAll()
        event("Event history cleared")
    }

    func report() -> String {
        var lines: [String] = []
        lines.append("YolStream external display diagnostic")
        lines.append("Enabled: \(enabled)")
        lines.append("Accessory available: \(available)")
        lines.append("External scene attached: \(attached)")
        lines.append("Scene role: \(role ?? "—")")
        lines.append("Scene activation: \(activationState ?? "—")")
        lines.append("Display points: \(pointsSize ?? "—")")
        lines.append("Native pixels: \(nativeSize ?? "—")")
        lines.append("Scale: \(scale ?? "—")")
        lines.append("Connected scene roles: \(connectedRoles.isEmpty ? "—" : connectedRoles.joined(separator: ", "))")
        lines.append("CarPlay connection: \(carPlayConnected ? "connected" : "not connected")")
        lines.append("Receiver video capability: \(videoCapabilityLabel)")
        lines.append("Events:")
        for event in events { lines.append("  \(event.label)") }
        return lines.joined(separator: "\n")
    }

    var videoCapabilityLabel: String {
        switch videoCapability {
        case .some(true): return "Reported supported"
        case .some(false): return "Reported unsupported"
        case .none: return "Unknown"
        }
    }

    var attachmentStatus: String {
        if attached { return "External scene attached" }
        if !enabled { return "Disabled" }
        return available ? "Available · waiting for scene" : "No external display destination"
    }

    private func clearAttachment() {
        attachmentToken = nil
        attached = false
        role = nil
        activationState = nil
        pointsSize = nil
        nativeSize = nil
        scale = nil
    }

    private func event(_ message: String) {
        events.append(ExternalDisplayEvent(message: message))
        if events.count > Self.eventLimit { events.removeFirst(events.count - Self.eventLimit) }
    }
}
