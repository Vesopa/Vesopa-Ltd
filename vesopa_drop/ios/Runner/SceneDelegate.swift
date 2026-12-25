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
      if #available(iOS 26.0, *), let window { UnderWindowControls(of: window) }
      if let response = connectionOptions.notificationResponse { PushBridge.shared.tapped(response) }
      PushBridge.shared.opened(connectionOptions.urlContexts)
    }
  }

  /// From iPadOS 26 a window has close, minimise and arrange buttons in its top
  /// left corner, just where the pages have Back and Close. This style puts them
  /// above the app and in its safe area, as for an app older than them.
  @available(iOS 26.0, *)
  override func preferredWindowingControlStyle(for windowScene: UIWindowScene) -> UIWindowScene.WindowingControlStyle {
    .minimal
  }

  /// The live card tapped while the app is running.
  override func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    super.scene(scene, openURLContexts: URLContexts)
    MainActor.assumeIsolated { PushBridge.shared.opened(URLContexts) }
  }
}

/// Keeps the pages clear of the window's own buttons (above) wherever those reach
/// further down than the safe area. Flutter does not know of them
/// (flutter/flutter#170461), but the top of the safe area is the top padding of
/// every page, so that is what is moved.
///
/// It lies behind the app, not in it: measured there, the room it makes would
/// count as taken.
@available(iOS 26.0, *)
final class UnderWindowControls: UIView {
  /// As high as the part of the window that is taken.
  private let taken = UIView()

  @discardableResult
  init(of window: UIWindow) {
    super.init(frame: window.bounds)
    autoresizingMask = [.flexibleWidth, .flexibleHeight]
    isUserInteractionEnabled = false
    taken.translatesAutoresizingMaskIntoConstraints = false
    addSubview(taken)
    window.insertSubview(self, at: 0)
    // Tied to iPadOS's own guide, so that this view is laid out again whenever
    // the buttons come, go or move.
    NSLayoutConstraint.activate([
      taken.topAnchor.constraint(equalTo: topAnchor),
      taken.bottomAnchor.constraint(equalTo: layoutGuide(for: .safeArea(cornerAdaptation: .vertical)).topAnchor),
      taken.leadingAnchor.constraint(equalTo: leadingAnchor),
      taken.widthAnchor.constraint(equalToConstant: 1),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("made in code only") }

  override func safeAreaInsetsDidChange() {
    super.safeAreaInsetsDidChange()
    setNeedsLayout()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    guard let window, let pages = window.rootViewController else { return }
    // A window that fills the screen has no buttons in it, nor has an iPhone.
    // Asked for itself, because iPadOS has been seen to go on answering for the
    // buttons after the window was made full screen.
    let full = window.bounds.size == window.windowScene?.screen.bounds.size
    let more = full ? 0 : max(0, taken.frame.height - safeAreaInsets.top)
    if pages.additionalSafeAreaInsets.top != more { pages.additionalSafeAreaInsets.top = more }
  }
}
