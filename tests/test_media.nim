## Tests for Web, Media & Maps (M13).
## WKWebView, AVPlayer, MKMapView.

import std/strutils
import unittest
import isonim_cocoa/objc_runtime
import isonim_cocoa/foundation
import isonim_cocoa/appkit/views
import isonim_cocoa/appkit/media
import isonim_cocoa/renderer
import isonim_cocoa/testing/main_run_loop

# ===========================================================================
# WKWebView
# ===========================================================================

suite "WKWebView - create":
  setup:
    resetTree()

  test "create WKWebView, verify non-nil and class":
    let wv = newWKWebView(300, 300)
    check not wv.isNil
    let c = object_getClass(wv)
    let name = $class_getName(c)
    check name.contains("WKWebView")
    release(wv)

suite "WKWebView - load HTML":
  setup:
    resetTree()

  test "loadHTMLString starts a navigation to about:blank":
    # `isLoading` and `URL` are KVO-observable WKWebView properties
    # (https://developer.apple.com/documentation/webkit/wkwebview/isloading,
    # https://developer.apple.com/documentation/webkit/wkwebview/url).
    # WebKit reports a navigation as loading, and reports its URL, from the
    # moment the API call is made: `PageLoadState::isLoading` and
    # `PageLoadState::activeURL` both answer from the pending API request
    # before the web content process has done anything
    # (https://github.com/WebKit/WebKit/blob/main/Source/WebKit/UIProcess/PageLoadState.cpp).
    # So both are asserted synchronously, before the run loop is pumped:
    # once it runs, the web content process may finish (or fail) the load at
    # any time, and the observable state stops being deterministic.
    let wv = newWKWebView(300, 300)
    # A fresh web view has no navigation: not loading, no URL.
    check webViewIsLoading(wv) == false
    check webViewURL(wv) == ""
    webViewLoadHTML(wv, "<html><body><p>Hello</p></body></html>")
    # With a nil base URL, `loadHTMLString:baseURL:` navigates to
    # about:blank (https://developer.apple.com/documentation/webkit/wkwebview/loadhtmlstring(_:baseurl:)).
    check webViewIsLoading(wv) == true
    check webViewURL(wv) == "about:blank"
    pumpRunLoop(50)
    release(wv)

suite "WKWebView - load URL and navigation":
  setup:
    resetTree()

  test "loadURL starts a navigation; navigation methods do not crash":
    let wv = newWKWebView(300, 300)
    check webViewIsLoading(wv) == false
    webViewLoadURL(wv, "https://example.com")
    # As in the loadHTMLString test above, `loadRequest:` makes the request
    # pending synchronously, so the web view reports it as loading and
    # reports its (normalised) URL before any network or web-process work.
    # Checked before pumping, so the result does not depend on whether the
    # host can reach the network.
    check webViewIsLoading(wv) == true
    check webViewURL(wv) == "https://example.com/"
    pumpRunLoop(20)
    # Navigation methods should not crash on empty/loading web view
    webViewGoBack(wv)
    webViewGoForward(wv)
    webViewReload(wv)
    # Verify the web view is still valid after navigation calls
    check not wv.isNil
    release(wv)

suite "WKWebView - JS evaluation":
  setup:
    resetTree()

  # WebKit delivers the outcome of `evaluateJavaScript:` only through its
  # completion handler, on the main thread, so each case turns the main run
  # loop until the callback has run, for at most 5 s. The page is loaded
  # first; a script evaluated before then still runs once it has loaded.
  proc evalAndWait(wv: Id; js: string): tuple[fired: bool; result, error: string;
                                              calls: int] =
    var r: tuple[fired: bool; result, error: string; calls: int]
    webViewEvalJS(wv, js, proc(result: string; error: string) =
      r.fired = true
      inc r.calls
      r.result = result
      r.error = error
    )
    # Not during the call: the handler runs from the run loop.
    check not r.fired
    discard runMainLoopFor(5.0, proc(): bool = r.fired)
    # Exactly once: turn the loop a little longer and count again.
    discard runMainLoopFor(0.1)
    r

  test "evaluateJavaScript calls back with the result":
    let wv = newWKWebView(300, 300)
    webViewLoadHTML(wv, "<html><body>test</body></html>")
    let r = evalAndWait(wv, "1 + 2")
    check r.fired
    check r.calls == 1
    check r.result == "3"
    check r.error == ""
    release(wv)

  test "evaluateJavaScript returns strings, null and JSON as text":
    let wv = newWKWebView(300, 300)
    webViewLoadHTML(wv, "<html><body>test</body></html>")
    let s = evalAndWait(wv, "'a' + 'b'")
    check s.result == "ab"
    check s.error == ""
    let n = evalAndWait(wv, "null")
    check n.result == "null"
    check n.error == ""
    let a = evalAndWait(wv, "[1, 'x']")
    check a.result == """[1,"x"]"""
    check a.error == ""
    let t = evalAndWait(wv, "document.body.textContent")
    check t.result == "test"
    release(wv)

  test "evaluateJavaScript reports a thrown error":
    let wv = newWKWebView(300, 300)
    webViewLoadHTML(wv, "<html><body>test</body></html>")
    let r = evalAndWait(wv, "throw new Error('boom')")
    check r.fired
    check r.calls == 1
    check r.result == ""
    check r.error.len > 0
    release(wv)

  test "evaluateJavaScript without a callback still runs the script":
    let wv = newWKWebView(300, 300)
    webViewLoadHTML(wv, "<html><body>test</body></html>")
    webViewEvalJS(wv, "document.title = 'set without callback'")
    let r = evalAndWait(wv, "document.title")
    check r.result == "set without callback"
    release(wv)

