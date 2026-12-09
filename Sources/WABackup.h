#import <UIKit/UIKit.h>

// A backup file the person keeps outside the app (Files, iCloud Drive, Notes, AirDrop...): chats, contacts' names,
// settings, the encryption sessions and the login. Restoring it after a reinstall brings everything back.
// Media included (full backup); written and read in chunks.
@interface WABackup : NSObject
+ (void)exportFrom:(UIViewController *)vc;
+ (void)importFrom:(UIViewController *)vc;
+ (void)finishPendingRestore;      // at launch, before anything loads: puts a restored backup in place
@end
