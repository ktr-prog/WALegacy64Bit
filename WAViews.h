#import <AVKit/AVKit.h>
#import <UIKit/UIKit.h>
#import "WAModels.h"

// Audio bubble content: thumbnail with mic badge, play / download button, progress bar with knob, "0:00 / 0:01".
@interface WAAudioView : UIView
+ (CGFloat)heightForMessage:(WAMessage *)m;
+ (CGFloat)widthForMessage:(WAMessage *)m;
+ (void)extractMetadata:(NSURL *)url intoMessage:(WAMessage *)m;   // reads ID3 tags via AVFoundation
- (id)initWithMessage:(WAMessage *)m;
@property (nonatomic, copy) NSString *thumbName;      // name used for the round-rect avatar on the left
- (void)stop;
+ (void)stopCurrent;                                     // stops whatever voice note is playing (before recording a new one)
@end

BOOL WAIsClipped(WAMessage *m);                  // long text still collapsed ("Continua a leggere")
NSString *WAClipText(WAMessage *m, NSString *t);

@interface WAMessageCell : UITableViewCell
+ (CGFloat)heightForMessage:(WAMessage *)m width:(CGFloat)w;
- (void)configure:(WAMessage *)m width:(CGFloat)w;
- (BOOL)reactionHitAtPoint:(CGPoint)p inView:(UIView *)v;
- (int)tileIndexAtPoint:(CGPoint)p inView:(UIView *)table;     // album tile under a point (table coordinates), or -1
@end

// Animated "sta scrivendo..." bubble (incoming = left, outgoing = right).
@interface WATypingView : UIView
- (id)initWithWidth:(CGFloat)w outgoing:(BOOL)out;
@end

@interface WAVideoPlayer : UIViewController
+ (void)play:(NSString *)path from:(UIViewController *)vc;
+ (void)play:(NSString *)path message:(WAMessage *)m title:(NSString *)title from:(UIViewController *)vc;
@end
extern AVPlayer *gInlinePlayer;            // a video swiped away while playing goes on inside its bubble
extern __weak WAMessage *gInlineMsg;
extern NSString *const WAInlineVideoChanged;
void WAStopInlineVideo(void);
void WAStartInlineVideo(WAMessage *m, NSString *path, NSString *title);   // first tap on a video: it plays inside its bubble
void WASetVideoWanted(BOOL on);

void WASeedLinkPreview(NSString *url, NSString *title, NSString *desc, NSData *jpeg);   // the preview the sender's phone already made
