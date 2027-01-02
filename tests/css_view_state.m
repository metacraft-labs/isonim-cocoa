// What a view holds of its styles, as text, for the CSS capability suites
// (`test_css_capabilities_appkit.nim`, `test_css_capabilities_uikit.nim`).
// Read from the view itself, by its own getters.

#include <TargetConditionals.h>
#include <string.h>
#import <QuartzCore/QuartzCore.h>

#if TARGET_OS_IPHONE
#import <UIKit/UIKit.h>
typedef UIView View;
#else
#import <AppKit/AppKit.h>
typedef NSView View;
#endif

static void addColor(NSMutableString *out, NSString *name, CGColorRef given) {
  if (given == NULL) return;
  CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGColorRef color = CGColorCreateCopyByMatchingToColorSpace(
      srgb, kCGRenderingIntentDefault, given, NULL);
  CGColorSpaceRelease(srgb);
  if (color == NULL) return;
  const CGFloat *c = CGColorGetComponents(color);
  [out appendFormat:@"%@=%.2f,%.2f,%.2f,%.2f;", name, c[0], c[1], c[2], c[3]];
  CGColorRelease(color);
}

const char *nim_css_view_state(void *handle) {
  static char text[2048];
  @autoreleasepool {
    View *view = (View *)handle;
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"hidden=%d;", view.hidden ? 1 : 0];
    addColor(out, @"border", view.layer.borderColor);
    [out appendFormat:@"radius=%.1f;border-width=%.1f;",
        view.layer.cornerRadius, view.layer.borderWidth];
#if TARGET_OS_IPHONE
    addColor(out, @"background", view.backgroundColor.CGColor);
    [out appendFormat:@"alpha=%.2f;", view.alpha];
    if ([view isKindOfClass:[UILabel class]]) {
      UILabel *label = (UILabel *)view;
      addColor(out, @"color", label.textColor.CGColor);
      BOOL bold = (label.font.fontDescriptor.symbolicTraits &
                   UIFontDescriptorTraitBold) != 0;
      [out appendFormat:@"font-size=%.1f;bold=%d;align=%ld;",
          label.font.pointSize, bold ? 1 : 0, (long)label.textAlignment];
    }
#else
    addColor(out, @"background", view.layer.backgroundColor);
    [out appendFormat:@"alpha=%.2f;", view.alphaValue];
    for (NSLayoutConstraint *c in view.constraints) {
      if (c.firstItem != view || c.secondItem != nil || !c.active) continue;
      if (c.firstAttribute == NSLayoutAttributeWidth)
        [out appendFormat:@"width=%.1f;", c.constant];
      if (c.firstAttribute == NSLayoutAttributeHeight)
        [out appendFormat:@"height=%.1f;", c.constant];
    }
    if ([view isKindOfClass:[NSTextField class]]) {
      NSTextField *field = (NSTextField *)view;
      addColor(out, @"color", field.textColor.CGColor);
      [out appendFormat:@"font-size=%.1f;", field.font.pointSize];
    }
    if ([view isKindOfClass:[NSStackView class]]) {
      NSStackView *stack = (NSStackView *)view;
      NSEdgeInsets e = stack.edgeInsets;
      [out appendFormat:@"row=%d;spacing=%.1f;insets=%.1f,%.1f,%.1f,%.1f;"
                        @"alignment=%ld;distribution=%ld;areas=%lu,%lu,%lu;",
          stack.orientation == NSUserInterfaceLayoutOrientationHorizontal ? 1 : 0,
          stack.spacing, e.top, e.left, e.bottom, e.right,
          (long)stack.alignment, (long)stack.distribution,
          (unsigned long)[stack viewsInGravity:NSStackViewGravityLeading].count,
          (unsigned long)[stack viewsInGravity:NSStackViewGravityCenter].count,
          (unsigned long)[stack viewsInGravity:NSStackViewGravityTrailing].count];
    }
#endif
    strlcpy(text, out.UTF8String, sizeof text);
  }
  return text;
}
