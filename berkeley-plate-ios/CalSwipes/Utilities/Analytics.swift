import Foundation
#if canImport(PostHog)
import PostHog
#endif

/// Thin wrapper around PostHog so the rest of the app never imports the SDK directly.
///
/// - Builds and runs fine even before the PostHog Swift package is added to the
///   Xcode project (`#if canImport(PostHog)`): every call is then a no-op.
/// - No names, emails, weights or meal contents are sent. Only anonymous usage events.
/// - Debug builds don't send anything, so testing in the simulator doesn't pollute the data.
enum Analytics {
    /// PostHog project API key (the public "phc_…" key — safe to ship in the app).
    /// Leave empty to disable analytics entirely.
    static let apiKey = "phc_vf58mD7FMQSnzRfvSTsRZXZRLagmnDGyEFKb9dgNByiw"
    static let host = "https://us.i.posthog.com"

    private static var isEnabled: Bool {
        #if DEBUG
        return false
        #else
        return apiKey.hasPrefix("phc_")
        #endif
    }

    static func configure() {
        #if canImport(PostHog)
        guard isEnabled else { return }
        let config = PostHogConfig(apiKey: apiKey, host: host)
        // Sends "Application Installed / Opened / Backgrounded" automatically —
        // that's what retention and daily-active-user charts are built on.
        config.captureApplicationLifecycleEvents = true
        config.captureScreenViews = false   // SwiftUI screens are tracked manually below
        PostHogSDK.shared.setup(config)
        #endif
    }

    static func track(_ event: String, _ properties: [String: Any] = [:]) {
        #if canImport(PostHog)
        guard isEnabled else { return }
        PostHogSDK.shared.capture(event, properties: properties)
        #endif
    }
}
