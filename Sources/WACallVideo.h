// WACallVideo: video for calls on iOS 6 / armv7, tuned for A5/A6 CPUs.
//   Capture: AVCaptureVideoDataOutput (BGRA) on a session the call screen already owns, 10 fps, longest side 192 px
//   Codec:   JPEG per frame (ImageIO), ~4-7 kB per frame = 40-70 kbit/s. iOS 6 has no public H.264 encoder API (VideoToolbox is private until iOS 8);
//            x264 in software could replace this stage later without touching the rest (packetizer / transport are codec-agnostic).
//   Render:  decoded CGImage assigned to a plain CALayer's contents (composited by the GPU, no UIView drawRect redraws)
#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>

@interface WACallVideo : NSObject <AVCaptureVideoDataOutputSampleBufferDelegate>
@property (nonatomic, copy) void (^onPacket)(NSData *payload, uint32_t rtpTimestamp, BOOL marker);   // one RTP payload (<= 1000 bytes), capture queue
@property (nonatomic, readonly) CALayer *remoteLayer;                                                  // add it to the call screen; updated on the main queue
- (void)attachToSession:(AVCaptureSession *)session;
- (void)detach;
- (void)receivePacket:(NSData *)payload timestamp:(uint32_t)ts marker:(BOOL)marker;                    // from the network queue
@end
