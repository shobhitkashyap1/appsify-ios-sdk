import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking  // Linux only; on Apple platforms URLSession is in Foundation
#endif

protocol AppsifyStore {
    func get(_ key: String) -> Any?
    func set(_ key: String, _ value: Any)
    func remove(_ key: String)
}

protocol AppsifyTransport {
    /// Returns the HTTP status, or -1 when the network failed.
    func post(url: URL, key: String, body: Data) -> Int
}

/// Platform logic. State is guarded by a lock that is never held during a network call.
/// `flush()` must not run twice at once: `Appsify` calls it from one serial queue.
final class AppsifyCore {
    private static let batchSize = 20, maxQueue = 100
    private let key: String
    private let url: URL
    private let store: AppsifyStore
    private let transport: AppsifyTransport
    private let lock = NSLock()

    init?(devKey: String, endpoint: URL, store: AppsifyStore, transport: AppsifyTransport) {
        guard AppsifyCore.matches(devKey, "afdev_[A-Za-z0-9_-]{43}") else { return nil }
        self.key = devKey
        self.url = endpoint.appendingPathComponent("api/sdk/v1/events")
        self.store = store
        self.transport = transport
    }

    private static func matches(_ value: String, _ pattern: String) -> Bool {
        return value.range(of: "^(?:" + pattern + ")\\z", options: .regularExpression) != nil
    }

    private func locked<T>(_ work: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return work()
    }

    private var consented: Bool { return store.get("consent") as? Bool == true }

    var hasConsent: Bool { return locked { consented } }

    func grantConsent() {
        locked {
            store.set("consent", true)
            if store.get("opened") == nil {
                add("first_open", [:])
                store.set("opened", true)
            }
        }
    }

    var installID: String? { return locked { consented ? store.get("install") as? String : nil } }

    func withdrawConsent() {
        locked { ["consent", "install", "queue", "opened"].forEach { store.remove($0) } }
    }

    @discardableResult
    func track(_ name: String, currency: String? = nil, amountMinor: Int64 = 0) -> Bool {
        guard AppsifyCore.matches(name, "[a-z][a-z0-9_]{0,39}") else { return false }
        var extra: [String: Any] = [:]
        if let currency = currency {
            guard AppsifyCore.matches(currency, "[A-Z]{3}"), amountMinor >= 0 else { return false }
            extra["currency"] = currency
            extra["amount_minor"] = amountMinor
        }
        return locked {
            guard consented else { return false }
            add(name, extra)
            return true
        }
    }

    /// True when nothing is left to send.
    @discardableResult
    func flush() -> Bool {
        while true {
            let batch: [[String: Any]] = locked { consented ? Array(events().prefix(AppsifyCore.batchSize)) : [] }
            if batch.isEmpty { return hasConsent }
            guard let body = try? JSONSerialization.data(withJSONObject: ["events": batch]) else {
                locked { store.remove("queue") }
                return false
            }
            let status = transport.post(url: url, key: key, body: body)
            guard (200..<300).contains(status) || status == 400 else { return false }
            // Remove exactly what was sent: events may have been added or trimmed meanwhile.
            let sent = Set(batch.compactMap { $0["event_id"] as? String })
            locked {
                if consented {
                    store.set("queue", events().filter { !sent.contains($0["event_id"] as? String ?? "") })
                }
            }
        }
    }

    private func events() -> [[String: Any]] {
        return store.get("queue") as? [[String: Any]] ?? []
    }

    private func newID() -> String {
        return UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }

    private func add(_ name: String, _ extra: [String: Any]) {
        let install: String
        if let saved = store.get("install") as? String {
            install = saved
        } else {
            install = newID()
            store.set("install", install)
        }
        var event: [String: Any] = [
            "event_id": newID(), "name": name, "install_id": install,
            "occurred_at": Int64(Date().timeIntervalSince1970 * 1000),
        ]
        extra.forEach { event[$0.key] = $0.value }
        var pending = events()
        pending.append(event)
        store.set("queue", Array(pending.suffix(AppsifyCore.maxQueue)))
    }
}

struct DefaultsStore: AppsifyStore {
    let defaults: UserDefaults
    func get(_ key: String) -> Any? { return defaults.object(forKey: "appsify." + key) }
    func set(_ key: String, _ value: Any) { defaults.set(value, forKey: "appsify." + key) }
    func remove(_ key: String) { defaults.removeObject(forKey: "appsify." + key) }
}

struct URLSessionTransport: AppsifyTransport {
    private final class Result { var status = -1 }

    func post(url: URL, key: String, body: Data) -> Int {
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        let result = Result()
        let done = DispatchSemaphore(value: 0)
        let task = URLSession.shared.dataTask(with: request) { _, response, _ in
            result.status = (response as? HTTPURLResponse)?.statusCode ?? -1
            done.signal()
        }
        task.resume()
        done.wait()
        return result.status
    }
}
