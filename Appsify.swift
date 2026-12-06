import Foundation

/// Appsify iOS SDK 0.1.0. No IDFA, no fingerprinting, no events stored or sent before consent.
/// (`startAttribution()` keeps one local yes/no flag and sends nothing to Appsify.)
///
///     let appsify = Appsify(devKey: "afdev_…", endpoint: URL(string: "https://appsify.radotechnology.com")!)
///     appsify?.setConsent(true)          // only after the user agrees
///     appsify?.track("signup")
public final class Appsify {
    private let core: AppsifyCore
    private let network = DispatchQueue(label: "com.appsify.sdk.network")
    private let conversions: ConversionReporter

    /// Returns nil for anything but a dev key: a server key must never ship inside an app.
    public convenience init?(devKey: String, endpoint: URL) {
        let defaults = UserDefaults(suiteName: "com.appsify.sdk") ?? .standard
        guard let core = AppsifyCore(devKey: devKey, endpoint: endpoint,
                                     store: DefaultsStore(defaults: defaults), transport: URLSessionTransport()) else { return nil }
        self.init(core: core, conversions: ConversionReporter(store: DefaultsStore(defaults: defaults), updater: AppleConversionUpdater()))
    }

    init(core: AppsifyCore, conversions: ConversionReporter) {
        self.core = core
        self.conversions = conversions
    }

    /// Apple attribution (AdAttributionKit, iOS 17.4+). Call at every launch; only the first successful call does anything.
    /// It sends nothing to Appsify and stores one local yes/no flag, independent of `setConsent`.
    public func startAttribution() {
        conversions.start()
    }

    /// Your own 0...63 value for what this user did. Apple decides whether it appears in the report.
    public func updateConversionValue(_ value: Int, coarse: AppsifyCoarseValue? = nil, lockPostback: Bool = false) {
        conversions.update(value, coarse: coarse, lock: lockPostback)
    }

    public func setConsent(_ granted: Bool) {
        if granted {
            core.grantConsent()
            flush()
        } else {
            core.withdrawConsent()
        }
    }

    public func track(_ name: String) {
        if core.track(name) { flush() }
    }

    /// amountMinor is in the smallest unit, for example cents.
    public func track(_ name: String, currency: String, amountMinor: Int64) {
        if core.track(name, currency: currency, amountMinor: amountMinor) { flush() }
    }

    /// Send this to your backend so its events can carry install_id. nil before consent.
    /// Never waits for the network.
    public var installID: String? {
        return core.installID
    }

    /// Sends queued events in the background. Call when the app returns to the foreground.
    public func flush() {
        network.async { _ = self.core.flush() }
    }
}
