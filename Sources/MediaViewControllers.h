#import <UIKit/UIKit.h>

@interface MediaOverviewViewController : UICollectionViewController
@end

// Swipe left/right through several photos (album), each one zoomable; "Salva" saves the one on screen.
@interface PhotoPagerViewController : UIViewController
- (id)initWithImages:(NSArray *)images index:(NSUInteger)index;
@end

@interface PhotoViewerViewController : UIViewController
- (id)initWithImage:(UIImage *)image;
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
