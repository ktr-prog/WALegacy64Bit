#import <UIKit/UIKit.h>
#import "WAModels.h"

@interface ChatsViewController : UITableViewController
@end

@interface CallsViewController : UITableViewController
@end

@interface ContactsViewController : UITableViewController
@property (nonatomic, copy) void (^pickHandler)(NSDictionary *contact);   // set = picker mode
@end

@interface GroupCreateViewController : UITableViewController
@end

@interface ReactionsViewController : UITableViewController
- (id)initWithMessage:(WAMessage *)m;
@property (copy, nonatomic) void (^removeMine)(void);      // swipe on your own row: takes your reaction back
@end

@interface MessageInfoViewController : UITableViewController
- (id)initWithMessage:(WAMessage *)m;
@end

@interface BlockedViewController : UITableViewController
@end

@interface WABroadcastViewController : UITableViewController <UIAlertViewDelegate> { NSArray *_people; NSMutableSet *_sel; }
@end

// The Communities tab: a placeholder (WALegacy does not support communities yet), laid out like WhatsApp's empty screen.
@interface CommunitiesViewController : UITableViewController
@end
