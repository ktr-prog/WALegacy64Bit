#import <UIKit/UIKit.h>
#import "WAModels.h"

@interface ChatViewController : UIViewController
- (id)initWithChat:(WAChat *)chat;
- (void)sendImageNow:(UIImage *)img;
+ (UIImage *)peekImageForChat:(WAChat *)chat size:(CGSize)size inView:(UIView *)host;   // the long-press preview    // send a photo into this chat (the list's camera button)
@end
