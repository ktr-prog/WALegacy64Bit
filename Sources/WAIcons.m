#import "WAIcons.h"
#import <QuartzCore/QuartzCore.h>

#define RGBA(r,g,b,a) [UIColor colorWithRed:(r)/255.0 green:(g)/255.0 blue:(b)/255.0 alpha:(a)]

@implementation WAIcons

static UIImage *Draw(CGSize sz, void (^blk)(CGContextRef c)) {
  UIGraphicsBeginImageContextWithOptions(sz, NO, 0);
  blk(UIGraphicsGetCurrentContext());
  UIImage *i = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  return i;
}

+ (UIImage *)cameraIcon {
  static UIImage *i; if (i) return i;
  i = Draw(CGSizeMake(16, 12), ^(CGContextRef c) {
    [RGBA(125, 128, 134, 1) setFill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 2.5, 16, 9.5) cornerRadius:2] fill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(4.5, 0.5, 7, 3.5) cornerRadius:1] fill];
    CGContextSetBlendMode(c, kCGBlendModeClear);
    CGContextFillEllipseInRect(c, CGRectMake(5, 4.3, 6, 6));
    CGContextSetBlendMode(c, kCGBlendModeNormal);
    [RGBA(125, 128, 134, 1) setFill];
    CGContextFillEllipseInRect(c, CGRectMake(6.2, 5.5, 3.6, 3.6));
  });
  return i;
}
+ (UIImage *)videoIcon {
  static UIImage *i; if (i) return i;
  i = Draw(CGSizeMake(18, 12), ^(CGContextRef c) {
    [RGBA(125, 128, 134, 1) setFill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 1.5, 11.5, 9) cornerRadius:2] fill];
    CGContextMoveToPoint(c, 12.5, 6); CGContextAddLineToPoint(c, 18, 1.5); CGContextAddLineToPoint(c, 18, 10.5); CGContextClosePath(c); CGContextFillPath(c);
  });
  return i;
}
+ (UIImage *)micIcon {
  static UIImage *i; if (i) return i;
  i = Draw(CGSizeMake(10, 14), ^(CGContextRef c) {
    [RGBA(125, 128, 134, 1) setFill]; [RGBA(125, 128, 134, 1) setStroke];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(2.5, 0, 5, 8.5) cornerRadius:2.5] fill];
    CGContextSetLineWidth(c, 1.2);
    CGContextAddArc(c, 5, 6.5, 4, 0, (CGFloat)M_PI, 0); CGContextStrokePath(c);
    CGContextMoveToPoint(c, 5, 10.5); CGContextAddLineToPoint(c, 5, 13); CGContextStrokePath(c);
    CGContextMoveToPoint(c, 2.5, 13); CGContextAddLineToPoint(c, 7.5, 13); CGContextStrokePath(c);
  });
  return i;
}
+ (UIImage *)pinIcon {
  static UIImage *i; if (i) return i;
  i = Draw(CGSizeMake(10, 14), ^(CGContextRef c) {
    [RGBA(125, 128, 134, 1) setFill];
    CGContextAddArc(c, 5, 5, 4.5, (CGFloat)M_PI, 0, 0);
    CGContextAddLineToPoint(c, 5, 13.5); CGContextClosePath(c); CGContextFillPath(c);
    CGContextSetBlendMode(c, kCGBlendModeClear); CGContextFillEllipseInRect(c, CGRectMake(3, 3, 4, 4));
  });
  return i;
}

+ (UIImage *)emojiButton:(BOOL)kb {
  return Draw(CGSizeMake(26, 26), ^(CGContextRef c) {
    UIColor *g = RGBA(120, 126, 136, 1); [g setStroke]; [g setFill];
    if (!kb) {
      CGContextSetLineWidth(c, 1.6);
      CGContextStrokeEllipseInRect(c, CGRectMake(3, 3, 20, 20));
      CGContextFillEllipseInRect(c, CGRectMake(8.2, 9, 2.8, 3.6)); CGContextFillEllipseInRect(c, CGRectMake(15, 9, 2.8, 3.6));
      CGContextAddArc(c, 13, 13.5, 5.6, (CGFloat)(0.2 * M_PI), (CGFloat)(0.8 * M_PI), 0); CGContextStrokePath(c);
    } else {
      [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(2, 6, 22, 14) cornerRadius:3] stroke];
      int r, k;
      for (r = 0; r < 2; r++) for (k = 0; k < 5; k++) CGContextFillRect(c, CGRectMake(5 + k * 3.6, 9 + r * 4, 2.2, 2.2));
      CGContextFillRect(c, CGRectMake(8, 16, 10, 2));
    }
  });
}

