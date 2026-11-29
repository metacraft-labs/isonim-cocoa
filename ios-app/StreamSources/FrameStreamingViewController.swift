import UIKit

// C-ABI entry points implemented in Nim, all in one library,
// libstream_nim_ios.a (`ios-app/stream_nim.nim`, built by
// `build-nim-ios-stream.sh`), so the app holds one Nim runtime. Only one
// demo is started per launch, chosen by the `ISONIM_DEMO` environment
// variable (default `task`).
//
// - `isonim_task_start`     → the task app (its ViewModel over a task
//                             store).
// - `isonim_settings_start` → the settings demo (the SettingsVM over the
//                             demo catalog).
//
// Each `*_start` has a `*_stop` that disposes of what it built: the View's
// reactive root, the ViewModel and the run-loop pump, and removes the
// rendered views from the host view. A stop with nothing mounted does
// nothing. A `*_start` replaces its own previous mount, but not the other
// demo's, so the controller stops the demo it started before it starts the
// other one, and when it goes away (see `NimDemo`).
@_silgen_name("isonim_task_start")
private func isonim_task_start(_ rootView: UnsafeMutableRawPointer,
                               _ width: Double, _ height: Double,
                               _ saTop: Double, _ saBottom: Double)
@_silgen_name("isonim_task_stop")
private func isonim_task_stop()
@_silgen_name("isonim_settings_start")
private func isonim_settings_start(_ rootView: UnsafeMutableRawPointer,
                                   _ width: Double, _ height: Double,
                                   _ saTop: Double, _ saBottom: Double)
@_silgen_name("isonim_settings_stop")
private func isonim_settings_stop()

/// The demos the Stream library holds, each with its pair of entry points.
private enum NimDemo {
    case task
    case settings

    /// The demo the `ISONIM_DEMO` environment variable names: `settings`
    /// selects the settings demo; anything else, or unset, the task app.
    static var selected: NimDemo {
        ProcessInfo.processInfo.environment["ISONIM_DEMO"] == "settings"
            ? .settings : .task
    }

    /// Mount the demo into `rootView` with the view's logical size and
    /// safe-area insets. Replaces a previous mount of the same demo.
    func start(_ rootView: UnsafeMutableRawPointer, size: CGSize,
               insets: UIEdgeInsets) {
        switch self {
        case .task:
            isonim_task_start(rootView, Double(size.width), Double(size.height),
                              Double(insets.top), Double(insets.bottom))
        case .settings:
            isonim_settings_start(rootView,
                                  Double(size.width), Double(size.height),
                                  Double(insets.top), Double(insets.bottom))
        }
    }

    /// Dispose of the demo's mount; does nothing when it has none.
    func stop() {
        switch self {
        case .task: isonim_task_stop()
        case .settings: isonim_settings_stop()
        }
    }
}

/// Hosts the Nim-rendered UI **and** drives the frame-readback
/// loop. Pixels are pulled with `UIGraphicsImageRenderer` once per
/// `CADisplayLink` tick (rate-limited to ~12-15 fps to stay under the
/// "12-15 fps" envelope quoted in the spec for IsoNim's pbIos backend)
/// and pushed to the singleton `FrameStreamServer`. The server applies
/// back-pressure: if no client is connected, the readback is skipped.
final class FrameStreamingViewController: UIViewController {

    // Throttle: target ~12 fps. iPhone 14 runs the display link at 60 Hz,
    // so we sample every 5th tick (60 / 5 = 12 fps). The exact rate is
    // observed and reported via Bonjour TXT; the host launcher's display
    // budget is the real ceiling.
    private static let displayLinkDivisor: Int = 5

    private var displayLink: CADisplayLink?
    private var tickCount: Int = 0

    // Captured the first time we receive a non-empty `view.bounds` so
    // readback dimensions stay stable for the WS lifetime; the host
    // launcher caches them per session.
    private var captureSize: CGSize = .zero
    private var captureScale: CGFloat = 1.0

    // Re-use the format/renderer pair across ticks: `UIGraphicsImageRenderer`
    // is cheap to keep alive and skips per-frame autorelease bookkeeping.
    private var renderer: UIGraphicsImageRenderer?

    // The safe-area insets the Nim app was mounted with; nil until it is.
    private var mountedInsets: UIEdgeInsets?

    // The demo this controller started, so it can stop that one (and only
    // that one) on a switch and on teardown; nil while none is mounted.
    private var mountedDemo: NimDemo?

    override func viewDidLoad() {
        super.viewDidLoad()
        // The demos' screen background (both paint #0F0F17), so the
        // safe-area margins outside the Nim root match it.
        view.backgroundColor = UIColor(red: 0x0F/255.0, green: 0x0F/255.0,
                                       blue: 0x17/255.0, alpha: 1)

        // Keep the screen awake while the Stream app is foregrounded. iOS
        // would otherwise dim → lock → background the app, which both
        // tears down the NWListener (host TCP connect refused) AND pauses
        // the CADisplayLink (no frames even if reconnected). With the
        // idle timer disabled the device stays awake until the user
        // switches apps or presses the side button explicitly — making
        // "tap the IsoNim Stream icon once" enough to keep the host
        // screenshot tool's pipeline reliable for the rest of the
        // session.
        UIApplication.shared.isIdleTimerDisabled = true

        // The Nim app is mounted from `viewDidLayoutSubviews`, not here:
        // in `viewDidLoad` the view is not in a window yet, so its
        // `safeAreaInsets` are still zero and the app would draw under the
        // status bar and the Dynamic Island.
        // https://developer.apple.com/documentation/uikit/uiview/safeareainsets
    }

