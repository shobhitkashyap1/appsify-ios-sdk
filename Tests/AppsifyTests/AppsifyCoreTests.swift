import XCTest
@testable import Appsify

private final class MemoryStore: AppsifyStore {
    var values: [String: Any] = [:]
    func get(_ key: String) -> Any? { return values[key] }
    func set(_ key: String, _ value: Any) { values[key] = value }
    func remove(_ key: String) { values[key] = nil }
}

private final class FakeTransport: AppsifyTransport {
    var status = -1
    var bodies: [Data] = []
    var during: (() -> Void)?
    func post(url: URL, key: String, body: Data) -> Int {
        bodies.append(body)
        let work = during
        during = nil
        work?()
        return status
    }
}

final class AppsifyCoreTests: XCTestCase {
    private let key = "afdev_" + String(repeating: "a", count: 43)
    private let url = URL(string: "https://example.invalid")!

    func testServerKeyIsRefused() {
        XCTAssertNil(AppsifyCore(devKey: "afsrv_" + String(repeating: "a", count: 43), endpoint: url, store: MemoryStore(), transport: FakeTransport()))
    }

    func testConsentQueueAndWithdrawal() {
        let store = MemoryStore(), network = FakeTransport()
        let core = AppsifyCore(devKey: key, endpoint: url, store: store, transport: network)!
        XCTAssertFalse(core.track("signup"))
        XCTAssertTrue(store.values.isEmpty)
        core.grantConsent()
        XCTAssertTrue(core.track("purchase", currency: "INR", amountMinor: 100))
        XCTAssertFalse(core.track("Bad Name"))
        XCTAssertFalse(core.track("signup\n"))
        XCTAssertFalse(core.flush())
        XCTAssertEqual((store.values["queue"] as? [[String: Any]])?.count, 2)
        network.status = 200
        XCTAssertTrue(core.flush())
        core.withdrawConsent()
        XCTAssertTrue(store.values.isEmpty)
    }

    private func names(_ store: MemoryStore) -> [String] {
        return (store.values["queue"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
    }

    func testEventsAddedWhileSendingAreNotLost() {
        let store = MemoryStore(), network = FakeTransport()
        let core = AppsifyCore(devKey: key, endpoint: url, store: store, transport: network)!
        core.grantConsent()
        for i in 0..<99 { core.track("old_\(i)") }  // queue is now full (100)
        network.status = 200
        network.during = {
            core.track("late_one")  // trims the oldest event while a batch is in flight
            network.status = 200
        }
        XCTAssertTrue(core.flush())
        let sent = network.bodies.flatMap { body -> [String] in
            let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
            return (json?["events"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        }
        XCTAssertEqual(Set(sent).count, 101)  // first_open, 99 old and the late one
        XCTAssertEqual(sent.count, 101)
        XCTAssertTrue(names(store).isEmpty)
    }

    func testWithdrawalWhileSendingLeavesNothingStored() {
        let store = MemoryStore(), network = FakeTransport()
        let core = AppsifyCore(devKey: key, endpoint: url, store: store, transport: network)!
        core.grantConsent()
        network.status = 200
        network.during = { core.withdrawConsent() }
        XCTAssertFalse(core.flush())
        XCTAssertTrue(store.values.isEmpty)
    }

    func testRejectedBatchIsDroppedAndLimitedBatchIsKept() {
        let store = MemoryStore(), network = FakeTransport()
        let core = AppsifyCore(devKey: key, endpoint: url, store: store, transport: network)!
        core.grantConsent()
        network.status = 429
        XCTAssertFalse(core.flush())
        XCTAssertEqual(names(store), ["first_open"])
        network.status = 400
        XCTAssertTrue(core.flush())
        XCTAssertTrue(names(store).isEmpty)
    }

    func testInstallIDDoesNotWaitForTheNetwork() {
        let store = MemoryStore(), network = FakeTransport()
        let release = DispatchSemaphore(value: 0), started = DispatchSemaphore(value: 0), finished = DispatchSemaphore(value: 0)
        network.status = 200
        network.during = {
            started.signal()
            release.wait()
            finished.signal()
        }
        let appsify = Appsify(core: AppsifyCore(devKey: key, endpoint: url, store: store, transport: network)!, conversions: ConversionReporter(store: MemoryStore(), updater: FakeUpdater()))
        appsify.setConsent(true)
        XCTAssertEqual(started.wait(timeout: .now() + 5), .success)
        let begin = Date()
        XCTAssertNotNil(appsify.installID)
        XCTAssertLessThan(Date().timeIntervalSince(begin), 1)
        release.signal()
        XCTAssertEqual(finished.wait(timeout: .now() + 5), .success)
    }

    /// Runs only when a local test server is given. See README.
    func testAgainstARunningServer() throws {
        let env = ProcessInfo.processInfo.environment
        guard let address = env["APPSIFY_E2E_URL"], let devKey = env["APPSIFY_E2E_KEY"], let endpoint = URL(string: address) else {
            throw XCTSkip("set APPSIFY_E2E_URL and APPSIFY_E2E_KEY to run")
        }
        let core = AppsifyCore(devKey: devKey, endpoint: endpoint, store: MemoryStore(), transport: URLSessionTransport())!
        core.grantConsent()
        XCTAssertTrue(core.track("signup"))
        XCTAssertTrue(core.track("purchase", currency: "USD", amountMinor: 499))
        XCTAssertTrue(core.flush(), "the server did not accept the events")
    }
}

private final class FakeUpdater: ConversionUpdater {
    var accept = true
    var values: [Int] = []
    func update(_ value: Int, coarse: AppsifyCoarseValue?, lock: Bool) -> Bool {
        values.append(value)
        return accept
    }
}

final class ConversionReporterTests: XCTestCase {
    private func wait(_ work: (@escaping (Bool) -> Void) -> Void) -> Bool {
        let done = expectation(description: "done")
        var result = false
        work { result = $0; done.fulfill() }
        waitForExpectations(timeout: 5)
        return result
    }

    func testFirstLaunchValueIsSentOnceAndRetriedAfterAFailure() {
        let store = MemoryStore(), apple = FakeUpdater()
        let reporter = ConversionReporter(store: store, updater: apple)
        apple.accept = false
        XCTAssertFalse(wait { reporter.start($0) })
        apple.accept = true
        XCTAssertTrue(wait { reporter.start($0) })
        XCTAssertTrue(wait { reporter.start($0) })
        XCTAssertEqual(apple.values, [0, 0])
    }

    func testLaterValueIsNeverOverwrittenByStart() {
        let store = MemoryStore(), apple = FakeUpdater()
        let reporter = ConversionReporter(store: store, updater: apple)
        XCTAssertTrue(wait { reporter.update(5, coarse: .high, lock: false, $0) })
        XCTAssertTrue(wait { reporter.start($0) })
        XCTAssertFalse(wait { reporter.update(64, coarse: nil, lock: false, $0) })
        XCTAssertFalse(wait { reporter.update(-1, coarse: nil, lock: false, $0) })
        XCTAssertEqual(apple.values, [5])
    }
}
