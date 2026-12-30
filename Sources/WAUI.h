#import <UIKit/UIKit.h>
#import "WAModels.h"

#define WA_RGB(r,g,b) [UIColor colorWithRed:(r)/255.0 green:(g)/255.0 blue:(b)/255.0 alpha:1.0]

// Runtime translation: looks the (English or Italian) source text up in lang_xx.plist for the iPhone language.
FOUNDATION_EXPORT NSString *WAT(NSString *s);

@interface WAUI : NSObject
+ (UIColor *)navTint;
+ (void)darkOverscrollFor:(UITableView *)tv;      // dark area above the content, so pulling the list down does not reveal a pale gap
+ (void)applyThemeEverywhere;          // recolours every navigation bar (also the iPad split view panes) and tells open screens to redraw: "WAThemeChanged"
+ (NSArray *)navColorNames;
+ (UIColor *)linen;
+ (UIColor *)darkLinen;
+ (UIImage *)bubbleOutgoing;
+ (NSArray *)bubbleColorNames;
+ (UIImage *)bubbleIndex:(int)i outgoing:(BOOL)out;
+ (UIImage *)bubbleIndex:(int)i outgoing:(BOOL)out round:(BOOL)round;     // bubble image for a given colour preset (used by the picker preview)
+ (UIImage *)trashIcon:(CGFloat)size color:(UIColor *)color;    // drawn trash can (the emoji is not in the iOS 6 font)
+ (int)bubbleColorIndexOutgoing:(BOOL)out;
+ (void)setCurrentChat:(NSString *)cid;                  // the chat on screen: its own bubble colours (if any) override the global ones
+ (int)chatBubbleIndex:(NSString *)cid outgoing:(BOOL)out;   // -1 = default
+ (void)setChatBubbleIndex:(int)i outgoing:(BOOL)out forChat:(NSString *)cid;
+ (void)setBubbleColorIndex:(int)i outgoing:(BOOL)out;
+ (UIImage *)bubbleIncoming;
+ (CGFloat)tailWidth;                         // extra width a bubble image reserves for its tail
+ (UIImage *)sendButtonImage;                 // glossy blue pill with paper airplane
+ (UIImage *)micImageActive:(BOOL)active;     // microphone glyph (red while recording)
+ (UIView *)titleViewWithText:(NSString *)text; // navigation-bar header with the app icon
+ (UIImage *)avatarForName:(NSString *)name size:(CGFloat)size;
+ (UIImage *)tabIcon:(int)which;
+ (UIImage *)scaled:(UIImage *)img max:(CGFloat)m;
+ (NSString *)clock:(NSDate *)d;
+ (void)alert:(NSString *)msg;
+ (CGFloat)fs:(CGFloat)size;                  // font size, enlarged a little on iPad
+ (UIColor *)chatWallpaper;                   // tiled doodle pattern behind the chat bubbles
+ (UIImage *)ticksForState:(WAMsgState)state; // clock / 1 grey tick / 2 grey ticks / 2 blue ticks
+ (UIImage *)pillImage;                       // stretchable pill background for the input field
+ (UIImage *)attachButtonImage;
+ (UIImage *)stickerButtonImage;                                  // custom sticker button next to the send arrow               // round button with up arrow (left of the input pill)
+ (UIImage *)navIcon:(int)which;              // 0 voice call, 1 video call, 2 info (white, for the navigation bar)
+ (NSString *)listDate:(NSDate *)d;           // chat list: time / Yesterday / weekday / dd/MM/yyyy
+ (NSString *)lastSeen:(NSDate *)d;
+ (UIImage *)unsupportedIcon;
+ (UIImage *)playBadge;
+ (UIImage *)mediaPlaceholderSize:(CGSize)sz;                       // round play triangle drawn over video thumbnails
+ (UIImage *)glossyButtonTop:(UIColor *)top bottom:(UIColor *)bottom border:(UIColor *)border;
+ (UIButton *)glossyButton:(NSString *)title top:(UIColor *)top bottom:(UIColor *)bottom border:(UIColor *)border frame:(CGRect)f;
+ (UIImage *)panelImage;
+ (UIImage *)mapPlaceholderSize:(CGSize)sz;           // "last seen today at 12:34"
// Draws a vertical gradient into the current graphics context (colours must be RGB).
+ (void)fillRect:(CGRect)r top:(UIColor *)t bottom:(UIColor *)b;
@end
void WACheckForUpdate(BOOL force);              // asks the project site if a newer WALegacy build (or a new WhatsApp web version) exists; alerts the user
void WASetRevision(int rev);                    // WhatsApp web revision announced by the site (fixes 405 without a new build)
BOOL WAFlatUIKit(void);                         // YES on iOS 7+ when UIKit would use the flat look
void WAInstallClassicLook(void);                // the iMessage look: true black, green, translucent glass bars
UIColor *WAGreen(void);
UIColor *WAIncomingGray(void);
UIColor *WASecondaryText(void);
UIView *WAGlassView(CGRect frame, CGFloat radius);
BOOL WAIsSlowDevice(void);
UIView *WAGlassContent(UIView *v);
UIImage *WARoundImage(UIImage *im, CGFloat pt);   // round picture, cached (no clipping needed)              // A7/A8 or 1 GB RAM: no live blur
UIButton *WAGlassButton(CGRect frame, UIImage *glyph);
UIColor *WABrandGreen(void);
int WAAccentIndex(void);                 // preset 0..7, or -1 for a custom colour
uint32_t WAAccentRGB(void);
void WASetAccentRGB(uint32_t rgb);
UIColor *WAAccentTone(CGFloat t);
NSHashTable *WAAccentViews(void);         // views whose layer background is the accent (recoloured on change)         // accent towards white (t>0) or black (t<0)
void WASetAccentIndex(int i);
NSArray *WAAccentNames(void);
UIColor *WAAccentSwatch(int i);
UIImage *WAGlyph(NSString *name, CGFloat size, UIColor *color);
UIImage *WASendGlyph(CGFloat size);
UIImage *WAMessageBubble(UIColor *fill, BOOL right);
extern BOOL gWARecording;                                   // a voice note is being recorded: no incoming-message sounds
@interface WAUI (Emoji)
+ (NSString *)emojiNamed:(NSString *)s;  // emoji iOS 12 cannot draw -> "(loudly crying face)" (for notifications)
+ (NSString *)emojiFix:(NSString *)s;     // emoji newer than iOS 6 -> the nearest one iOS 6 can draw (no more empty squares)
+ (NSString *)plainFromEmojiAttributed:(NSAttributedString *)a;
+ (NSAttributedString *)emojiAttributed:(NSString *)text font:(UIFont *)font color:(UIColor *)color;   // newer emoji as Twemoji pictures (nil: none needed)
@end

