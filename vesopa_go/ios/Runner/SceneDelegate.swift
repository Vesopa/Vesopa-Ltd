import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  // The Spotify app's answer to Vesopa Play goes to the one who asked
  // (SpotifySignIn.swift); every other link goes on to Flutter as before.
  override func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    let rest = URLContexts.filter { !(SpotifySignIn.shared?.handle($0.url) ?? false) }
    if !rest.isEmpty { super.scene(scene, openURLContexts: rest) }
  }
}
