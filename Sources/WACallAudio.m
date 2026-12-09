#import "WACallAudio.h"
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <libkern/OSAtomic.h>
#include "opus.h"

#define kRate 16000
#define kFrame 320                    // 20 ms at 16 kHz
#define kRingCap 8192                 // power of two: 512 ms

typedef struct { int16_t buf[kRingCap]; volatile uint32_t r, w; } Ring;     // single producer / single consumer
static uint32_t RingAvail(Ring *g) { return g->w - g->r; }
static uint32_t RingPut(Ring *g, const int16_t *s, uint32_t n) {
  uint32_t fr = kRingCap - (g->w - g->r); if (n > fr) n = fr; uint32_t i;
  for (i = 0; i < n; i++) g->buf[(g->w + i) & (kRingCap - 1)] = s[i];
  OSMemoryBarrier(); g->w += n; return n;
}
static uint32_t RingGet(Ring *g, int16_t *d, uint32_t n) {
  uint32_t av = g->w - g->r; if (n > av) n = av; uint32_t i;
  for (i = 0; i < n; i++) d[i] = g->buf[(g->r + i) & (kRingCap - 1)];
  OSMemoryBarrier(); g->r += n; return n;
}
typedef struct { AudioUnit unit; Ring cap, play; volatile int muted; } AudioCtx;

static OSStatus MicCb(void *ref, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *ts, UInt32 bus, UInt32 frames, AudioBufferList *io) {
  AudioCtx *c = (AudioCtx *)ref; int16_t tmp[2048]; if (frames > 2048) return noErr;
  AudioBufferList bl; bl.mNumberBuffers = 1; bl.mBuffers[0].mNumberChannels = 1; bl.mBuffers[0].mDataByteSize = frames * 2; bl.mBuffers[0].mData = tmp;
  OSStatus s = AudioUnitRender(c->unit, flags, ts, 1, frames, &bl);
  if (s == noErr) { if (c->muted) memset(tmp, 0, frames * 2); RingPut(&c->cap, tmp, frames); }
  return s;
}
static OSStatus SpkCb(void *ref, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *ts, UInt32 bus, UInt32 frames, AudioBufferList *io) {
  AudioCtx *c = (AudioCtx *)ref; int16_t *out = (int16_t *)io->mBuffers[0].mData;
  uint32_t got = RingGet(&c->play, out, frames);
  if (got < frames) memset(out + got, 0, (frames - got) * 2);
  return noErr;
}

@implementation WACallAudio {
  AudioCtx *_ctx; OpusEncoder *_enc; OpusDecoder *_dec;
  dispatch_queue_t _q; dispatch_source_t _timer;
  NSMutableDictionary *_jit; uint16_t _next; BOOL _playing; int _plc; uint32_t _ts;
  BOOL _running; BOOL _speaker;
}
@synthesize onEncoded;
- (BOOL)running { return _running; }
- (void)setMuted:(BOOL)m { _muted = m; if (_ctx) _ctx->muted = m ? 1 : 0; }
@synthesize muted = _muted;

