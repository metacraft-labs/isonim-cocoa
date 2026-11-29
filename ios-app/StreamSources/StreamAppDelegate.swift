import UIKit

// Stream variant of the IsoNim-Cocoa iOS app.
//
// This binary is a thin shell around `FrameStreamingViewController`:
//   * The controller hands its `view` to the Nim task app (or the
//     settings demo, see `ISONIM_DEMO`), the same task app the Branded
//     and NimNative schemes run.
//   * It spins up a TCP listener on port 8200 (also advertised over
//     Bonjour as `_isonim-stream._tcp.`) that the host-side launcher
//     binary connects to. Every CADisplayLink tick the controller
//     reads back the rendered pixels and emits one F-packet
//     (`'F' | u8 flags | u32 LE width | u32 LE height | u32 LE len |
//     RGBA8888`) per active client.

@main
class StreamAppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        let win = UIWindow(frame: UIScreen.main.bounds)
        let vc = FrameStreamingViewController()
        win.rootViewController = vc
        win.makeKeyAndVisible()
        window = win
        return true
    }
}
