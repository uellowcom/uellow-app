import Flutter
import UIKit
import ActivityKit
import TikTokBusinessSDK
import AppTrackingTransparency

// =============================================================================
// AppDelegate — registers the com.uellow.liveactivity + uellow/tiktok
// MethodChannels and boots the Flutter engine.
//
// v2.2.201 — UIScene lifecycle adoption (required by the iOS 26 SDK; apps that
// do not adopt it are killed at launch — EXC_BREAKPOINT in
// UIApplicationEvaluateRuntimeIssueForNoSceneLifecycleAdoption). Flutter 3.29.3
// has no FlutterSceneDelegate, so we use the robust pre-warmed-engine pattern:
//   - AppDelegate.didFinishLaunching runs a shared FlutterEngine, registers all
//     plugins on it, and wires the MethodChannels to the engine messenger
//     (the engine exists immediately — no window needed).
//   - SceneDelegate (below, same module) creates the UIWindow + a
//     FlutterViewController backed by that engine. No storyboard dependency
//     (UIMainStoryboardFile/UISceneStoryboardFile removed from Info.plist).
// =============================================================================

@main
@objc class AppDelegate: FlutterAppDelegate {
    private var currentActivity: Any?
    // v2.2.48 — kept so the token observer can call back into Flutter.
    private var laChannel: FlutterMethodChannel?
    // Shared pre-warmed engine the scene hosts a FlutterViewController on.
    lazy var flutterEngine = FlutterEngine(name: "uellow_main_engine")

    override func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        // Boot the engine + register plugins up-front (no window required).
        flutterEngine.run()
        GeneratedPluginRegistrant.register(with: flutterEngine)

        // TikTok Business SDK — Events Manager (Apple App ID 6769010765,
        // TikTok App ID 7651728981667528722). LaunchApp/Install are auto-tracked.
        if let ttConfig = TikTokConfig(appId: "6769010765", tiktokAppId: "7651728981667528722") {
            TikTokBusiness.initializeSdk(ttConfig)
        }

        // MethodChannels bind to the engine messenger (available immediately).
        let messenger = flutterEngine.binaryMessenger
        let channel = FlutterMethodChannel(
            name: "com.uellow.liveactivity", binaryMessenger: messenger)
        channel.setMethodCallHandler { [weak self] (call, result) in
            guard let self = self else { return }
            self.handle(call: call, result: result)
        }
        self.laChannel = channel

        let ttChannel = FlutterMethodChannel(
            name: "uellow/tiktok", binaryMessenger: messenger)
        ttChannel.setMethodCallHandler { [weak self] (call, result) in
            self?.handleTikTok(call: call, result: result)
        }

