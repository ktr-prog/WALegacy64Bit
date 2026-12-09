#import <UIKit/UIKit.h>

// Small vector-drawn icons (no image assets needed).
@interface WAIcons : NSObject
// Inline media icons shown before the preview text in the chat list (gray, ~14pt).
+ (UIImage *)cameraIcon;
+ (UIImage *)videoIcon;
+ (UIImage *)micIcon;
+ (UIImage *)pinIcon;
// Emoji toggle inside the text field: smiley, or a keyboard when the emoji panel is open.
+ (UIImage *)emojiButton:(BOOL)showKeyboard;
// iOS 6 grouped-table row tiles (29x29 rounded square with a white glyph).
// 0 About, 1 Chats, 2 Sync, 3 Cloud, 4 Feedback, 5 WA Legacy, 6 Media, 7 Notifications, 8 Blocked, 9 Info
+ (UIImage *)rowIcon:(int)which;
// White glyphs for the Contact Info quick-action buttons: 0 call, 1 video, 2 mute (drawn in WhatsApp blue).
+ (UIImage *)actionGlyph:(int)which;
@end
