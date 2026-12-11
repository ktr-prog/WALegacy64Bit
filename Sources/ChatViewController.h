#import <UIKit/UIKit.h>
#import "WAModels.h"

@interface ChatViewController : UIViewController
- (id)initWithChat:(WAChat *)chat;
- (void)sendImageNow:(UIImage *)img;    // send a photo into this chat (the list's camera button)
@end