void WALayoutTabCapsule(UITabBar *tb);   // the floating tab capsule: same gap to the bottom as the chat input
UIView *WATitleHeader(NSString *title, UIView *below, CGFloat width);   // a big title that scrolls away with the list (no bar)
void WATopShade(UIViewController *vc, BOOL show);                     // black fade under the status bar while a bar-less list scrolls
UIButton *WATitleHeaderButton(UIView *header, NSString *title, id target, SEL action);   // green text button on the right of the big title
void WASetTabReserve(UITabBar *tb, CGFloat r);   // (unused now: the search button always sits beside the capsule)
// The WhatsApp (iOS 26) tab bar, drawn by us on top of the (invisible) system bar: a glass capsule with icon + label tabs,
// a pill behind the chosen one, a green count badge, and a round search button beside it.
@interface WAFloatTabBar : UIView
- (id)initWithController:(UITabBarController *)tbc titles:(NSArray *)titles icons:(NSArray *)icons;
- (void)layoutInTabBar;      // call from the tab bar controller's viewDidLayoutSubviews
- (void)refresh;             // selection changed
- (void)setAvatar:(UIImage *)img;   // the "You" tab shows your photo (icon name @"@avatar")
@end
// WhatsApp's long-press menu: an optional preview card (e.g. the chat) and under it a glass list with icons (image names).
void WAShowContextMenu(UIView *host, UIView *preview, NSArray *titles, NSArray *icons, NSInteger destructive, void (^pick)(NSInteger index));
UIImage *WATabImage(NSString *name, BOOL selected);   // white outline icon, filled when chosen (Resources/tab_*.png)
// A round button in the top row of a tab's header: slot -1 = left, 0 = rightmost, 1 = next to it. green = filled green disc.
UIButton *WAHeaderCircle(UIView *header, NSString *glyph, int slot, BOOL green, id target, SEL action);
// A small grey round button (e.g. beside a section title), size 34.
UIButton *WASmallCircle(NSString *glyph, CGRect frame, id target, SEL action);

@protocol WAHidesNavBar
- (BOOL)waHidesNavBar;   // view controllers that draw their own title (the nav bar stays hidden)
@end
void WAShowGlassMenu(UIView *host, CGRect anchor, NSArray *titles, void (^pick)(NSInteger index));   // frosted pop-up menu next to a button
NSArray *WANewEmoji(void);   // emoji iOS 12 lacks (Unicode 12+), for our own picker
