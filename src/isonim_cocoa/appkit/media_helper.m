/* media_helper.m — ObjC helpers for WKWebView, AVPlayer, MKMapView.
 *
 * These functions require Objective-C compilation because they use
 * WebKit/AVFoundation/MapKit classes and struct types (MKCoordinateRegion).
 */

#import <WebKit/WebKit.h>
#import <AVFoundation/AVFoundation.h>
#import <MapKit/MapKit.h>

/* ---- WKWebView ---- */

id nim_create_wkwebview(int width, int height) {
    WKWebViewConfiguration *config = [[WKWebViewConfiguration alloc] init];
    WKWebView *wv = [[WKWebView alloc] initWithFrame:NSMakeRect(0, 0, width, height)
                                       configuration:config];
    [config release];
    return (id)wv;
}

void nim_wkwebview_load_html(id webView, id htmlString, id baseURLString) {
    WKWebView *wv = (WKWebView *)webView;
    NSURL *baseURL = nil;
    if (baseURLString != nil) {
        NSString *urlStr = (NSString *)baseURLString;
        if ([urlStr length] > 0) {
            baseURL = [NSURL URLWithString:urlStr];
        }
    }
    [wv loadHTMLString:(NSString *)htmlString baseURL:baseURL];
}

void nim_wkwebview_load_url(id webView, id urlString) {
    WKWebView *wv = (WKWebView *)webView;
    NSURL *url = [NSURL URLWithString:(NSString *)urlString];
    if (url) {
        NSURLRequest *req = [NSURLRequest requestWithURL:url];
        [wv loadRequest:req];
    }
}

/* Called once per evaluation with exactly one of `result` and `error`
 * non-NULL (UTF-8, valid only during the call). */
typedef void (*nim_js_eval_done)(void *ctx, const char *result,
                                 const char *error);

/* The text form of a value `evaluateJavaScript:` hands back. WebKit maps
 * the script's completion value to NSNumber (numbers and booleans),
 * NSString, NSDate, NSNull, NSArray or NSDictionary, and to nil when the
 * value is undefined or cannot be represented
 * (https://developer.apple.com/documentation/webkit/wkwebview/evaluatejavascript(_:completionhandler:)).
 * Strings are returned as they are, numbers in their shortest decimal form
 * (`stringValue`: 1 + 2 -> "3", true -> "1"), NSNull as "null", undefined
 * as "", arrays and dictionaries as JSON, anything else by `description`. */
static NSString *nim_js_result_text(id result) {
    if (result == nil) return @"";
    if ([result isKindOfClass:[NSString class]]) return (NSString *)result;
    if ([result isKindOfClass:[NSNumber class]])
        return [(NSNumber *)result stringValue];
    if ([result isKindOfClass:[NSNull class]]) return @"null";
    if ([NSJSONSerialization isValidJSONObject:result]) {
        NSData *json = [NSJSONSerialization dataWithJSONObject:result
                                                       options:0
                                                         error:NULL];
        if (json != nil) {
            NSString *text = [[NSString alloc] initWithData:json
                                                   encoding:NSUTF8StringEncoding];
            if (text != nil) return [text autorelease];
        }
    }
    return [result description];
}

/* Evaluate `jsCode` and, when `done` is not NULL, call it with the result
 * or the error once WebKit reports completion. WebKit calls the completion
 * handler on the main thread, after the script ran in the web content
 * process, so `done` runs from the main run loop, never during this call.
 * The block captures only the two C values; WebKit copies it. */
void nim_wkwebview_eval_js(id webView, id jsCode, nim_js_eval_done done,
                           void *ctx) {
    WKWebView *wv = (WKWebView *)webView;
    if (done == NULL) {
        [wv evaluateJavaScript:(NSString *)jsCode completionHandler:nil];
        return;
    }
    [wv evaluateJavaScript:(NSString *)jsCode
         completionHandler:^(id result, NSError *error) {
        @autoreleasepool {
            if (error != nil) {
                NSString *message = [error localizedDescription];
                if ([message length] == 0) {
                    message = [NSString stringWithFormat:
                        @"JavaScript evaluation failed (%@ %ld)",
                        [error domain], (long)[error code]];
                }
                done(ctx, NULL, [message UTF8String]);
            } else {
                const char *text = [nim_js_result_text(result) UTF8String];
                done(ctx, text != NULL ? text : "", NULL);
            }
        }
    }];
}

/* ---- AVPlayer ---- */

/* `rate` is a `float`, not a `double`; declaring the return type here lets
 * the compiler read the right register (s0 on arm64). */
float nim_avplayer_rate(id player) {
    return [(AVPlayer *)player rate];
}

/* ---- MKMapView ---- */

id nim_create_mkmapview(void) {
    MKMapView *mv = [[MKMapView alloc] initWithFrame:NSMakeRect(0, 0, 300, 300)];
    return (id)mv;
}

void nim_mapview_set_center(id mapView, double lat, double lon) {
    MKMapView *mv = (MKMapView *)mapView;
    CLLocationCoordinate2D center = {lat, lon};
    MKCoordinateSpan span = {0.05, 0.05};
    MKCoordinateRegion region = {center, span};
    [mv setRegion:region animated:NO];
}

double nim_mapview_center_lat(id mapView) {
    MKMapView *mv = (MKMapView *)mapView;
    return mv.centerCoordinate.latitude;
}

double nim_mapview_center_lon(id mapView) {
    MKMapView *mv = (MKMapView *)mapView;
    return mv.centerCoordinate.longitude;
}

void nim_mapview_add_annotation(id mapView, double lat, double lon, id titleString) {
    MKMapView *mv = (MKMapView *)mapView;
    MKPointAnnotation *ann = [[MKPointAnnotation alloc] init];
    ann.coordinate = (CLLocationCoordinate2D){lat, lon};
    if (titleString != nil) {
        ann.title = (NSString *)titleString;
    }
    [mv addAnnotation:ann];
    [ann release];
}

long nim_mapview_annotation_count(id mapView) {
    MKMapView *mv = (MKMapView *)mapView;
    return (long)[[mv annotations] count];
}

void nim_mapview_remove_all_annotations(id mapView) {
    MKMapView *mv = (MKMapView *)mapView;
    [mv removeAnnotations:[mv annotations]];
}
