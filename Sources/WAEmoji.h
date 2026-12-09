#import <UIKit/UIKit.h>

// Custom emoji keyboard (used as the text field's inputView).
@protocol WAEmojiPanelDelegate <NSObject>
- (void)emojiPanel:(id)panel didPick:(NSString *)emoji;
- (void)emojiPanelDidDelete:(id)panel;
@end

@interface WAEmojiPanel : UIView
@property (nonatomic, assign) id<WAEmojiPanelDelegate> delegate;
- (id)initWithWidth:(CGFloat)w;
@end