// The supplied handset artwork (alpha mask) tinted with a colour; NO if the file is missing.
static BOOL ArtHandset(CGFloat sz, UIColor *col) {
  static UIImage *g = nil;
  if (!g) { NSString *pp = [[NSBundle mainBundle] pathForResource:@"tab_calls" ofType:@"png"]; g = pp ? [UIImage imageWithContentsOfFile:pp] : nil; }
  if (!g) return NO;
  CGContextRef c = UIGraphicsGetCurrentContext();
  CGContextSaveGState(c); CGContextBeginTransparencyLayer(c, NULL);
  [g drawInRect:CGRectMake(0, 0, sz, sz)];
  CGContextSetBlendMode(c, kCGBlendModeSourceIn); [col setFill]; CGContextFillRect(c, CGRectMake(0, 0, sz, sz));
  CGContextEndTransparencyLayer(c); CGContextRestoreGState(c);
  return YES;
}

+ (UIImage *)actionGlyph:(int)which {
  return Draw(CGSizeMake(18, 18), ^(CGContextRef c) {
    UIColor *b = RGBA(56, 84, 135, 1); [b setFill]; [b setStroke]; CGContextSetLineWidth(c, 2.6); CGContextSetLineCap(c, kCGLineCapRound);
    if (which == 0 && ArtHandset(18, b)) { }
    else if (which == 0) { CGContextMoveToPoint(c, 4.5, 4); CGContextAddQuadCurveToPoint(c, 4.5, 13.5, 14, 13.5); CGContextStrokePath(c);
      CGContextSetLineWidth(c, 4); CGContextMoveToPoint(c, 4, 3.5); CGContextAddLineToPoint(c, 5, 4.5); CGContextStrokePath(c); CGContextMoveToPoint(c, 14, 13.5); CGContextAddLineToPoint(c, 15, 14.5); CGContextStrokePath(c); }
    else if (which == 1) { [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(1, 4, 11, 10) cornerRadius:2] fill];
      CGContextMoveToPoint(c, 12.5, 9); CGContextAddLineToPoint(c, 17.5, 5); CGContextAddLineToPoint(c, 17.5, 13); CGContextClosePath(c); CGContextFillPath(c); }
    else { CGContextMoveToPoint(c, 2, 7); CGContextAddLineToPoint(c, 6, 7); CGContextAddLineToPoint(c, 10.5, 3); CGContextAddLineToPoint(c, 10.5, 15); CGContextAddLineToPoint(c, 6, 11); CGContextAddLineToPoint(c, 2, 11); CGContextClosePath(c); CGContextFillPath(c);
      CGContextSetLineWidth(c, 1.8); CGContextAddArc(c, 11, 9, 4, (CGFloat)(-0.3 * M_PI), (CGFloat)(0.3 * M_PI), 0); CGContextStrokePath(c); }
  });
}

