#import <UIKit/UIKit.h>

// Phase 1 diagnostics: TLS 1.2 via SecureTransport + WebSocket upgrade + real Noise XX handshake step
// against web.whatsapp.com. Nothing here logs in; it tells you exactly which layer fails on the device.
@interface WANetProbe : NSObject
+ (void)runWithLog:(void (^)(NSString *line))log done:(void (^)(void))done;   // callbacks on the main queue
@end

// Screen with a "Run" button and the live log (Settings > Diagnostica rete).
@interface WADiagViewController : UIViewController
@end
