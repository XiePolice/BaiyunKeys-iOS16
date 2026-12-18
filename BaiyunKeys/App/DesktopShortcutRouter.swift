import SwiftUI
import UIKit

/// Home Screen actions use the existing authenticated foreground unlock flow.
@MainActor
final class DesktopShortcutRouter: ObservableObject {
    static let shared = DesktopShortcutRouter()

    enum Destination: Equatable {
        case home
        case config
        case door(String) // legacy Build 57 navigation-only item
        case unlockDoor(String)
    }

    struct Request: Equatable {
        let id = UUID()
        let destination: Destination
    }

    @Published private(set) var pending: Request?
    private(set) var explicitShortcutActive = false
    private(set) var activationID = UUID()

    private static let homeType = "com.example.baiyunkeys.navigation.home"
    private static let configType = "com.example.baiyunkeys.navigation.config"
    private static let doorType = "com.example.baiyunkeys.navigation.door"
    private static let unlockDoorType = "com.example.baiyunkeys.shortcut.unlock"

    private init() {}

    /// Match upstream: show up to four usable configured doors, regardless of automatic mode.
    func sync(doors: [DoorConfig]) {
        UIApplication.shared.shortcutItems = doors.filter(\.isUsable).prefix(4).map { door in
            UIApplicationShortcutItem(type: Self.unlockDoorType, localizedTitle: door.displayName,
                                      localizedSubtitle: "开锁",
                                      icon: UIApplicationShortcutIcon(type: .favorite),
                                      userInfo: ["doorID": door.id as NSString])
        }
    }

    @discardableResult
    func receive(_ item: UIApplicationShortcutItem) -> Bool {
        let destination: Destination
        switch item.type {
        case Self.homeType: destination = .home
        case Self.configType: destination = .config
        case Self.unlockDoorType:
            guard let doorID = item.userInfo?["doorID"] as? String, !doorID.isEmpty else {
                explicitShortcutActive = true
                activationID = UUID()
                pending = nil
                return false
            }
            destination = .unlockDoor(doorID)
        case Self.doorType:
            guard let doorID = item.userInfo?["doorID"] as? String, !doorID.isEmpty else { return false }
            destination = .door(doorID)
        default: return false
        }
        // Cold start may deliver the same item through both delegate callbacks.
        if pending?.destination == destination { return true }
        // Invalidate any delayed automatic action scheduled before the Quick Action callback.
        explicitShortcutActive = true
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
        explicitShortcutActive = false
        activationID = UUID()
    }

    func permitsAutomaticAction(_ id: UUID) -> Bool {
        !explicitShortcutActive && activationID == id
    }
}

@MainActor
final class DesktopShortcutSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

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
        // Capture the cold-start action before SwiftUI builds its RootView.
        if let item = options.shortcutItem {
            DesktopShortcutRouter.shared.receive(item)
        }
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = DesktopShortcutSceneDelegate.self
        return configuration
    }

    // Fallback for a non-scene delivery; the scene delegate remains the primary path.
    func application(_ application: UIApplication,
                     performActionFor shortcutItem: UIApplicationShortcutItem,
                     completionHandler: @escaping (Bool) -> Void) {
        completionHandler(DesktopShortcutRouter.shared.receive(shortcutItem))
    }
}
