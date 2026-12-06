import Foundation
#if os(iOS) && canImport(AdAttributionKit)
import AdAttributionKit
#endif

/// Apple's three coarse conversion values.
public enum AppsifyCoarseValue { case low, medium, high }

protocol ConversionUpdater {
    /// Returns true when Apple accepted the value. May block; never called on the main thread.
    func update(_ value: Int, coarse: AppsifyCoarseValue?, lock: Bool) -> Bool
}

/// Tells Apple's AdAttributionKit about the install and its value. Nothing is sent to Appsify from here.
/// Calls run one at a time, so the first-launch 0 can never overwrite a later, higher value.
final class ConversionReporter {
    private static let flag = "appsify.attribution_started"
    private let queue = DispatchQueue(label: "com.appsify.sdk.attribution")
    private let store: AppsifyStore
    private let updater: ConversionUpdater

    init(store: AppsifyStore, updater: ConversionUpdater) {
        self.store = store
        self.updater = updater
    }

    func start(_ done: ((Bool) -> Void)? = nil) {
        queue.async {
            if self.store.get(Self.flag) != nil { done?(true); return }
            done?(self.send(0, nil, false))
        }
    }

    func update(_ value: Int, coarse: AppsifyCoarseValue?, lock: Bool, _ done: ((Bool) -> Void)? = nil) {
        guard (0...63).contains(value) else { done?(false); return }
        queue.async { done?(self.send(value, coarse, lock)) }
    }

    private func send(_ value: Int, _ coarse: AppsifyCoarseValue?, _ lock: Bool) -> Bool {
        let accepted = updater.update(value, coarse: coarse, lock: lock)
        if accepted { store.set(Self.flag, true) }   // a refused call is tried again next launch
        return accepted
    }
}

struct AppleConversionUpdater: ConversionUpdater {
    private final class Result { var accepted = false }

    func update(_ value: Int, coarse: AppsifyCoarseValue?, lock: Bool) -> Bool {
        #if os(iOS) && canImport(AdAttributionKit)
        if #available(iOS 17.4, *) {
            let result = Result()
            let done = DispatchSemaphore(value: 0)
            Task {
                do {
                    if let coarse = coarse {
                        let apple: CoarseConversionValue
                        switch coarse {
                        case .low: apple = .low
                        case .medium: apple = .medium
                        case .high: apple = .high
                        }
                        try await Postback.updateConversionValue(value, coarseConversionValue: apple, lockPostback: lock)
                    } else {
                        try await Postback.updateConversionValue(value, lockPostback: lock)
                    }
                    result.accepted = true
                } catch {
                    result.accepted = false
                }
                done.signal()
            }
            return done.wait(timeout: .now() + 10) == .success && result.accepted
        }
        #endif
        return false   // older iOS, or not an iPhone/iPad
    }
}