    /// Hand the view to Nim with its current bounds and safe-area insets.
    /// Which demo we start depends on the `ISONIM_DEMO` env var the
    /// screenshot tool injects via `xcrun devicectl process launch
    /// --environment-variables` (see `NimDemo.selected`):
    ///
    ///   - `settings` → seeded SettingsVM demo
    ///   - anything else, or unset → the task app
    ///
    /// We stick to a single bundle id (Personal Team caps the dev account
    /// at 3 active provisioned apps) and route inside the VC instead of
    /// shipping separate Stream variants. Called again, a demo's start
    /// replaces its own previous mount; a different demo than the mounted
    /// one is started only after the mounted one is stopped, so the
    /// previous View's effects never keep observing a disposed ViewModel.
    private func mountNimApp() {
        let bounds = view.bounds
        let insets = view.safeAreaInsets
        // Recorded first: the entries force a layout pass on the view,
        // which re-enters `viewDidLayoutSubviews`; it must see the app as
        // mounted already, or it would mount it again, recursively.
        mountedInsets = insets
        let demo = NimDemo.selected
        if let previous = mountedDemo, previous != demo {
            previous.stop()
        }
        mountedDemo = demo
        let ptr = Unmanaged.passUnretained(view).toOpaque()
        demo.start(ptr, size: bounds.size, insets: insets)
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        // The insets changed after the app was mounted (the status bar
        // appeared or hid): mount it again in the new safe area. The
        // entries take their metrics once, so this starts the demo over.
        if let used = mountedInsets, used != view.safeAreaInsets,
           view.window != nil {
            mountNimApp()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // The first layout in a window: bounds and safe-area insets are
        // final, so mount the Nim app, then start streaming, so the first
        // frame the host sees is the laid-out app.
        if mountedInsets == nil, view.window != nil, view.bounds.size != .zero {
            mountNimApp()
            FrameStreamServer.shared.start(port: 8200)
            let link = CADisplayLink(target: self, selector: #selector(tick))
            link.preferredFramesPerSecond = 60   // run at native, throttle in tick
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
        // The first time the OS gives us a real bounds, lock the
        // readback dimensions. We never re-resize during a session — the
        // host launcher only knows how to decode F-packets with the
        // dimensions in the header it first saw, but resize support
        // would arrive via M-packets in a later milestone.
        if captureSize == .zero, view.bounds.size != .zero {
            captureSize = view.bounds.size
            captureScale = view.window?.screen.scale ?? UIScreen.main.scale
            let format = UIGraphicsImageRendererFormat.preferred()
            format.scale = captureScale
            format.opaque = true
            format.preferredRange = .standard      // sRGB, no HDR
            renderer = UIGraphicsImageRenderer(size: captureSize, format: format)
        }
    }

    deinit {
        displayLink?.invalidate()
        // Dispose of the Nim app while the host view it renders into is
        // still alive (the controller releases its view after `deinit`).
        // The Nim side keeps the mount, and the run-loop pump that turns its
        // event loop, until it is stopped; nothing else ends it.
        mountedDemo?.stop()
        // Hygiene: re-enable the idle timer when the VC tears down.
        // FrameStreamingViewController is the singleton root in the
        // Stream scheme so this normally never fires, but pairing the
        // disable in `viewDidLoad` with a matching enable here keeps the
        // app well-behaved if the VC ever gets re-mounted (e.g. for a
        // future "settings" screen swap).
        UIApplication.shared.isIdleTimerDisabled = false
    }

    @objc private func tick() {
        tickCount &+= 1
        if tickCount % Self.displayLinkDivisor != 0 { return }
        guard FrameStreamServer.shared.hasActiveClients else { return }
        guard let renderer else { return }

        // `drawHierarchy(in:afterScreenUpdates:)` is the documented path
        // for off-screen capture of a UIView tree that contains UIKit
        // controls (UILabel/UIButton — both used by the Nim renderer).
        // We pass `false` to skip the extra layout pass; the display
        // link guarantees us a fresh frame already.
        let image = renderer.image { ctx in
            view.drawHierarchy(in: CGRect(origin: .zero, size: captureSize),
                               afterScreenUpdates: false)
        }
        guard let cg = image.cgImage else { return }
        let pixelW = cg.width
        let pixelH = cg.height

        // Pull RGBA8888 non-premultiplied bytes via CoreGraphics. The
        // F-packet protocol mandates non-premultiplied sRGB.
        let bytesPerRow = pixelW * 4
        let total = bytesPerRow * pixelH
        var buffer = Data(count: total)
        let cs = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo: UInt32 =
            CGImageAlphaInfo.noneSkipLast.rawValue |
            CGBitmapInfo.byteOrder32Big.rawValue
        let ok: Bool = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let base = raw.baseAddress,
                  let cgctx = CGContext(data: base,
                                        width: pixelW,
                                        height: pixelH,
                                        bitsPerComponent: 8,
                                        bytesPerRow: bytesPerRow,
                                        space: cs,
                                        bitmapInfo: bitmapInfo)
            else { return false }
            cgctx.draw(cg, in: CGRect(x: 0, y: 0, width: pixelW, height: pixelH))
            return true
        }
        guard ok else { return }
        // CGContext above produced RGBX (alpha skipped). Patch the alpha
        // byte to 0xFF so the wire bytes are "RGBA8888, non-premultiplied"
        // exactly as the host launcher expects.
        buffer.withUnsafeMutableBytes { raw in
            guard let p = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            var i = 3
            while i < total {
                p[i] = 0xFF
                i += 4
            }
        }

        let packet = FrameStreamServer.encodeFramePacket(
            width: UInt32(pixelW), height: UInt32(pixelH), payload: buffer)
        FrameStreamServer.shared.broadcast(packet)
    }
}
