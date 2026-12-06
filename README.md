# Appsify iOS SDK 0.1.0 (not yet verified on Apple platforms)

Sends events with a dev key after consent. No IDFA. Install attribution on iOS is Apple's AdAttributionKit only
(totals, not per user); SKAdNetwork is not covered. React Native apps can use sdk/react-native on iOS without this package.

## Use
Add this folder in Xcode as a local Swift package (File > Add Package Dependencies > Add Local).

    import Appsify

    let appsify = Appsify(devKey: "afdev_...", endpoint: URL(string: "https://appsify.radotechnology.com")!)
    appsify?.setConsent(true)                                   // only after the user agrees
    appsify?.track("signup")
    appsify?.track("purchase", currency: "USD", amountMinor: 499)
    appsify?.installID                                          // give this to your backend

Keep one instance for the whole app, and call `flush()` when the app returns to the foreground.

## Apple attribution (iOS 17.4+)

    appsify?.startAttribution()                              // at every launch; works once
    appsify?.updateConversionValue(5)                        // 0...63, your own meaning
    appsify?.updateConversionValue(20, coarse: .high, lockPostback: false)

Also add to Info.plist, so Apple sends a copy of the winning report to Appsify (through radotechnology.com):

    <key>AdAttributionKit</key>
    <dict>
      <key>AttributionCopyEndpoint</key>
      <string>https://radotechnology.com</string>
    </dict>

An app can have only one copy address: if another measurement tool already uses it, only one of them receives the copies.

## What has been checked
Built with Swift 6.0.3 on Linux (no warnings); unit tests pass; sent events to a local Appsify server.
The AdAttributionKit calls were only type-checked against a stand-in for Apple's documented signatures, never built with Apple's framework.

## Still needed before production (needs a Mac with Xcode)
1. `swift test` in this folder.
2. Build for an iOS simulator and a real iPhone: `xcodebuild -scheme Appsify -destination 'generic/platform=iOS' build`
3. Add to a test app: consent, events, offline then online, app restart.
4. Check PrivacyInfo.xcprivacy against the app's App Store privacy answers.

## Test against a local server
    APPSIFY_E2E_URL=http://127.0.0.1:PORT APPSIFY_E2E_KEY=afdev_... swift test
`npm test` does this by itself when `swift` is installed.
