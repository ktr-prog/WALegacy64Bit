#import <UIKit/UIKit.h>
#import "WAModels.h"

@interface WASplitContainer : UIViewController
@property (nonatomic, strong) UIViewController *master, *detail;
@property (nonatomic, assign) BOOL full;
- (id)initWithMaster:(UIViewController *)m detail:(UIViewController *)d;
- (void)setFull:(BOOL)f animated:(BOOL)anim;
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate, UISplitViewControllerDelegate>
@property (strong, nonatomic) UIWindow *window;
@property (strong, nonatomic) UITabBarController *tabs;
@property (strong, nonatomic) UINavigationController *detailNav;
@property (strong, nonatomic) UIViewController *split;     // iPad only: WASplitContainer (list + chat)
@property (nonatomic, assign) BOOL fullChat;               // iPad: chat shown full screen (chat list hidden)
- (void)toggleFullScreenChat;
- (void)openChat:(WAChat *)chat;
- (void)showEmptyDetail;   // iPad: blank detail pane (e.g. after the open chat was deleted)
- (void)pushChat:(WAChat *)chat;
@end
