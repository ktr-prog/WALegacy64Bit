#import <Foundation/Foundation.h>

extern NSString *const WAReachabilityChanged;   // object: the WAReachability singleton

typedef enum { WANetNone = 0, WANetWiFi, WANetCellular } WANetKind;

// SCNetworkReachability wrapper: tells whether the device is online, and over what.
@interface WAReachability : NSObject
+ (WAReachability *)shared;
@property (nonatomic, readonly) WANetKind kind;
@property (nonatomic, readonly) BOOL online;
- (void)start;
@end
