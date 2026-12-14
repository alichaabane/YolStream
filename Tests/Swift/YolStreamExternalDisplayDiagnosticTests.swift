import Foundation

@main
struct YolStreamExternalDisplayDiagnosticTests {
    struct Failure: Error { let message: String }

    static func check(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw Failure(message: message) }
    }

    static let role = ExternalDisplayDiagnosticModel.eligibleRole

    @MainActor
    static func main() throws {
        try defaultOffTests()
        try availabilityIsIndependentTests()
        try attachmentRequiresEnabledAndEligibleRoleTests()
        try attachmentRecordsGeometryTests()
        try staleCallbacksAreIgnoredTests()
        try disableClearsOutputTests()
        try activationRequiresAttachmentTests()
        try snapshotAndReportTests()
        try clearEventsTests()
    }

    @MainActor
    static func defaultOffTests() throws {
        let model = ExternalDisplayDiagnosticModel()
        try check(!model.enabled, "Diagnostic starts disabled")
        try check(!model.attached, "Diagnostic starts unattached")
        try check(!model.available, "Diagnostic starts unavailable")
        try check(model.attachmentStatus == "Disabled", "Disabled status label")
        try check(model.videoCapabilityLabel == "Unknown", "Default video capability label")
        try check(model.events.isEmpty, "No initial events")
    }

    @MainActor
    static func availabilityIsIndependentTests() throws {
        let model = ExternalDisplayDiagnosticModel()
        model.setAvailable(true)
        try check(model.available, "Availability can be recorded while disabled")
        try check(!model.attached, "Availability alone never attaches a scene")
        model.setAvailable(false)
        try check(!model.available, "Availability clears")
        try check(model.events.map(\.message).contains("Scene accessory available"), "Availability event recorded")
        model.setAvailable(false)
        try check(model.events.filter { $0.message == "Scene accessory unavailable" }.count == 1,
                  "Duplicate availability value does not duplicate the event")
    }

    @MainActor
    static func attachmentRequiresEnabledAndEligibleRoleTests() throws {
        let model = ExternalDisplayDiagnosticModel()
        let token = UUID()
        model.attach(token: token, role: role, activation: "foregroundActive", points: "10x10", native: "10x10", scale: "1.00")
        try check(!model.attached, "Attachment requires the diagnostic to be enabled")
        model.setEnabled(true)
        model.attach(token: token, role: "UIWindowSceneSessionRoleApplication", activation: "foregroundActive",
                     points: "10x10", native: "10x10", scale: "1.00")
        try check(!model.attached, "Attachment requires the eligible external-display role")
        model.attach(token: token, role: role, activation: "foregroundActive", points: "10x10", native: "10x10", scale: "1.00")
        try check(model.attached, "Eligible role attaches while enabled")
        try check(model.role == role, "Recorded role matches the eligible role")
    }

    @MainActor
    static func attachmentRecordsGeometryTests() throws {
        let model = ExternalDisplayDiagnosticModel()
        let token = UUID()
        model.setEnabled(true)
        model.attach(token: token, role: role, activation: "foregroundActive",
                     points: "467x263", native: "1280x720", scale: "2.00")
        try check(model.pointsSize == "467x263", "Point size recorded")
        try check(model.nativeSize == "1280x720", "Native pixel size recorded")
        try check(model.scale == "2.00", "Scale recorded")
        try check(model.activationState == "foregroundActive", "Activation recorded")
        try check(model.events.map(\.message).contains("External scene attached · role=\(role)"), "Attach event recorded")
    }

    @MainActor
    static func staleCallbacksAreIgnoredTests() throws {
        let model = ExternalDisplayDiagnosticModel()
        let first = UUID()
        let second = UUID()
        model.setEnabled(true)
        model.attach(token: first, role: role, activation: "foregroundActive", points: nil, native: nil, scale: nil)
        try check(model.attached, "First view attaches")
        model.attach(token: second, role: role, activation: "foregroundActive", points: nil, native: nil, scale: nil)
        try check(model.attached, "A second stale view cannot displace the first")
        model.detach(token: second)
        try check(model.attached, "A stale detach cannot clear a healthy attachment")
        model.detach(token: first)
        try check(!model.attached, "The owning view detaches")
        model.detach(token: first)
        try check(model.events.filter { $0.message == "External scene disconnected" }.count == 1,
                  "A repeated stale detach does not duplicate the disconnect event")
        model.setActivation("background")
        try check(model.activationState == nil, "Activation is ignored without an attachment")
    }

    @MainActor
    static func disableClearsOutputTests() throws {
        let model = ExternalDisplayDiagnosticModel()
        let token = UUID()
        model.setEnabled(true)
        model.attach(token: token, role: role, activation: "foregroundActive",
                     points: "100x100", native: "200x200", scale: "2.00")
        model.setEnabled(false)
        try check(!model.attached, "Disabling clears the attachment")
        try check(model.role == nil, "Disabling clears the recorded role")
        try check(model.pointsSize == nil && model.nativeSize == nil && model.scale == nil,
                  "Disabling clears recorded geometry")
        try check(model.events.map(\.message).contains("Diagnostic disabled · external output cleared"),
                  "Disabling records the cleared-output event")
    }

    @MainActor
    static func activationRequiresAttachmentTests() throws {
        let model = ExternalDisplayDiagnosticModel()
        let token = UUID()
        model.setEnabled(true)
        model.attach(token: token, role: role, activation: "foregroundActive", points: nil, native: nil, scale: nil)
        model.setActivation("foregroundInactive")
        try check(model.activationState == "foregroundInactive", "Activation updates while attached")
        model.setActivation("foregroundInactive")
        try check(model.events.filter { $0.message == "Scene activation → foregroundInactive" }.count == 1,
                  "Duplicate activation does not duplicate the event")
    }

    @MainActor
    static func snapshotAndReportTests() throws {
        let model = ExternalDisplayDiagnosticModel()
        model.snapshot(connectedRoles: ["UIWindowSceneSessionRoleApplication", role],
                       carPlayConnected: true, videoCapability: false)
        try check(model.connectedRoles.count == 2, "Connected scene roles recorded")
        try check(model.carPlayConnected, "CarPlay connection recorded")
        try check(model.videoCapability == false, "Receiver video capability recorded")
        try check(model.videoCapabilityLabel == "Reported unsupported", "Unsupported capability label")
        let report = model.report()
        try check(report.contains("YolStream external display diagnostic"), "Report heading present")
        try check(report.contains("Receiver video capability: Reported unsupported"), "Report includes capability")
    }

    @MainActor
    static func clearEventsTests() throws {
        let model = ExternalDisplayDiagnosticModel()
        model.setEnabled(true)
        model.setEnabled(false)
        model.clearEvents()
        try check(model.events.count == 1, "Clearing history leaves exactly the clear event")
        try check(model.events.first?.message == "Event history cleared", "Clear event recorded")
    }
}
