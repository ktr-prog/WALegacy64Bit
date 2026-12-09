#import <Foundation/Foundation.h>

// Thin Keychain wrapper (generic passwords). SecItemAdd is used for new items; an existing item is
// updated in place with SecItemUpdate, so a write never leaves a window without a stored value.
// Items use kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly: readable after the first unlock
// (background reconnects work) and never copied to backups or to other devices.
@interface WAKeychain : NSObject
+ (BOOL)setData:(NSData *)data account:(NSString *)account service:(NSString *)service error:(NSError **)error;
+ (NSData *)dataForAccount:(NSString *)account service:(NSString *)service error:(NSError **)error;   // nil + no error = not found
+ (BOOL)removeAccount:(NSString *)account service:(NSString *)service error:(NSError **)error;       // not found counts as success
@end
