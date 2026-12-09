#import "WAReachability.h"
#import <SystemConfiguration/SystemConfiguration.h>
#import <netinet/in.h>

NSString *const WAReachabilityChanged = @"WAReachabilityChanged";

@implementation WAReachability {
  SCNetworkReachabilityRef _ref;
  WANetKind _kind;
}

+ (WAReachability *)shared {
  static WAReachability *s; static dispatch_once_t once;
  dispatch_once(&once, ^{ s = [[WAReachability alloc] init]; });
  return s;
}
- (WANetKind)kind { return _kind; }
- (BOOL)online { return _kind != WANetNone; }

static WANetKind KindFromFlags(SCNetworkReachabilityFlags f) {
  if (!(f & kSCNetworkReachabilityFlagsReachable)) return WANetNone;
  if ((f & kSCNetworkReachabilityFlagsConnectionRequired) && !(f & kSCNetworkReachabilityFlagsIsWWAN)) {
    // connection on demand without being established yet counts as offline
    if (!(f & (kSCNetworkReachabilityFlagsConnectionOnDemand | kSCNetworkReachabilityFlagsConnectionOnTraffic))) return WANetNone;
  }
  if (f & kSCNetworkReachabilityFlagsIsWWAN) return WANetCellular;
  return WANetWiFi;
}

static void Callback(SCNetworkReachabilityRef t, SCNetworkReachabilityFlags flags, void *info) {
  WAReachability *r = (__bridge WAReachability *)info;
  [r update:flags];
}

- (void)update:(SCNetworkReachabilityFlags)flags {
  WANetKind k = KindFromFlags(flags);
  if (k == _kind) return;
  _kind = k;
  [[NSNotificationCenter defaultCenter] postNotificationName:WAReachabilityChanged object:self];
}

- (void)start {
  if (_ref) return;
  struct sockaddr_in z; memset(&z, 0, sizeof z); z.sin_len = sizeof z; z.sin_family = AF_INET;
  _ref = SCNetworkReachabilityCreateWithAddress(NULL, (const struct sockaddr *)&z);
  if (!_ref) return;
  SCNetworkReachabilityFlags f = 0;
  if (SCNetworkReachabilityGetFlags(_ref, &f)) _kind = KindFromFlags(f);
  SCNetworkReachabilityContext ctx = {0, (__bridge void *)self, NULL, NULL, NULL};
  if (SCNetworkReachabilitySetCallback(_ref, Callback, &ctx))
    SCNetworkReachabilityScheduleWithRunLoop(_ref, CFRunLoopGetMain(), kCFRunLoopCommonModes);
}
@end
