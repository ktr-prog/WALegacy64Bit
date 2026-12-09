#import <Foundation/Foundation.h>

// Keeps the app running when it goes to the background, so WhatsApp messages keep arriving for hours (not only for the
// first minutes). It plays a silent, looping sound: iOS never suspends an app that is playing audio, so the network
// connection stays open. Switch: Settings > Chats > "Resta attiva in background". It is stopped as soon as the app is opened.
@interface WAKeepAlive : NSObject
+ (BOOL)enabled;
+ (void)start;      // call when the app enters the background
+ (void)stop;       // call when the app comes back to the foreground
@end
