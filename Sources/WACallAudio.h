// WACallAudio: call audio for iOS 6 / armv7.
//   AVAudioSession (PlayAndRecord + VoiceChat) -> Voice-Processing I/O Audio Unit (hardware echo cancellation, noise suppression, AGC)
//   16 kHz mono 16-bit  ->  Opus (VoIP mode, 16 kbit/s, 20 ms frames, in-band FEC, complexity 3 so an A5 stays cool)
//   Receive side: small reorder/jitter buffer with Opus packet-loss concealment.
#import <Foundation/Foundation.h>

@interface WACallAudio : NSObject
@property (nonatomic, copy) void (^onEncoded)(NSData *opusFrame, uint32_t rtpTimestamp);   // one 20 ms frame, called on the audio queue
@property (nonatomic, assign) BOOL muted;
@property (nonatomic, readonly) BOOL running;
- (BOOL)start;
- (void)stop;
- (void)receiveOpus:(NSData *)frame seq:(uint16_t)seq;                                       // any thread
- (void)setSpeaker:(BOOL)on;
@end
