#import <UIKit/UIKit.h>
#import "WAModels.h"

// Grid of the saved stickers (original WebP files). completion gets the WebP path and the PNG preview path.
@interface WAStickerPickerViewController : UIViewController
@property (nonatomic, copy) void (^completion)(NSString *rawPath, NSString *pngPath);
@end

// Contact / group info screen opened by the (i) button in a chat.
@interface ContactInfoViewController : UITableViewController
- (id)initWithChat:(WAChat *)chat;
@end

// Chat wallpaper chooser: 8 built-in backgrounds + photo library. chatId nil = default for every chat.
@interface WAWallpaperViewController : UITableViewController
- (id)initWithChatId:(NSString *)chatId;
@end

// Photos shared in one chat.
@interface ChatMediaViewController : UICollectionViewController
- (id)initWithChat:(WAChat *)chat;
@end

// 24-hour status updates: view contacts' photo statuses, post your own.
@interface StatusStoriesViewController : UITableViewController
@end

// Snapchat-style editor: draw / write text over a photo, then post it as a 24h status.
@interface StatusEditorViewController : UIViewController
@property (nonatomic, copy) void (^completion)(UIImage *finalImage);
- (id)initWithImage:(UIImage *)image;
@end

// Full-screen story player: segmented progress bars, 5 s per status, tap right/left to move on/back,
// closes by itself after the last one.
@interface StatusPlayerViewController : UIViewController
- (id)initWithStatuses:(NSArray *)statuses startIndex:(NSUInteger)start;
@end