- (BOOL)start {
  if (_running) return YES;
  NSError *e = nil; AVAudioSession *s = [AVAudioSession sharedInstance];
  [s setCategory:AVAudioSessionCategoryPlayAndRecord error:&e];
  [s setMode:AVAudioSessionModeVoiceChat error:&e];                              // system echo canceller + telephony tuning
  [s setPreferredSampleRate:kRate error:&e];
  [s setPreferredIOBufferDuration:0.02 error:&e];
  if (![s setActive:YES error:&e]) return NO;
  [self setSpeaker:_speaker];

  int oe = 0;
  _enc = opus_encoder_create(kRate, 1, OPUS_APPLICATION_VOIP, &oe); if (!_enc || oe) return NO;
  opus_encoder_ctl(_enc, OPUS_SET_BITRATE(16000));
  opus_encoder_ctl(_enc, OPUS_SET_COMPLEXITY(3));
  opus_encoder_ctl(_enc, OPUS_SET_SIGNAL(OPUS_SIGNAL_VOICE));
  opus_encoder_ctl(_enc, OPUS_SET_INBAND_FEC(1));
  opus_encoder_ctl(_enc, OPUS_SET_PACKET_LOSS_PERC(10));
  _dec = opus_decoder_create(kRate, 1, &oe); if (!_dec || oe) return NO;

  _ctx = (AudioCtx *)calloc(1, sizeof(AudioCtx)); _ctx->muted = _muted ? 1 : 0;
  AudioComponentDescription d; memset(&d, 0, sizeof d); d.componentType = kAudioUnitType_Output; d.componentSubType = kAudioUnitSubType_VoiceProcessingIO; d.componentManufacturer = kAudioUnitManufacturer_Apple;
  AudioComponent comp = AudioComponentFindNext(NULL, &d);
  if (!comp) { d.componentSubType = kAudioUnitSubType_RemoteIO; comp = AudioComponentFindNext(NULL, &d); }      // no echo cancellation, but still a call
  if (!comp || AudioComponentInstanceNew(comp, &_ctx->unit) != noErr) return NO;
  UInt32 one = 1;
  AudioUnitSetProperty(_ctx->unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &one, sizeof one);
  AudioStreamBasicDescription f; memset(&f, 0, sizeof f);
  f.mSampleRate = kRate; f.mFormatID = kAudioFormatLinearPCM; f.mFormatFlags = kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked;
  f.mBitsPerChannel = 16; f.mChannelsPerFrame = 1; f.mFramesPerPacket = 1; f.mBytesPerFrame = 2; f.mBytesPerPacket = 2;
  AudioUnitSetProperty(_ctx->unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, &f, sizeof f);   // what the microphone side delivers
  AudioUnitSetProperty(_ctx->unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &f, sizeof f);    // what we feed the speaker side
  AURenderCallbackStruct cb;
  cb.inputProc = MicCb; cb.inputProcRefCon = _ctx;
  AudioUnitSetProperty(_ctx->unit, kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 0, &cb, sizeof cb);
  cb.inputProc = SpkCb; cb.inputProcRefCon = _ctx;
  AudioUnitSetProperty(_ctx->unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &cb, sizeof cb);
  if (AudioUnitInitialize(_ctx->unit) != noErr) return NO;
  if (AudioOutputUnitStart(_ctx->unit) != noErr) return NO;

  _jit = [NSMutableDictionary dictionary]; _playing = NO; _plc = 0; _ts = arc4random();
  _q = dispatch_queue_create("walegacy.callaudio", DISPATCH_QUEUE_SERIAL);
  _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _q);
  dispatch_source_set_timer(_timer, dispatch_time(DISPATCH_TIME_NOW, 0), 20 * NSEC_PER_MSEC, 2 * NSEC_PER_MSEC);
  dispatch_source_set_event_handler(_timer, ^{ [self tick]; });
  dispatch_resume(_timer);
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(interrupted:) name:AVAudioSessionInterruptionNotification object:nil];
  _running = YES;
  return YES;
}

- (void)interrupted:(NSNotification *)n {                                        // phone call, alarm, Siri...
  if (!_ctx) return;
  NSUInteger t = [[[n userInfo] objectForKey:AVAudioSessionInterruptionTypeKey] unsignedIntegerValue];
  if (t == AVAudioSessionInterruptionTypeBegan) AudioOutputUnitStop(_ctx->unit);
  else { [[AVAudioSession sharedInstance] setActive:YES error:nil]; AudioOutputUnitStart(_ctx->unit); }
}

- (void)setSpeaker:(BOOL)on {
  _speaker = on;
  [[AVAudioSession sharedInstance] overrideOutputAudioPort:on ? AVAudioSessionPortOverrideSpeaker : AVAudioSessionPortOverrideNone error:nil];
}

