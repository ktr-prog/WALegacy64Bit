#import <UIKit/UIKit.h>

// A backup file the person keeps outside the app (Files, iCloud Drive, Notes, AirDrop...): chats, contacts' names,
// settings, the encryption sessions and the login. Restoring it after a reinstall brings everything back.
// Photos, videos and voice notes are not inside (they stay downloadable while WhatsApp keeps them).
@interface WABackup : NSObject
+ (void)exportFrom:(UIViewController *)vc;
+ (void)importFrom:(UIViewController *)vc;
@end
