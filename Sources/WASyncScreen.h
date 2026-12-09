#import <UIKit/UIKit.h>

// First-run "Syncing Server..." screen (linen background, phone -> cloud animation). Used by the pairing flow and as overlay of the chat list during the initial sync.
@interface WASyncScreenView : UIView
@property (nonatomic, assign) BOOL showsTitleBar;      // draws its own dark title bar (use when there is no navigation bar)
- (void)setDetail:(NSString *)text;                    // what is happening right now (e.g. "120 chat · 3400 messaggi")
@end

NSArray *WAFeatureSlides(void);
