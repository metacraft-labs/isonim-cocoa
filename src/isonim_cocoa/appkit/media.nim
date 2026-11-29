## Web, Media & Maps wrappers — WKWebView, AVPlayer, MKMapView.
##
## WKWebView — embedded web browser (WebKit framework).
## AVPlayer — audio/video playback (AVFoundation framework).
## MKMapView — interactive maps with annotations (MapKit framework).

import isonim_cocoa/objc_runtime
import isonim_cocoa/foundation
import isonim_cocoa/appkit/views

{.passL: "-framework WebKit -framework AVFoundation -framework MapKit".}

# ObjC helper compiled separately (needs ObjC mode for WebKit/MapKit types)
{.compile: currentSourcePath()[0..^(len("media.nim") + 1)] & "media_helper.m".}

# C-callable helpers from media_helper.m
proc nim_create_wkwebview(width, height: cint): Id {.importc, cdecl.}
proc nim_wkwebview_load_html(webView, htmlString, baseURLString: Id) {.importc, cdecl.}
proc nim_wkwebview_load_url(webView, urlString: Id) {.importc, cdecl.}
type JsEvalDone = proc(ctx: pointer; result, error: cstring) {.cdecl.}
proc nim_wkwebview_eval_js(webView, jsCode: Id; done: JsEvalDone;
                           ctx: pointer) {.importc, cdecl.}
proc nim_avplayer_rate(player: Id): cfloat {.importc, cdecl.}
proc nim_create_mkmapview(): Id {.importc, cdecl.}
proc nim_mapview_set_center(mapView: Id; lat, lon: cdouble) {.importc, cdecl.}
proc nim_mapview_center_lat(mapView: Id): cdouble {.importc, cdecl.}
proc nim_mapview_center_lon(mapView: Id): cdouble {.importc, cdecl.}
proc nim_mapview_add_annotation(mapView: Id; lat, lon: cdouble; titleString: Id) {.importc, cdecl.}
proc nim_mapview_annotation_count(mapView: Id): clong {.importc, cdecl.}
proc nim_mapview_remove_all_annotations(mapView: Id) {.importc, cdecl.}

# ===========================================================================
# WKWebView
# ===========================================================================

proc newWKWebView*(width, height: int): Id =
  ## Create a WKWebView with the given dimensions.
  nim_create_wkwebview(cint(width), cint(height))

proc webViewLoadHTML*(wv: Id; html: string; baseURL: string = "") =
  ## Load HTML content into a WKWebView.
  let nsHTML = toNSString(html)
  let nsBase = if baseURL.len > 0: toNSString(baseURL) else: NilId
  nim_wkwebview_load_html(wv, nsHTML, nsBase)
  release(nsHTML)
  if not nsBase.isNil:
    release(nsBase)

proc webViewLoadURL*(wv: Id; urlStr: string) =
  ## Load a URL in a WKWebView.
  let nsURL = toNSString(urlStr)
  nim_wkwebview_load_url(wv, nsURL)
  release(nsURL)

proc webViewURL*(wv: Id): string =
  ## Get the current URL of the WKWebView as a string.
  let url = msgSend(wv, sel("URL"))
  if url.isNil:
    return ""
  toNimString(msgSend(url, sel("absoluteString")))

proc webViewIsLoading*(wv: Id): bool =
  ## Check if the WKWebView is currently loading content.
  msgSendBool(wv, sel("isLoading"))

proc webViewGoBack*(wv: Id) =
  ## Navigate back in the WKWebView history.
  discard msgSend(wv, sel("goBack"))

proc webViewGoForward*(wv: Id) =
  ## Navigate forward in the WKWebView history.
  discard msgSend(wv, sel("goForward"))

proc webViewReload*(wv: Id) =
  ## Reload the current page in the WKWebView.
  discard msgSend(wv, sel("reload"))

type
  JsEvalCallback* = proc(result: string; error: string)
    ## Receives the outcome of `webViewEvalJS`: on success `error` is empty
    ## and `result` is the script's completion value as text (see
    ## `webViewEvalJS`); on failure `result` is empty and `error` describes
    ## it (a thrown exception, a syntax error, an unsupported result type).

  JsEvalContext = ref object
    callback: JsEvalCallback

proc jsEvalDone(ctx: pointer; result, error: cstring) {.cdecl.} =
  # Runs from WebKit's completion handler on the main thread. `ctx` holds
  # the reference `webViewEvalJS` took on the context; it is dropped here,
  # since WebKit calls a completion handler exactly once. An exception must
  # not unwind through the Objective-C block that called us, so a
  # callback's error is reported and stopped here.
  let c = cast[JsEvalContext](ctx)
  try:
    c.callback(if result.isNil: "" else: $result,
               if error.isNil: "" else: $error)
  except CatchableError as e:
    stderr.writeLine("webViewEvalJS callback raised " & $e.name & ": " &
                     e.msg)
  finally:
    GC_unref(c)

