import Foundation

@main
struct ReceiverCredentialTests {
    final class Storage { var value: String?; var writes = 0 }
    static func main() throws {
        let storage = Storage()
        let a = ReceiverCredential(String(repeating: "a", count: 64))!, b = ReceiverCredential(String(repeating: "b", count: 64))!
        var store = ReceiverCredentialStore(read: { storage.value }, write: { storage.value = $0; storage.writes += 1 }, generate: { a })
        let first = try store.loadOrCreate()
        let restarted = ReceiverCredentialStore(read: { storage.value }, write: { storage.value = $0 }, generate: { b })
        try check(try restarted.loadOrCreate() == first, "credential persists across independent store instances")
        try check(try store.loadOrCreate().watchURL == first.watchURL && storage.writes == 1, "reload never regenerates a saved link")
        try check(first.watchURL.path == "/watch" && first.watchURL.query == nil && first.watchURL.fragment == "key=\(a.value)", "credential is only in the fragment")
        try check(a.accepts(a.value) && !a.accepts(b.value) && !a.accepts(nil) && !a.accepts(""), "credential authentication fails closed")
        store.generate = { b }
        let replacement = try store.reset(replacing: first)
        try check(replacement == b && !replacement.accepts(first.value), "reset revokes old authentication")
        try check(try restarted.loadOrCreate() == replacement, "reset is persisted before returning")
        let failing = ReceiverCredentialStore(read: { storage.value }, write: { _ in throw ReceiverCredentialStore.Failure.unavailable }, generate: { a })
        var failed = false
        do { _ = try failing.reset(replacing: replacement) } catch { failed = true }
        try check(failed && storage.value == replacement.value, "failed reset leaves stored credential intact")
        storage.value = "corrupt"
        do { _ = try store.loadOrCreate(); throw Failure.unexpected } catch is ReceiverCredentialStore.Failure { }
        try check(storage.value == "corrupt", "invalid persisted state is not silently replaced")
        let locked = ReceiverCredentialStore(read: { throw ReceiverCredentialStore.Failure.unavailable }, write: { _ in throw Failure.unexpected })
        do { _ = try locked.loadOrCreate(); throw Failure.unexpected } catch is ReceiverCredentialStore.Failure { }
        let random = try ReceiverCredential.random(), other = try ReceiverCredential.random()
        try check(random != other && random.value.count == 64, "cryptographic random credentials are distinct and bounded")
        var frames = LocalVideoFrames()
        frames.prepare(); frames.activate(); frames.viewerRequest(uptime: 1)
        let ticket = frames.admit(at: .now, uptime: 1)!, oldToken = frames.accessToken
        frames.revokeViewers()
        try check(frames.state == .active && frames.accessToken != oldToken && frames.latest == nil, "reset revokes sessions without auto-stopping capture")
        try check(!frames.complete(ticket, jpeg: Data([255,216,255,217]), width: 854, height: 480), "reset ignores old encoder completion")
        try check(replacement.watchURL == b.watchURL && replacement.watchURL != first.watchURL, "only reset changes the permanent URL")
        print("PASS permanent receiver: one-time creation, persistence/reload, fragment privacy, authentication, atomic reset/failures, random keys, capture generation cleanup")
    }
    enum Failure: Error { case unexpected }
    private static func check(_ value: Bool, _ message: String) throws {
        if !value { throw NSError(domain: "ReceiverCredentialTests", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
    }
}
