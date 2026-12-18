import SwiftUI
import UIKit

/// Home Screen quick actions are navigation only. They never submit an unlock intent.
@MainActor
final class DesktopShortcutRouter: ObservableObject {
    static let shared = DesktopShortcutRouter()

    enum Destination: Equatable {
        case home
        case config
        case door(String)
    }

    struct Request: Equatable {
        let id = UUID()
        let destination: Destination
    }

    @Published private(set) var pending: Request?
    private(set) var navigationOnly = false
    private(set) var activationID = UUID()

    private static let homeType = "com.example.baiyunkeys.navigation.home"
    private static let configType = "com.example.baiyunkeys.navigation.config"
    private static let doorType = "com.example.baiyunkeys.navigation.door"

    private init() {}

    /// The Home Screen may display up to four app-provided actions. Never show keys,
    /// MAC addresses, or names that could expose a person's physical location.
    func sync(doors: [DoorConfig], elderMode: Bool, automaticMode: Bool) {
        // Navigation shortcuts and automatic opening modes must not compete.
        guard !automaticMode else {
            UIApplication.shared.shortcutItems = []
            return
        }
        var items = [
            UIApplicationShortcutItem(type: Self.homeType, localizedTitle: "打开首页",
                                      localizedSubtitle: nil,
                                      icon: UIApplicationShortcutIcon(systemImageName: "house"),
                                      userInfo: nil)
        ]
        if !elderMode {
            items.append(UIApplicationShortcutItem(type: Self.configType, localizedTitle: "打开配置",
                                                   localizedSubtitle: nil,
                                                   icon: UIApplicationShortcutIcon(systemImageName: "slider.horizontal.3"),
                                                   userInfo: nil))
        }
        for (index, door) in doors.prefix(max(0, 4 - items.count)).enumerated() {
            items.append(UIApplicationShortcutItem(type: Self.doorType, localizedTitle: "打开门禁 \(index + 1)",
                                                   localizedSubtitle: "进入首页后手动操作",
                                                   icon: UIApplicationShortcutIcon(systemImageName: "rectangle.portrait"),
                                                   userInfo: ["doorID": door.id as NSString]))
        }
        UIApplication.shared.shortcutItems = items
    }

    @discardableResult
    func receive(_ item: UIApplicationShortcutItem) -> Bool {
        let destination: Destination
        switch item.type {
        case Self.homeType: destination = .home
        case Self.configType: destination = .config
        case Self.doorType:
            guard let doorID = item.userInfo?["doorID"] as? String, !doorID.isEmpty else { return false }
            destination = .door(doorID)
        default: return false
        }
        // Invalidate any delayed automatic action scheduled before the Quick Action callback.
        navigationOnly = true
        activationID = UUID()
        pending = Request(destination: destination)
        return true
    }

    func consume(_ id: UUID) {
        guard pending?.id == id else { return }
        pending = nil
    }

    func didEnterBackground() {
        pending = nil
        navigationOnly = false
        activationID = UUID()
    }

    func permitsAutomaticAction(_ id: UUID) -> Bool {
        !navigationOnly && activationID == id
    }
}

@MainActor
final class DesktopShortcutSceneDelegate: UIResponder, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        if let item = connectionOptions.shortcutItem {
            DesktopShortcutRouter.shared.receive(item)
        }
    }

    func windowScene(_ windowScene: UIWindowScene,
                     performActionFor shortcutItem: UIApplicationShortcutItem,
                     completionHandler: @escaping (Bool) -> Void) {
        completionHandler(DesktopShortcutRouter.shared.receive(shortcutItem))
    }
}

@MainActor
final class DesktopShortcutAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = DesktopShortcutSceneDelegate.self
        return configuration
    }
}