+ (UIImage *)rowIcon:(int)which {
  if (which >= 0) return nil;                                                    // no iOS 6 row icons in the dark look
  if (which == 0 || which == 1 || which == 2 || which == 3 || which == 10 || which == 11 || which == 12 || which == 13 || which == 14 || which == 15 || which == 16 || which == 17) {   // the artwork supplied by the user
    static NSMutableDictionary *cache = nil; if (!cache) cache = [NSMutableDictionary dictionary];
    NSNumber *key = [NSNumber numberWithInt:which]; UIImage *hit = [cache objectForKey:key];
    if (!hit) {
      NSString *path = [[NSBundle mainBundle] pathForResource:[NSString stringWithFormat:@"ri_%d", which] ofType:@"png"];
      UIImage *raw = path ? [UIImage imageWithContentsOfFile:path] : nil;
      if (raw) { hit = [UIImage imageWithCGImage:raw.CGImage scale:4 orientation:UIImageOrientationUp]; [cache setObject:hit forKey:key]; }
    }
    if (hit) return hit;
  }
  CGFloat S = 29;
  UIColor *top, *bot;
  switch (which) {
    case 0: top = RGBA(100, 152, 238, 1); bot = RGBA(38, 90, 196, 1); break;      // about: blue
    case 1: top = RGBA(116, 228, 86, 1); bot = RGBA(22, 162, 28, 1); break;       // chats: green
    case 2: top = RGBA(255, 176, 76, 1); bot = RGBA(236, 112, 12, 1); break;       // sync: orange
    case 3: top = RGBA(124, 202, 250, 1); bot = RGBA(30, 118, 214, 1); break;      // cloud: sky
    case 4: top = RGBA(244, 130, 120, 1); bot = RGBA(204, 52, 44, 1); break;       // feedback: red
    case 5: top = RGBA(100, 214, 140, 1); bot = RGBA(28, 150, 70, 1); break;       // wa legacy
    case 6: top = RGBA(190, 150, 230, 1); bot = RGBA(120, 76, 180, 1); break;      // media: purple
    case 7: top = RGBA(255, 120, 110, 1); bot = RGBA(210, 50, 44, 1); break;       // notifications
    case 10: top = RGBA(196, 128, 226, 1); bot = RGBA(116, 54, 170, 1); break;     // appearance: pink-purple
    case 11: top = RGBA(98, 98, 104, 1); bot = RGBA(26, 26, 30, 1); break;     // linked devices: dark
    case 14: top = RGBA(255, 220, 96, 1); bot = RGBA(232, 144, 16, 1); break;      // starred messages: gold
    case 8: top = RGBA(170, 174, 182, 1); bot = RGBA(100, 104, 114, 1); break;     // blocked: gray
    default: top = RGBA(150, 154, 164, 1); bot = RGBA(88, 92, 104, 1); break;
  }
  return Draw(CGSizeMake(S, S), ^(CGContextRef c) {
    UIBezierPath *p = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0.5, 0.5, S - 1, S - 1) cornerRadius:6];
    CGContextSaveGState(c); [p addClip];
    CGFloat comps[8]; [top getRed:&comps[0] green:&comps[1] blue:&comps[2] alpha:&comps[3]]; [bot getRed:&comps[4] green:&comps[5] blue:&comps[6] alpha:&comps[7]];
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB(); CGFloat loc[2] = {0, 1};
    CGGradientRef gr = CGGradientCreateWithColorComponents(cs, comps, loc, 2);
    CGContextDrawLinearGradient(c, gr, CGPointMake(0, 0), CGPointMake(0, S), 0);
    CGGradientRelease(gr); CGColorSpaceRelease(cs);
    // top gloss
    [RGBA(255, 255, 255, 0.28) setFill]; CGContextFillRect(c, CGRectMake(0, 0, S, S / 2));
    CGContextRestoreGState(c);
    [RGBA(0, 0, 0, 0.45) setStroke]; p.lineWidth = 1; [p stroke];
    UIColor *w = [UIColor whiteColor]; [w setFill]; [w setStroke]; CGContextSetLineWidth(c, 2);
    switch (which) {
      case 0: { // i in circle
        CGContextSetLineWidth(c, 2.2);
        CGContextStrokeEllipseInRect(c, CGRectMake(5, 5, 19, 19));
        [RGBA(255, 255, 255, 0.18) setFill]; CGContextFillEllipseInRect(c, CGRectMake(6, 6, 17, 17));
        [[UIColor whiteColor] setFill];
        [@"i" drawInRect:CGRectMake(5, 4.5, 19, 20) withFont:[UIFont fontWithName:@"Georgia-BoldItalic" size:17] lineBreakMode:NSLineBreakByClipping alignment:NSTextAlignmentCenter]; break; }
      case 1: { // speech bubble
        CGContextFillEllipseInRect(c, CGRectMake(4.5, 5.5, 20, 15));
        CGContextMoveToPoint(c, 8, 17.5); CGContextAddLineToPoint(c, 6, 24); CGContextAddLineToPoint(c, 14, 19.5); CGContextFillPath(c); break; }
      case 2: { // circular arrows
        CGContextSetLineWidth(c, 3); CGContextSetLineCap(c, kCGLineCapButt);
        CGContextAddArc(c, 14.5, 14.5, 6.8, (CGFloat)(-0.15 * M_PI), (CGFloat)(0.78 * M_PI), 0); CGContextStrokePath(c);
        CGContextAddArc(c, 14.5, 14.5, 6.8, (CGFloat)(0.85 * M_PI), (CGFloat)(1.78 * M_PI), 0); CGContextStrokePath(c);
        CGContextMoveToPoint(c, 23.5, 9); CGContextAddLineToPoint(c, 23, 17); CGContextAddLineToPoint(c, 16.5, 12.5); CGContextFillPath(c);
        CGContextMoveToPoint(c, 5.5, 20); CGContextAddLineToPoint(c, 6, 12); CGContextAddLineToPoint(c, 12.5, 16.5); CGContextFillPath(c); break; }
      case 10: { // wallpaper: framed sunflower picture with a brush
        [RGBA(250, 250, 250, 1) setFill]; [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(4.5, 6, 18.5, 17) cornerRadius:2.5] fill];
        [RGBA(120, 150, 210, 1) setFill]; CGContextFillRect(c, CGRectMake(6.3, 7.8, 14.9, 13.4));
        [RGBA(255, 200, 30, 1) setFill];
        for (int i = 0; i < 8; i++) { CGFloat a = i * M_PI / 4; CGContextFillEllipseInRect(c, CGRectMake(13.7 + 4.4 * cos(a) - 2, 14.5 + 4.4 * sin(a) - 2, 4, 4)); }
        [RGBA(110, 60, 20, 1) setFill]; CGContextFillEllipseInRect(c, CGRectMake(11.4, 12.2, 4.6, 4.6));
        [RGBA(196, 120, 40, 1) setStroke]; CGContextSetLineWidth(c, 2.6); CGContextSetLineCap(c, kCGLineCapRound);
        CGContextMoveToPoint(c, 24.5, 4.5); CGContextAddLineToPoint(c, 15, 16.5); CGContextStrokePath(c);
        [[UIColor whiteColor] setStroke]; CGContextSetLineWidth(c, 0.8); CGContextMoveToPoint(c, 24.5, 4.5); CGContextAddLineToPoint(c, 15, 16.5); CGContextStrokePath(c); break; }
      case 3: { // cloud
        CGContextFillEllipseInRect(c, CGRectMake(4.5, 13, 9, 9)); CGContextFillEllipseInRect(c, CGRectMake(8.5, 7, 11.5, 11.5));
        CGContextFillEllipseInRect(c, CGRectMake(14.5, 11.5, 10, 10)); CGContextFillRect(c, CGRectMake(9, 14.5, 11, 7)); break; }
      case 14: { // five-pointed star
        UIBezierPath *st = [UIBezierPath bezierPath];
        for (int i = 0; i < 10; i++) { CGFloat a = (CGFloat)(-M_PI / 2 + i * M_PI / 5), r = (i % 2 == 0) ? 9.4f : 4.0f; CGPoint pt = CGPointMake(14.5f + r * cosf(a), 15.2f + r * sinf(a)); if (i == 0) [st moveToPoint:pt]; else [st addLineToPoint:pt]; }
        [st closePath]; [[UIColor whiteColor] setFill]; [st fill];
        [RGBA(150, 80, 0, 0.55) setStroke]; st.lineWidth = 0.8f; [st stroke]; break; }
      case 4: { // envelope
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(6, 8.5, 17, 12) cornerRadius:2] fill];
        [bot setStroke]; CGContextSetLineWidth(c, 1.6);
        CGContextMoveToPoint(c, 6.8, 9.8); CGContextAddLineToPoint(c, 14.5, 16); CGContextAddLineToPoint(c, 22.2, 9.8); CGContextStrokePath(c); break; }
      case 5: { // phone handset in bubble
        CGContextStrokeEllipseInRect(c, CGRectMake(6, 6, 17, 17));
        CGContextSetLineWidth(c, 3); CGContextSetLineCap(c, kCGLineCapRound);
        CGContextMoveToPoint(c, 11, 11); CGContextAddQuadCurveToPoint(c, 11, 18, 18, 18); CGContextStrokePath(c); break; }
      case 6: { // photo
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(6, 8, 17, 13) cornerRadius:2] fill];
        [bot setFill]; CGContextFillEllipseInRect(c, CGRectMake(9, 10.5, 3.4, 3.4));
        CGContextMoveToPoint(c, 7, 20); CGContextAddLineToPoint(c, 12.5, 14.5); CGContextAddLineToPoint(c, 16, 18); CGContextAddLineToPoint(c, 18.5, 15.5); CGContextAddLineToPoint(c, 22, 20); CGContextFillPath(c); break; }
      case 7: { // bell
        CGContextAddArc(c, 14.5, 13.5, 5.5, (CGFloat)M_PI, 0, 0); CGContextAddLineToPoint(c, 20.5, 19); CGContextAddLineToPoint(c, 8.5, 19); CGContextClosePath(c); CGContextFillPath(c);
        CGContextFillEllipseInRect(c, CGRectMake(12.7, 19.5, 3.6, 3)); break; }
      case 8: { // no entry
        CGContextStrokeEllipseInRect(c, CGRectMake(6.5, 6.5, 16, 16)); CGContextMoveToPoint(c, 9, 20); CGContextAddLineToPoint(c, 20, 9); CGContextStrokePath(c); break; }
      case 11: { // linked devices: screen + phone
        CGContextSetLineWidth(c, 1.8);
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(9, 6.5, 16, 12) cornerRadius:2] stroke];
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(14, 19, 6, 1.6) cornerRadius:0.8] fill];
        [RGBA(40, 40, 46, 1) setFill]; [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(3.5, 11, 9, 15) cornerRadius:2] fill];
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(3.5, 11, 9, 15) cornerRadius:2] stroke];
        [[UIColor whiteColor] setFill]; CGContextFillEllipseInRect(c, CGRectMake(7, 23, 2, 2)); CGContextFillRect(c, CGRectMake(5.5, 13.5, 5, 7)); break; }
      default: { CGContextFillEllipseInRect(c, CGRectMake(12.4, 7.5, 4.2, 4.2)); CGContextFillRect(c, CGRectMake(12.5, 13, 4, 9)); break; }
    }
  });
}
@end