        // App Tracking Transparency prompt (iOS 14+) — needed for IDFA attribution.
        if #available(iOS 14, *) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                ATTrackingManager.requestTrackingAuthorization { _ in }
            }
        }

        return super.application(application, didFinishLaunchingWithOptions: launchOptions)
    }

    private func handle(call: FlutterMethodCall, result: @escaping FlutterResult) {
        if #available(iOS 16.1, *) {
            switch call.method {
            case "update":
                guard let args = call.arguments as? [String: Any],
                      let orderId = args["orderId"] as? Int,
                      let title = args["title"] as? String,
                      let body = args["body"] as? String,
                      let progress = args["progress"] as? Int else {
                    result(FlutterError(code: "BAD_ARGS", message: nil, details: nil))
                    return
                }
                let progressFraction = max(0.0, min(1.0, Double(progress) / 100.0))
                let state = UellowOrderAttributes.ContentState(
                    title: title, body: body, progress: progressFraction)

                if let activity = currentActivity as? Activity<UellowOrderAttributes> {
                    Task { await activity.update(using: state) }
                    result(true)
                } else {
                    do {
                        let attrs = UellowOrderAttributes(orderId: orderId)
                        let activity = try Activity<UellowOrderAttributes>.request(
                            attributes: attrs, contentState: state, pushType: .token)
                        currentActivity = activity
                        if #available(iOS 16.2, *) {
                            self.observeLiveActivityToken(activity, orderId: orderId)
                        }
                        result(true)
                    } catch {
                        result(FlutterError(code: "ACTIVITY_FAIL",
                                            message: error.localizedDescription, details: nil))
                    }
                }
            case "end":
                if let activity = currentActivity as? Activity<UellowOrderAttributes> {
                    Task { await activity.end(dismissalPolicy: .immediate) }
                    currentActivity = nil
                }
                result(true)
            default:
                result(FlutterMethodNotImplemented)
            }
        } else {
            result(FlutterError(code: "UNSUPPORTED",
                                message: "Live Activities require iOS 16.1+",
                                details: nil))
        }
    }

    @available(iOS 16.2, *)
    private func observeLiveActivityToken(
        _ activity: Activity<UellowOrderAttributes>, orderId: Int) {
        Task {
            for await tokenData in activity.pushTokenUpdates {
                let token = tokenData.map { String(format: "%02x", $0) }.joined()
                await MainActor.run {
                    self.laChannel?.invokeMethod(
                        "liveActivityToken",
                        arguments: ["orderId": orderId, "token": token])
                }
            }
        }
    }

    private func handleTikTok(call: FlutterMethodCall, result: @escaping FlutterResult) {
        let args = call.arguments as? [String: Any] ?? [:]
        switch call.method {
        case "identify":
            TikTokBusiness.identify(
                withExternalID: (args["externalId"] as? String) ?? "",
                externalUserName: args["externalUserName"] as? String,
                phoneNumber: args["phoneNumber"] as? String,
                email: args["email"] as? String)
            result(true)
        case "logout":
            TikTokBusiness.logout()
            result(true)
        case "trackSimple":
            let name = (args["event"] as? String) ?? ""
            TikTokBusiness.trackTTEvent(ttSimpleEvent(name))
            result(true)
        case "trackContent":
            trackTikTokContent(args)
            result(true)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private func ttSimpleEvent(_ key: String) -> TikTokBaseEvent {
        switch key {
        case "LAUNCH_APP":       return TikTokBaseEvent(eventName: TTEventName.launchAPP.rawValue)
        case "ADD_PAYMENT_INFO": return TikTokBaseEvent(eventName: TTEventName.addPaymentInfo.rawValue)
        case "REGISTRATION":     return TikTokBaseEvent(eventName: TTEventName.registration.rawValue)
        case "LOGIN":            return TikTokBaseEvent(eventName: TTEventName.login.rawValue)
        case "SEARCH":           return TikTokBaseEvent(eventName: TTEventName.search.rawValue)
        default:                 return TikTokBaseEvent(eventName: key)
        }
    }

    private func ttCurrency(_ code: String) -> TTCurrency? {
        switch code {
        case "KWD": return .KWD
        case "USD": return .USD
        case "SAR": return .SAR
        case "AED": return .AED
        case "BHD": return .BHD
        case "QAR": return .QAR
        case "OMR": return .OMR
        case "EUR": return .EUR
        case "GBP": return .GBP
        default: return nil
        }
    }

    private func trackTikTokContent(_ args: [String: Any]) {
        let type = (args["type"] as? String) ?? ""
        let event: TikTokContentsEvent
        switch type {
        case "AddToCart":      event = TikTokAddToCartEvent()
        case "ViewContent":    event = TikTokViewContentEvent()
        case "Checkout":       event = TikTokCheckoutEvent()
        case "Purchase":       event = TikTokPurchaseEvent()
        case "AddToWishlist":  event = TikTokAddToWishlistEvent()
        default: return
        }
        if let cid = args["contentId"] as? String { event.setContentId(cid) }
        if let ct = args["contentType"] as? String { event.setContentType(ct) }
        if let desc = args["description"] as? String { event.setDescription(desc) }
        if let cur = args["currency"] as? String, let ttc = ttCurrency(cur) {
            event.setCurrency(ttc)
        }
        if let val = args["value"] as? NSNumber { event.setValue(val.stringValue) }

        let content = TikTokContentParams()
        if let p = args["price"] as? NSNumber { content.price = p }
        if let q = args["quantity"] as? NSNumber { content.quantity = q.intValue }
        if let b = args["brand"] as? String { content.brand = b }
        if let n = args["contentName"] as? String { content.contentName = n }
        event.setContents([content])

        TikTokBusiness.trackTTEvent(event)
    }
}

// =============================================================================
// SceneDelegate — UIScene lifecycle (required by the iOS 26 SDK). Creates the
// window and a FlutterViewController backed by AppDelegate.flutterEngine. Kept
// in this file so no project.pbxproj change is needed (referenced by name via
// $(PRODUCT_MODULE_NAME).SceneDelegate in Info.plist).
// =============================================================================
class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let appDelegate = UIApplication.shared.delegate as? AppDelegate

        let flutterVC: FlutterViewController
        if let engine = appDelegate?.flutterEngine {
            flutterVC = FlutterViewController(engine: engine, nibName: nil, bundle: nil)
        } else {
            flutterVC = FlutterViewController(project: nil, nibName: nil, bundle: nil)
        }

        let win = UIWindow(windowScene: windowScene)
        win.rootViewController = flutterVC
        self.window = win
        appDelegate?.window = win
        win.makeKeyAndVisible()

        if let url = connectionOptions.urlContexts.first?.url {
            _ = appDelegate?.application(UIApplication.shared, open: url, options: [:])
        }
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        guard let appDelegate = UIApplication.shared.delegate as? AppDelegate else { return }
        for context in URLContexts {
            _ = appDelegate.application(UIApplication.shared, open: context.url, options: [:])
        }
    }
}
