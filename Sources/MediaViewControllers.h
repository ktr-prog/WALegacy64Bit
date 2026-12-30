#import <UIKit/UIKit.h>

@interface MediaOverviewViewController : UICollectionViewController
@end

// Swipe left/right through several photos (album), each one zoomable; "Salva" saves the one on screen.
// A frame of a video file as a picture (longest side maxSide px), made in the background and kept; done on the main thread.
void WAVideoPoster(NSString *path, CGFloat maxSide, void (^done)(UIImage *img));

@interface PhotoPagerViewController : UIViewController
- (id)initWithImages:(NSArray *)images index:(NSUInteger)index;
// photos AND videos of an album: videos[i] is the video file (or NSNull for a photo); a video page shows its picture with a
// play button and plays full screen (never shrunk into the bubble). autoplay: the starting page plays at once if it is a video.
- (id)initWithImages:(NSArray *)images index:(NSUInteger)index videos:(NSArray *)videos autoplay:(BOOL)autoplay;
@end

@interface PhotoViewerViewController : UIViewController
- (id)initWithImage:(UIImage *)image;
- (void)setDisplayImage:(UIImage *)image;         // swap in a sharper picture (a video's real frame)
@property (nonatomic, copy) NSString *caption;
@end

// Local camera + microphone "call" test screen. Real WebRTC is not part of the iOS 6 SDK;
// a WebRTC library and a signalling server would plug in here.
@interface CallViewController : UIViewController
@property (nonatomic, copy) NSString *callId;        // set for a REAL incoming call (signalling only: no audio on iOS 6)
@property (nonatomic, copy) NSString *callCreator;
- (id)initWithName:(NSString *)name video:(BOOL)video incoming:(BOOL)incoming;   // incoming: ringtone + slide to answer / decline
- (id)initWithName:(NSString *)name video:(BOOL)video;   // voice call = audio only; video call = portrait-locked camera
@end
