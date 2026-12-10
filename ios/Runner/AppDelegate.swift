import Flutter
import UIKit
import ActivityKit
import TikTokBusinessSDK
import AppTrackingTransparency

// =============================================================================
// AppDelegate — يسجّل قناة com.uellow.liveactivity ليبدأ Flutter نشاطًا حيًّا
// (Live Activity) يُظهر حالة الطلب في شاشة القفل + Dynamic Island.
//
// النشاط الحيّ نفسه معلَن في Widget Extension منفصل
// (UellowLiveActivity/UellowLiveActivity.swift). نوع UellowOrderAttributes
// المشترك موجود في Runner/UellowOrderAttributes.swift (يُترجم في الهدفين).
// عند استقبال 'update' قبل وجود النشاط يطلب واحدًا؛ المكالمات التالية تحدّثه.
// ينتهي النشاط عند 'end' (أو بعد 8 ساعات حسب سياسة النظام).
//
// v2.2.206 — هجرة UIScene (iOS 27 / Xcode 27):
//   • AppDelegate صار يتبنّى FlutterImplicitEngineDelegate.
//   • تسجيل الإضافات وإنشاء القنوات انتقلا إلى didInitializeImplicitFlutterEngine
//     عبر engineBridge.applicationRegistrar.messenger() — بدل الوصول إلى
//     window?.rootViewController الذي يكرّاش تحت دورة حياة المشاهد.
//   • تهيئة TikTok وطلب ATT بقيا في didFinishLaunchingWithOptions (لا يحتاجان
//     محرّك Flutter ولا view controller).
// =============================================================================

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
    private var currentActivity: Any?
    // v2.2.48 — محفوظة ليستطيع مراقب التوكن النداء على Flutter.
    private var laChannel: FlutterMethodChannel?

    override func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        // TikTok Business SDK — مدير الأحداث (Apple App ID 6769010765،
        // TikTok App ID 7651728981667528722). LaunchApp/Install تُتتبَّع تلقائيًّا.
        // لا يحتاج محرّك Flutter، فيبقى هنا.
        if let ttConfig = TikTokConfig(appId: "6769010765", tiktokAppId: "7651728981667528722") {
            TikTokBusiness.initializeSdk(ttConfig)
        }

        // شفافية تتبّع التطبيقات (iOS 14+) — لازمة لإسناد IDFA.
        if #available(iOS 14, *) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                ATTrackingManager.requestTrackingAuthorization { _ in }
            }
        }
        return super.application(application, didFinishLaunchingWithOptions: launchOptions)
    }

    // يُستدعى عند إنشاء محرّك Flutter الضمني — المكان الصحيح تحت دورة حياة UIScene
    // لتسجيل الإضافات وإنشاء القنوات. نستخدم رسول المحرّك بدل الوصول إلى
    // window?.rootViewController (الذي يكون nil / يكرّاش في didFinishLaunching).
    func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
        GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

        let messenger = engineBridge.applicationRegistrar.messenger()

        // قناة النشاط الحيّ.
        let channel = FlutterMethodChannel(
            name: "com.uellow.liveactivity",
            binaryMessenger: messenger)
        channel.setMethodCallHandler { [weak self] (call, result) in
            guard let self = self else { return }
            self.handle(call: call, result: result)
        }
        self.laChannel = channel

        // جسر أحداث TikTok — نفس القناة/العقد كأندرويد.
        let ttChannel = FlutterMethodChannel(
            name: "uellow/tiktok",
            binaryMessenger: messenger)
        ttChannel.setMethodCallHandler { [weak self] (call, result) in
            self?.handleTikTok(call: call, result: result)
        }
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
                        // v2.2.48 — pushType:.token ليُصدر iOS توكن APNs لكل نشاط؛
                        // نمرّره للخادم ليدفع تحديثات بعيدة حتى والتطبيق مغلق.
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

    // v2.2.48 — راقب توكن دفع النشاط وأرسله إلى Flutter ليُسجَّل في الخادم.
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

    // =========================================================================
    // جسر TikTok Business SDK — يماثل عقد MainActivity في أندرويد
    // (القناة "uellow/tiktok"). كل النداءات أفضل-جهد؛ الفشل لا يظهر لـFlutter.
    // =========================================================================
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

    // TTEventName هو NS_TYPED_ENUM (بنية تغلّف String)؛ TikTokBaseEvent
    // يأخذ String عاديًّا، فنمرّر .rawValue للثابت.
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