# ===========================================================================
# AVPlayer
# ===========================================================================

suite "AVPlayer - create":
  setup:
    resetTree()

  test "create AVPlayer, verify non-nil":
    let p = newAVPlayer()
    check not p.isNil
    let c = object_getClass(p)
    let name = $class_getName(c)
    check name.contains("AVPlayer")
    release(p)

suite "AVPlayer - state machine":
  setup:
    resetTree()

  test "initial rate is zero, play/pause callable":
    let p = newAVPlayer()
    # Without a media item, rate should be 0
    let initialRate = avPlayerRate(p)
    check abs(initialRate - 0.0) < 0.001
    # play() and pause() should not crash without a valid media item
    avPlayerPlay(p)
    # play() is documented as equivalent to setting `rate` to `defaultRate`,
    # which is 1.0 unless changed
    # (https://developer.apple.com/documentation/avfoundation/avplayer/play(),
    # https://developer.apple.com/documentation/avfoundation/avplayer/defaultrate).
    # The setter is synchronous, so this holds with no item loaded.
    let rateAfterPlay = avPlayerRate(p)
    check abs(rateAfterPlay - 1.0) < 0.001
    avPlayerPause(p)
    # After pause(), rate should return to 0
    let rateAfterPause = avPlayerRate(p)
    check abs(rateAfterPause - 0.0) < 0.001
    release(p)

suite "AVPlayer - muted and attributes":
  setup:
    resetTree()

  test "setMuted and isMuted round-trip":
    let p = newAVPlayer()
    check avPlayerIsMuted(p) == false
    avPlayerSetMuted(p, true)
    check avPlayerIsMuted(p) == true
    avPlayerSetMuted(p, false)
    check avPlayerIsMuted(p) == false
    release(p)

  test "actionAtItemEnd defaults to pause":
    let p = newAVPlayer()
    # An AVPlayer pauses at the end of an item by default
    # (AVPlayerActionAtItemEndPause == 1); only AVQueuePlayer defaults to
    # advance (https://developer.apple.com/documentation/avfoundation/avplayer/actionatitemend).
    check avPlayerActionAtItemEnd(p) == 1
    release(p)

  test "actionAtItemEnd setter with none mode":
    let p = newAVPlayer()
    # AVPlayerActionAtItemEndNone (2) is valid for AVPlayer (advance is not)
    # and differs from the default, so the read-back proves the setter ran.
    avPlayerSetActionAtItemEnd(p, 2)
    check avPlayerActionAtItemEnd(p) == 2
    release(p)

suite "AVPlayer - renderer integration":
  setup:
    resetTree()

  test "setAttribute muted true via renderer":
    let r = CocoaRenderer()
    let elem = r.createElement("video")
    r.setAttribute(elem, "muted", "true")
    check avPlayerIsMuted(Id(elem)) == true

# ===========================================================================
# MKMapView
# ===========================================================================

suite "MKMapView - create":
  setup:
    resetTree()

  test "create MKMapView, verify non-nil and default mapType":
    let mv = newMKMapView()
    check not mv.isNil
    check mapViewMapType(mv) == 0
    release(mv)

suite "MKMapView - set region":
  setup:
    resetTree()

  test "set center lat/lon and read back":
    let mv = newMKMapView()
    mapViewSetCenter(mv, 37.7749, -122.4194)
    let lat = mapViewCenterLat(mv)
    let lon = mapViewCenterLon(mv)
    check abs(lat - 37.7749) < 0.01
    check abs(lon - (-122.4194)) < 0.01
    release(mv)

suite "MKMapView - annotations":
  setup:
    resetTree()

  test "add annotation and remove all":
    let mv = newMKMapView()
    let initialCount = mapViewAnnotationCount(mv)
    mapViewAddAnnotation(mv, 37.7749, -122.4194, "San Francisco")
    check mapViewAnnotationCount(mv) == initialCount + 1
    mapViewRemoveAllAnnotations(mv)
    check mapViewAnnotationCount(mv) == 0
    release(mv)

suite "MKMapView - map type":
  setup:
    resetTree()

  test "set satellite and read back":
    let mv = newMKMapView()
    mapViewSetMapType(mv, 1)  # satellite
    check mapViewMapType(mv) == 1
    mapViewSetMapType(mv, 2)  # hybrid
    check mapViewMapType(mv) == 2
    mapViewSetMapType(mv, 0)  # standard
    check mapViewMapType(mv) == 0
    release(mv)