- (void)receiveOpus:(NSData *)frame seq:(uint16_t)seq {
  if (!_q || ![frame length]) return;
  dispatch_async(_q, ^{
    if (!self->_jit) return;
    if (self->_playing && (int16_t)(seq - self->_next) < 0) return;                // too late, its slot was already concealed
    [self->_jit setObject:frame forKey:[NSNumber numberWithUnsignedShort:seq]];
    if (!self->_playing && [self->_jit count] >= 3) {                              // pre-buffer 60 ms, then start at the oldest packet
      uint16_t best = seq; for (NSNumber *k in self->_jit) { uint16_t v = [k unsignedShortValue]; if ((int16_t)(v - best) < 0) best = v; }
      self->_next = best; self->_playing = YES;
    }
    if ([self->_jit count] > 16) { uint16_t best = seq; for (NSNumber *k in self->_jit) { uint16_t v = [k unsignedShortValue]; if ((int16_t)(v - best) < 0) best = v; }   // far behind: resync
      self->_next = best; for (NSNumber *k in [self->_jit allKeys]) if ((int16_t)([k unsignedShortValue] - best) < 0) [self->_jit removeObjectForKey:k]; }
  });
}

- (void)tick {
  if (!_ctx) return;
  int16_t pcm[kFrame]; unsigned char out[400];
  while (RingAvail(&_ctx->cap) >= kFrame) {                                        // microphone -> Opus
    RingGet(&_ctx->cap, pcm, kFrame);
    int n = opus_encode(_enc, pcm, kFrame, out, sizeof out);
    if (n > 1 && onEncoded) { onEncoded([NSData dataWithBytes:out length:n], _ts); }
    _ts += 960;                                                                    // Opus RTP clock is always 48 kHz (RFC 7587)
  }
  int made = 0;                                                                    // jitter buffer -> decoder -> speaker ring (keep ~60 ms queued)
  while (_playing && made < 3 && RingAvail(&_ctx->play) < kFrame * 3) {
    NSNumber *k = [NSNumber numberWithUnsignedShort:_next]; NSData *d = [_jit objectForKey:k]; int n;
    if (d) { [_jit removeObjectForKey:k]; n = opus_decode(_dec, [d bytes], (opus_int32)[d length], pcm, kFrame, 0); _plc = 0; _next++; }
    else {
      BOOL later = NO; for (NSNumber *o in _jit) if ((int16_t)([o unsignedShortValue] - _next) > 0) { later = YES; break; }
      if (!later && _plc > 5) { _playing = NO; [_jit removeAllObjects]; break; }       // silence for 100 ms: stop and pre-buffer again
      if (!later && [_jit count] == 0 && _plc > 0 && made) break;
      n = opus_decode(_dec, NULL, 0, pcm, kFrame, 0); _plc++; _next++;             // lost or late: Opus packet-loss concealment
    }
    if (n > 0) RingPut(&_ctx->play, pcm, (uint32_t)n);
    made++;
  }
}

- (void)stop {
  if (!_running && !_ctx) return;
  _running = NO;
  [[NSNotificationCenter defaultCenter] removeObserver:self];
  if (_timer) { dispatch_source_cancel(_timer); _timer = nil; }
  void (^fin)(void) = ^{                                                          // runs on the audio queue, so no tick can be in flight
    AudioCtx *c = self->_ctx; OpusEncoder *e = self->_enc; OpusDecoder *d = self->_dec;
    self->_ctx = NULL; self->_enc = NULL; self->_dec = NULL; self->_jit = nil;
    if (c) { AudioOutputUnitStop(c->unit); AudioUnitUninitialize(c->unit); AudioComponentInstanceDispose(c->unit); free(c); }
    if (e) opus_encoder_destroy(e);
    if (d) opus_decoder_destroy(d);
  };
  if (_q) dispatch_sync(_q, fin); else fin();
  _q = nil; self.onEncoded = nil;
  [[AVAudioSession sharedInstance] overrideOutputAudioPort:AVAudioSessionPortOverrideNone error:nil];
  [[AVAudioSession sharedInstance] setActive:NO withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation error:nil];   // iOS 6
}
@end
