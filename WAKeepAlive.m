#import "WAKeepAlive.h"
#import "WAModels.h"
#import "WAPairing.h"
#import <AVFoundation/AVFoundation.h>
#import <UIKit/UIKit.h>

@interface WAKeepAlive () <AVAudioPlayerDelegate>
@end

@implementation WAKeepAlive
static AVAudioPlayer *sPlayer = nil;
static NSTimer *sWatch = nil;
static WAKeepAlive *sSelf = nil;
static BOOL sWanted = NO;

+ (BOOL)enabled { return [WASettings flag:@"keepAlive" def:YES]; }

// One second of digital silence (8 kHz, mono, 16 bit) written once into the caches folder.
+ (NSString *)silencePath {
  NSString *p = [NSTemporaryDirectory() stringByAppendingPathComponent:@"wa_silence.wav"];
  if ([[NSFileManager defaultManager] fileExistsAtPath:p]) return p;
  uint32_t rate = 8000, n = rate, dataLen = n * 2, riff = 36 + dataLen, fmtLen = 16, br = rate * 2;
  uint16_t pcm = 1, ch = 1, align = 2, bits = 16;
  NSMutableData *d = [NSMutableData data];
  [d appendBytes:"RIFF" length:4]; [d appendBytes:&riff length:4]; [d appendBytes:"WAVEfmt " length:8]; [d appendBytes:&fmtLen length:4];
  [d appendBytes:&pcm length:2]; [d appendBytes:&ch length:2]; [d appendBytes:&rate length:4]; [d appendBytes:&br length:4]; [d appendBytes:&align length:2]; [d appendBytes:&bits length:2];
  [d appendBytes:"data" length:4]; [d appendBytes:&dataLen length:4];
  [d appendData:[NSMutableData dataWithLength:dataLen]];
  [d writeToFile:p atomically:YES];
  return p;
}

+ (void)start {
  if (![self enabled] || ![WAPairing hasStoredLogin]) return;
  sWanted = YES;
  if (!sSelf) sSelf = [[WAKeepAlive alloc] init];
  [sSelf begin];
}
+ (void)stop {
  sWanted = NO;
  [sWatch invalidate]; sWatch = nil;
  if (sPlayer) { [sPlayer stop]; sPlayer = nil; }
  // give the audio session back: the normal playback category (voice notes, calls) is set again by the screens that need it
  [[AVAudioSession sharedInstance] setActive:NO error:NULL];
}

- (void)begin {
  if (sPlayer && sPlayer.playing) return;
  AVAudioSession *s = [AVAudioSession sharedInstance];
  NSError *e = nil;
  if ([s respondsToSelector:@selector(setCategory:withOptions:error:)]) [s setCategory:AVAudioSessionCategoryPlayback withOptions:AVAudioSessionCategoryOptionMixWithOthers error:&e];   // never stops the user's music
  else [s setCategory:AVAudioSessionCategoryPlayback error:&e];
  [s setActive:YES error:NULL];
  NSURL *u = [NSURL fileURLWithPath:[WAKeepAlive silencePath]];
  sPlayer = [[AVAudioPlayer alloc] initWithContentsOfURL:u error:&e];
  if (!sPlayer) { [WAPairing appendLog:@"background: silent audio not started"]; return; }
  sPlayer.delegate = self; sPlayer.numberOfLoops = -1; sPlayer.volume = 0.0;
  [sPlayer prepareToPlay]; [sPlayer play];
  [WAPairing appendLog:@"background: connection kept alive"];
  [sWatch invalidate];
  sWatch = [NSTimer scheduledTimerWithTimeInterval:45 target:self selector:@selector(check) userInfo:nil repeats:YES];
}

// Every 45 s: restart the sound if something (a phone call, another app) stopped it, and make sure the connection is up.
- (void)check {
  if (!sWanted) return;
  if (!sPlayer || !sPlayer.playing) { sPlayer = nil; [self begin]; }
  if (![[WAPairing live] isConnected]) [[WAPairing live] kick];
}
- (void)audioPlayerBeginInterruption:(AVAudioPlayer *)p {}
- (void)audioPlayerEndInterruption:(AVAudioPlayer *)p { if (sWanted) { [[AVAudioSession sharedInstance] setActive:YES error:NULL]; [p play]; } }
- (void)audioPlayerEndInterruption:(AVAudioPlayer *)p withOptions:(NSUInteger)o { [self audioPlayerEndInterruption:p]; }
- (void)audioPlayerDidFinishPlaying:(AVAudioPlayer *)p successfully:(BOOL)f { if (sWanted) { sPlayer = nil; [self begin]; } }
@end