proc webViewEvalJS*(wv: Id; jsCode: string; callback: JsEvalCallback = nil) =
  ## Evaluate JavaScript in the WKWebView's current page. When `callback`
  ## is given it is called once, from the main run loop after the script
  ## ran (never during this call), with the completion value as text:
  ## strings as they are, numbers in shortest decimal form (`1 + 2` gives
  ## "3"; booleans give "1" / "0"), `null` as "null", `undefined` as "",
  ## arrays and objects as JSON. A failing script calls it with an empty
  ## result and the error message.
  ## https://developer.apple.com/documentation/webkit/wkwebview/evaluatejavascript(_:completionhandler:)
  let nsCode = toNSString(jsCode)
  if callback == nil:
    nim_wkwebview_eval_js(wv, nsCode, nil, nil)
  else:
    let ctx = JsEvalContext(callback: callback)
    # Kept alive until `jsEvalDone` runs: WebKit holds only the raw pointer.
    GC_ref(ctx)
    nim_wkwebview_eval_js(wv, nsCode, jsEvalDone, cast[pointer](ctx))
  release(nsCode)

# ===========================================================================
# AVPlayer
# ===========================================================================

proc newAVPlayer*(): Id =
  ## Create an empty AVPlayer.
  allocInit("AVPlayer")

proc avPlayerSetURL*(p: Id; urlStr: string) =
  ## Set the player item to the given URL.
  let nsURLStr = toNSString(urlStr)
  let url = msgSend(Id(cls("NSURL")), sel("URLWithString:"), nsURLStr)
  let item = msgSend(Id(cls("AVPlayerItem")), sel("playerItemWithURL:"), url)
  msgSendVoid(p, sel("replaceCurrentItemWithPlayerItem:"), item)
  release(nsURLStr)

proc avPlayerPlay*(p: Id) =
  ## Start playback.
  msgSendVoid(p, sel("play"))

proc avPlayerPause*(p: Id) =
  ## Pause playback.
  msgSendVoid(p, sel("pause"))

proc avPlayerRate*(p: Id): cdouble =
  ## Get the current playback rate. 0 = paused, 1 = normal speed.
  ##
  ## `-[AVPlayer rate]` returns a 32-bit `float`
  ## (https://developer.apple.com/documentation/avfoundation/avplayer/rate),
  ## so it must not go through `msgSendFloat`, which is typed to return a
  ## `double`: on arm64 that reads the whole `d0` register, whose upper bits
  ## are not the float's, and a rate of 1.0 came back as a denormal near
  ## 5e-315. The helper is compiled with the real declaration.
  cdouble(nim_avplayer_rate(p))

proc avPlayerSetMuted*(p: Id; muted: bool) =
  ## Set the muted state of the player.
  msgSendVoidBool(p, sel("setMuted:"), muted)

proc avPlayerIsMuted*(p: Id): bool =
  ## Check if the player is muted.
  msgSendBool(p, sel("isMuted"))

proc avPlayerActionAtItemEnd*(p: Id): int =
  ## Get the action at item end: 0=advance, 1=pause, 2=none, the values of
  ## `AVPlayerActionAtItemEnd`
  ## (https://developer.apple.com/documentation/avfoundation/avplayer/actionatitemend-swift.enum).
  int(msgSendInt(p, sel("actionAtItemEnd")))

proc avPlayerSetActionAtItemEnd*(p: Id; action: int) =
  ## Set the action at item end: 0=advance, 1=pause, 2=none. Advance is
  ## valid only for an `AVQueuePlayer`; AVPlayer raises for it.
  msgSendVoid(p, sel("setActionAtItemEnd:"), clong(action))

# ===========================================================================
# MKMapView
# ===========================================================================

proc newMKMapView*(): Id =
  ## Create an MKMapView.
  nim_create_mkmapview()

proc mapViewSetCenter*(mv: Id; lat, lon: cdouble) =
  ## Set the center coordinate and a default span.
  nim_mapview_set_center(mv, lat, lon)

proc mapViewCenterLat*(mv: Id): cdouble =
  ## Get the latitude of the map center.
  nim_mapview_center_lat(mv)

proc mapViewCenterLon*(mv: Id): cdouble =
  ## Get the longitude of the map center.
  nim_mapview_center_lon(mv)

proc mapViewSetMapType*(mv: Id; mapType: int) =
  ## Set the map type: 0=standard, 1=satellite, 2=hybrid.
  msgSendVoid(mv, sel("setMapType:"), clong(mapType))

proc mapViewMapType*(mv: Id): int =
  ## Get the current map type.
  int(msgSendUint(mv, sel("mapType")))

proc mapViewAddAnnotation*(mv: Id; lat, lon: cdouble; title: string) =
  ## Add a point annotation at the given coordinates with a title.
  let nsTitle = toNSString(title)
  nim_mapview_add_annotation(mv, lat, lon, nsTitle)
  release(nsTitle)

proc mapViewAnnotationCount*(mv: Id): int =
  ## Return the number of annotations on the map.
  int(nim_mapview_annotation_count(mv))

proc mapViewRemoveAllAnnotations*(mv: Id) =
  ## Remove all annotations from the map.
  nim_mapview_remove_all_annotations(mv)
