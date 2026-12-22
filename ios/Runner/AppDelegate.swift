import BackgroundTasks
import Flutter
import SwiftUI
import UIKit
import WidgetKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
    private let store = CardStore()
    private var channel: FlutterMethodChannel?
    private let dailyID = Bundle.main.bundleIdentifier! + ".daily"

    override func application(_ application: UIApplication,
                              didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: dailyID, using: .main) { [weak self] task in
            let refresh = Task { @MainActor in
                self?.scheduleDailyRefresh()
                let card = try? await Refresh().run()
                WidgetCenter.shared.reloadAllTimelines()
                self?.channel?.invokeMethod("changed", arguments: nil)
                task.setTaskCompleted(success: card?.pass.valid() == true)
            }
            task.expirationHandler = { refresh.cancel() }
        }
        scheduleDailyRefresh()
        return super.application(application, didFinishLaunchingWithOptions: options)
    }

    // WidgetKit maintains its own timeline even if Background App Refresh is disabled.
    private func scheduleDailyRefresh() {
        guard let card = try? store.read(), !card.needsSignIn else { return }
        let request = BGAppRefreshTaskRequest(identifier: dailyID)
        request.earliestBeginDate = HongKong.midnight(after: Date()).addingTimeInterval(60)
        try? BGTaskScheduler.shared.submit(request)
    }

    func didInitializeImplicitFlutterEngine(_ bridge: FlutterImplicitEngineBridge) {
        GeneratedPluginRegistrant.register(with: bridge.pluginRegistry)
        let channel = FlutterMethodChannel(name: "alumni/card", binaryMessenger: bridge.applicationRegistrar.messenger())
        self.channel = channel
        channel.setMethodCallHandler { [weak self] call, result in
            Task { @MainActor in
                guard let self else { return }
                do {
                    try await self.handle(call, result: result)
                } catch CardError.keychain {
                    result(FlutterError(code: "keychain", message: "Couldn’t access Keychain. Unlock this phone and retry.", details: nil))
                } catch CardError.changed {
                    result(FlutterError(code: "changed", message: "Your card changed. Try again.", details: nil))
                } catch {
                    result(FlutterError(code: "unavailable", message: "Couldn’t refresh. Check your connection and retry.", details: nil))
                }
            }
        }
    }

    @MainActor
    private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) async throws {
        let args = call.arguments as? [String: Any]
        switch call.method {
        case "state":
            let card = try store.read()
            var state: [String: Any] = [
                "paired": card != nil, "saved": card?.login != nil,
                "verify": card?.needsSignIn == true, "running": card?.refreshing == true
            ]
            if let pass = card?.pass, pass.valid() {
                state["date"] = pass.accessDate
                state["code"] = pass.qrCode
            }
            result(state)
            return
        case "connect":
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            guard let root = scenes.first(where: { $0.activationState == .foregroundActive })?.keyWindow?.rootViewController,
                  root.presentedViewController == nil else { throw CardError.unavailable }
            let enrollment = Enrollment { [weak self] in
                self?.scheduleDailyRefresh()
                WidgetCenter.shared.reloadAllTimelines()
                self?.channel?.invokeMethod("changed", arguments: nil)
            }
            root.present(UIHostingController(rootView: enrollment), animated: true)
            result(nil)
            return
        case "login":
            guard let original = try store.read() else { throw CardError.changed }
            var card = original
            if let netID = args?["username"] as? String, let password = args?["password"] as? String {
                card.login = NetLogin(netID: netID, password: password)
                card.needsSignIn = false
            } else {
                card.login = nil
            }
            card.busyUntil = nil
            try store.write(card, replacing: original)
            if card.login != nil && (original.needsSignIn || !card.pass.valid()) {
                _ = try await Refresh().run(force: true)
            }
        case "refresh":
            _ = try await Refresh().run(force: args?["force"] as? Bool ?? false)
        case "disconnect":
            try store.disconnect()
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: dailyID)
        default:
            result(FlutterMethodNotImplemented)
            return
        }
        scheduleDailyRefresh()
        WidgetCenter.shared.reloadAllTimelines()
        result(nil)
    }
}
