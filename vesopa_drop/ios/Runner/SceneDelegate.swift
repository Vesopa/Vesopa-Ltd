import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  /// Launched, perhaps by a tap on a notification or on an order's live card:
  /// an app with scenes finds both here, not in the app delegate.
  override func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    MainActor.assumeIsolated {
      // iPad windows resize freely, down to the narrowest the pages are drawn
      // for (Slide Over). No largest size.
      (scene as? UIWindowScene)?.sizeRestrictions?.minimumSize = CGSize(width: 320, height: 480)
      if let response = connectionOptions.notificationResponse { PushBridge.shared.tapped(response) }
      PushBridge.shared.opened(connectionOptions.urlContexts)
    }
  }

  /// The live card tapped while the app is running.
  override func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    super.scene(scene, openURLContexts: URLContexts)
    MainActor.assumeIsolated { PushBridge.shared.opened(URLContexts) }
  }
}
