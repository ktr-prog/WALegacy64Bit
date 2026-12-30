#import "WAIcons.h"
#import "WAViews.h"
#import "WAUI.h"
#import "WAMedia.h"
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <QuartzCore/QuartzCore.h>
#import <MapKit/MapKit.h>
#import <CommonCrypto/CommonDigest.h>
static void WATrackVideoLayer(AVPlayerLayer *l);
#import <MediaPlayer/MediaPlayer.h>
#import <AVKit/AVKit.h>

static WAAudioView *gCurrentAudio = nil;

@interface WAAudioView () <AVAudioPlayerDelegate>
@end

@implementation WAAudioView {
  WAMessage *_m;
  AVAudioPlayer *_player;
  NSTimer *_timer;
}

+ (CGFloat)heightForMessage:(WAMessage *)m {
  BOOL meta = [m.audioTitle length] || [m.audioArtist length] || [m.audioAlbum length];
  return 32 + (meta ? 48 : 0);
}
// Messages-style voice note: longer notes get a wider bubble.
+ (CGFloat)widthForMessage:(WAMessage *)m {
  BOOL meta = [m.audioTitle length] || [m.audioArtist length] || [m.audioAlbum length];
  if (meta) return 230;
  return floorf(168 + MIN(40.0, MAX(0.0, m.duration) * 1.5)) + (m.outgoing ? 22 : 0);    // room for the ticks on my own notes
}
+ (void)extractMetadata:(NSURL *)url intoMessage:(WAMessage *)m {
  AVURLAsset *a = [AVURLAsset URLAssetWithURL:url options:nil];
  for (AVMetadataItem *i in [a commonMetadata]) {
    NSString *k = [i commonKey];
    id v = [i value];
    if (![v isKindOfClass:[NSString class]]) continue;
    if ([k isEqualToString:AVMetadataCommonKeyTitle]) m.audioTitle = v;
    else if ([k isEqualToString:AVMetadataCommonKeyArtist]) m.audioArtist = v;
    else if ([k isEqualToString:AVMetadataCommonKeyAlbumName]) m.audioAlbum = v;
  }
  if (m.duration <= 0) {
    Float64 d = CMTimeGetSeconds([a duration]);
    if (d > 0 && d < 100000) m.duration = d;
  }
}

- (id)initWithMessage:(WAMessage *)m {
  self = [super initWithFrame:CGRectMake(0, 0, 250, [WAAudioView heightForMessage:m])];
  if (self) {
    _m = m;
    self.backgroundColor = [UIColor clearColor];
    UITapGestureRecognizer *t = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped:)];
    [self addGestureRecognizer:t];
  }
  return self;
}

- (NSURL *)audioURL {
  NSString *p = _m.audioPath;
  if ([p hasPrefix:@"ipod-library:"] || [p hasPrefix:@"http"]) return [NSURL URLWithString:p];
  return [NSURL fileURLWithPath:p];
}

// Tap on the round button = play / pause; tap on the bar = seek.
// 1x -> 1.5x -> 2x -> 1x, applied live to the player and remembered on the message.
- (void)cycleSpeed {
  float s = _m.audioSpeed > 0 ? _m.audioSpeed : 1;
  s = (s < 1.2f) ? 1.5f : (s < 1.7f ? 2.0f : 1.0f);
  _m.audioSpeed = s;
  if (_player) { _player.enableRate = YES; _player.rate = s; }
  [self setNeedsDisplay];
}
- (NSString *)speedText {
  float s = _m.audioSpeed > 0 ? _m.audioSpeed : 1;
  return s < 1.2f ? @"1x" : (s < 1.7f ? @"1,5x" : @"2x");
}

- (void)tapped:(UITapGestureRecognizer *)g {
  CGPoint p = [g locationInView:self];
  CGFloat w = self.bounds.size.width;
  if (_m.outgoing) w -= 22;
  if (p.y < 34 && p.x > w - 60 && _player) { [self cycleSpeed]; return; }            // tap on the time: 1x / 1.5x / 2x
  CGFloat x0 = 38, x1 = w - 62;
  if (p.x >= x0 && p.x <= x1 && p.y < 34 && _player) {                   // tap on the waveform: jump there
    CGFloat f = MAX(0, MIN(1, (p.x - x0) / MAX(1, x1 - x0)));
    _player.currentTime = f * _player.duration;
    [self setNeedsDisplay];
    return;
  }
  [self toggle];
}

- (void)toggle {
  if (![_m.audioPath length]) { [WAUI alert:WAT(@"This voice message has not been downloaded.")]; return; }
  if (_player && _player.playing) { [_player pause]; [_timer invalidate]; _timer = nil; [self publishNowPlaying]; [self setNeedsDisplay]; return; }
  { AVAudioSession *as = [AVAudioSession sharedInstance];                         // plays on with the screen locked / the app in the background
    [as setCategory:AVAudioSessionCategoryPlayback error:NULL]; [as setActive:YES error:NULL];
    [[UIApplication sharedApplication] beginReceivingRemoteControlEvents]; }
  if (!_player) {
    NSError *err = nil;
    _player = [[AVAudioPlayer alloc] initWithContentsOfURL:[self audioURL] error:&err];
    if (!_player) { [WAUI alert:WAT(@"Impossibile riprodurre questo audio.")]; return; }
    _player.delegate = self;
    _player.enableRate = YES;                                   // must be set before prepareToPlay
    [_player prepareToPlay];
  }
  _player.rate = _m.audioSpeed > 0 ? _m.audioSpeed : 1.0f;
  if (gCurrentAudio && gCurrentAudio != self) [gCurrentAudio stop];
  gCurrentAudio = self;
  [_player play];
  [self publishNowPlaying];
  [_timer invalidate];
  _timer = [NSTimer timerWithTimeInterval:1.0 / 24.0 target:self selector:@selector(tick) userInfo:nil repeats:YES];
  [[NSRunLoop mainRunLoop] addTimer:_timer forMode:NSRunLoopCommonModes];   // keeps animating while the list scrolls
  [self setNeedsDisplay];
}

- (void)tick { [self setNeedsDisplay]; }

// Lock screen / Control Centre: the playing voice note shows up there and keeps playing with the app in the background.
- (void)publishNowPlaying {
  NSString *who = _m.outgoing ? WAT(@"You") : (self.thumbName ? self.thumbName : (_m.senderName ? _m.senderName : @"WhatsApp"));
  NSMutableDictionary *i = [NSMutableDictionary dictionary];
  [i setObject:([_m.audioTitle length] ? _m.audioTitle : WAT(@"Voice message")) forKey:MPMediaItemPropertyTitle];
  [i setObject:([_m.audioArtist length] ? _m.audioArtist : who) forKey:MPMediaItemPropertyArtist];
  if (_player) {
    [i setObject:[NSNumber numberWithDouble:_player.duration] forKey:MPMediaItemPropertyPlaybackDuration];
    [i setObject:[NSNumber numberWithDouble:_player.currentTime] forKey:MPNowPlayingInfoPropertyElapsedPlaybackTime];
    [i setObject:[NSNumber numberWithDouble:_player.playing ? _player.rate : 0] forKey:MPNowPlayingInfoPropertyPlaybackRate];
  }
  [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo = i;
  static BOOL wired;
  if (!wired) {
    wired = YES;
    MPRemoteCommandCenter *rc = [MPRemoteCommandCenter sharedCommandCenter];
    [rc.playCommand addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *e) { if (!gCurrentAudio) return MPRemoteCommandHandlerStatusNoActionableNowPlayingItem; [gCurrentAudio resume]; return MPRemoteCommandHandlerStatusSuccess; }];
    [rc.pauseCommand addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *e) { if (!gCurrentAudio) return MPRemoteCommandHandlerStatusNoActionableNowPlayingItem; [gCurrentAudio pauseOnly]; return MPRemoteCommandHandlerStatusSuccess; }];
    [rc.togglePlayPauseCommand addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *e) { if (!gCurrentAudio) return MPRemoteCommandHandlerStatusNoActionableNowPlayingItem; [gCurrentAudio toggle]; return MPRemoteCommandHandlerStatusSuccess; }];
    if (@available(iOS 9.1, *)) [rc.changePlaybackPositionCommand addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *e) {
      if (!gCurrentAudio) return MPRemoteCommandHandlerStatusNoActionableNowPlayingItem;
      [gCurrentAudio seekTo:((MPChangePlaybackPositionCommandEvent *)e).positionTime]; return MPRemoteCommandHandlerStatusSuccess; }];
  }
}
- (void)resume { if (_player && !_player.playing) [self toggle]; else if (!_player) [self toggle]; }
- (void)pauseOnly { if (_player.playing) [self toggle]; }
- (void)seekTo:(NSTimeInterval)t { if (_player) { _player.currentTime = MAX(0, MIN(_player.duration, t)); [self publishNowPlaying]; [self setNeedsDisplay]; } }
+ (void)stopCurrent { [gCurrentAudio stop]; gCurrentAudio = nil; }

- (void)stop {
  [_player stop]; _player.currentTime = 0;
  if (gCurrentAudio == self) [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo = nil;
  [_timer invalidate]; _timer = nil;
  [self setNeedsDisplay];
}

- (void)audioPlayerDidFinishPlaying:(AVAudioPlayer *)p successfully:(BOOL)flag {
  [self stop];
  if (_m.viewOnce && !_m.outgoing && [_m.audioPath length]) {                 // heard once: the voice note disappears
    [[NSFileManager defaultManager] removeItemAtPath:[self audioURL].path error:NULL];
    _m.audioPath = nil; _m.mediaFile = nil; _m.kind = WAKindText; _m.text = WAT(@"\u2460  Vocale ascoltato"); _m.viewOnce = NO; _m.audioView = nil;
    [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:nil];
  }
}

// Messages look: a round play button, the waveform, the time (00:02). Compact, one line.
- (void)drawRect:(CGRect)rect {
  CGContextRef c = UIGraphicsGetCurrentContext();
  CGFloat w = self.bounds.size.width - (_m.outgoing ? 22 : 0), mid = 16;
  NSTimeInterval dur = _player ? _player.duration : _m.duration;
  NSTimeInterval cur = _player ? _player.currentTime : 0;
  CGFloat prog = dur > 0 ? MIN(1.0, cur / dur) : 0;
  BOOL playing = _player && _player.playing;
  BOOL downloaded = [_m.audioPath length] > 0;
  UIColor *disc = _m.outgoing ? [UIColor whiteColor] : [UIColor colorWithWhite:1 alpha:0.92f], *glyph = _m.outgoing ? WAGreen() : WA_RGB(38, 38, 41);   // others' notes: white button, dark arrow
  UIColor *on = [UIColor whiteColor], *off = [UIColor colorWithWhite:1 alpha:0.45f];

  CGRect pc = CGRectMake(0, mid - 14, 28, 28);
  [disc setFill]; CGContextFillEllipseInRect(c, pc);
  [glyph setFill]; [glyph setStroke];
  if (!downloaded) {
    UIBezierPath *ar = [UIBezierPath bezierPath]; ar.lineWidth = 2; ar.lineCapStyle = kCGLineCapRound; ar.lineJoinStyle = kCGLineJoinRound;
    [ar moveToPoint:CGPointMake(14, mid - 6)]; [ar addLineToPoint:CGPointMake(14, mid + 5)];
    [ar moveToPoint:CGPointMake(10, mid + 1.5f)]; [ar addLineToPoint:CGPointMake(14, mid + 5.5f)]; [ar addLineToPoint:CGPointMake(18, mid + 1.5f)]; [ar stroke];
  } else if (playing) {
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(9.5f, mid - 6, 3.2f, 12) cornerRadius:1] fill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(15.3f, mid - 6, 3.2f, 12) cornerRadius:1] fill];
  } else {
    UIBezierPath *t = [UIBezierPath bezierPath]; t.lineJoinStyle = kCGLineJoinRound; t.lineWidth = 1.5f;
    [t moveToPoint:CGPointMake(11, mid - 6.5f)]; [t addLineToPoint:CGPointMake(11, mid + 6.5f)]; [t addLineToPoint:CGPointMake(20.5f, mid)]; [t closePath]; [t fill]; [t stroke];
  }

  int shown = (int)ceil(playing || cur > 0 ? MAX(0, dur - cur) : dur);
  NSString *ts = [NSString stringWithFormat:@"%02d:%02d", shown / 60, shown % 60];
  UIFont *tf = [UIFont monospacedDigitSystemFontOfSize:15 weight:UIFontWeightRegular];
  CGSize tsz = [ts sizeWithAttributes:[NSDictionary dictionaryWithObject:tf forKey:NSFontAttributeName]];
  [ts drawAtPoint:CGPointMake(w - 2 - tsz.width, mid - tsz.height / 2) withAttributes:[NSDictionary dictionaryWithObjectsAndKeys:tf, NSFontAttributeName, on, NSForegroundColorAttributeName, nil]];
  CGFloat x1 = w - 2 - tsz.width - 10;
  if (_player && _m.audioSpeed > 1.1f) {                                              // 1.5x / 2x shown only when on
    UIFont *sf = [UIFont systemFontOfSize:11 weight:UIFontWeightSemibold]; NSString *st = [self speedText];
    CGSize ss = [st sizeWithAttributes:[NSDictionary dictionaryWithObject:sf forKey:NSFontAttributeName]];
    CGRect sp = CGRectMake(x1 - ss.width - 10, mid - 9, ss.width + 10, 18);
    [[UIColor colorWithWhite:1 alpha:0.22f] setFill]; [[UIBezierPath bezierPathWithRoundedRect:sp cornerRadius:9] fill];
    [st drawAtPoint:CGPointMake(sp.origin.x + 5, CGRectGetMidY(sp) - ss.height / 2) withAttributes:[NSDictionary dictionaryWithObjectsAndKeys:sf, NSFontAttributeName, on, NSForegroundColorAttributeName, nil]];
    x1 = sp.origin.x - 6;
  }
  CGFloat x0 = 38, ww = MAX(20, x1 - x0);
  int n = (int)(ww / 3.5f), i;
  uint32_t seed = (uint32_t)[(_m.msgId ? _m.msgId : @"wa") hash] | 1;
  for (i = 0; i < n; i++) {
    seed = seed * 1103515245u + 12345u;
    CGFloat r = ((seed >> 16) & 0x7fff) / 32767.0f;
    CGFloat env = 0.35f + 0.65f * sinf((float)M_PI * (i + 0.5f) / n);
    CGFloat h = MAX(2, floorf((3 + 17 * r * r) * env));
    CGFloat x = x0 + i * 3.5f;
    [((x - x0) / ww <= prog && prog > 0 ? on : off) setFill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(x, mid - h / 2, 2, h) cornerRadius:1] fill];
  }

  // ID3 metadata (shared music files)
  CGFloat y = 36;
  if ([_m.audioTitle length]) { [_m.audioTitle drawInRect:CGRectMake(2, y, w - 4, 16) withAttributes:[NSDictionary dictionaryWithObjectsAndKeys:[UIFont boldSystemFontOfSize:13], NSFontAttributeName, on, NSForegroundColorAttributeName, nil]]; y += 16; }
  NSDictionary *sub = [NSDictionary dictionaryWithObjectsAndKeys:[UIFont systemFontOfSize:12], NSFontAttributeName, [UIColor colorWithWhite:1 alpha:0.7f], NSForegroundColorAttributeName, nil];
  if ([_m.audioArtist length]) { [_m.audioArtist drawInRect:CGRectMake(2, y, w - 4, 15) withAttributes:sub]; y += 15; }
  if ([_m.audioAlbum length]) [_m.audioAlbum drawInRect:CGRectMake(2, y, w - 4, 15) withAttributes:sub];
}
@end

#pragma mark - Location preview (MapKit snapshot, iOS 6 has no MKMapSnapshotter)

@interface WALocationPreview : NSObject <MKMapViewDelegate>
+ (void)loadForMessage:(WAMessage *)m;
@end

static NSMutableArray *gMapQueue = nil;
static WALocationPreview *gMapCurrent = nil;

@implementation WALocationPreview {
  MKMapView *_map;
  WAMessage *_msg;
  BOOL _done;
}

+ (void)loadForMessage:(WAMessage *)m {
  if (!m || m.mapRequested || m.image) return;
  m.mapRequested = YES;
  if (!gMapQueue) gMapQueue = [NSMutableArray array];
  [gMapQueue addObject:m];
  [self next];
}

+ (void)next {
  if (gMapCurrent || ![gMapQueue count]) return;
  WAMessage *m = [gMapQueue objectAtIndex:0];
  [gMapQueue removeObjectAtIndex:0];
  gMapCurrent = [[WALocationPreview alloc] init];
  [gMapCurrent start:m];
}

- (void)start:(WAMessage *)m {
  _msg = m;
  UIWindow *win = [[UIApplication sharedApplication] keyWindow];
  if (!win) { [self finish:YES]; return; }
  _map = [[MKMapView alloc] initWithFrame:CGRectMake(-420, 0, 400, 240)];   // off-screen but inside the window so tiles load
  _map.delegate = self; _map.userInteractionEnabled = NO;
  CLLocationCoordinate2D c = CLLocationCoordinate2DMake(m.latitude, m.longitude);
  _map.region = MKCoordinateRegionMakeWithDistance(c, 500, 500);
  [win insertSubview:_map atIndex:0];
  [self performSelector:@selector(timedOut) withObject:nil afterDelay:8.0];
}

- (void)timedOut { [self finish:YES]; }
- (void)mapViewDidFinishLoadingMap:(MKMapView *)mv { [self performSelector:@selector(snapshot) withObject:nil afterDelay:0.5]; }
- (void)mapViewDidFailLoadingMap:(MKMapView *)mv withError:(NSError *)e { [self finish:YES]; }
- (void)snapshot { [self finish:NO]; }

- (void)finish:(BOOL)placeholder {
  if (_done) return;
  _done = YES;
  [NSObject cancelPreviousPerformRequestsWithTarget:self];
  CGSize sz = CGSizeMake(200, 120);
  UIImage *img = nil;
  if (placeholder || !_map) {
    img = [WAUI mapPlaceholderSize:sz];
  } else {
    UIGraphicsBeginImageContextWithOptions(sz, YES, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGContextScaleCTM(c, sz.width / _map.bounds.size.width, sz.height / _map.bounds.size.height);
    [_map.layer renderInContext:c];
    CGContextScaleCTM(c, _map.bounds.size.width / sz.width, _map.bounds.size.height / sz.height);
    CGFloat px = sz.width / 2, py = sz.height / 2;            // pin drawn on top (annotations are not part of the layer render)
    [WA_RGB(210, 56, 48) setFill];
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(px - 8, py - 26, 16, 16)] fill];
    UIBezierPath *t = [UIBezierPath bezierPath];
    [t moveToPoint:CGPointMake(px - 7, py - 14)]; [t addLineToPoint:CGPointMake(px, py)]; [t addLineToPoint:CGPointMake(px + 7, py - 14)];
    [t fill];
    [[UIColor whiteColor] setFill];
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(px - 3, py - 21, 6, 6)] fill];
    img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
  }
  _map.delegate = nil;
  [_map removeFromSuperview]; _map = nil;
  if (_msg) _msg.image = img;
  gMapCurrent = nil;
  [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:nil];
  [WALocationPreview next];
}
@end


@interface WAPollView : UIView
@property (nonatomic, strong) WAMessage *message;
+ (CGFloat)heightForMessage:(WAMessage *)m width:(CGFloat)w;
@end
@implementation WAPollView
static const CGFloat kPollRow = 40, kPollFoot = 22;
+ (CGFloat)questionHeight:(WAMessage *)m width:(CGFloat)w {
  CGSize s = [(m.pollQuestion ? m.pollQuestion : @"") sizeWithFont:[UIFont boldSystemFontOfSize:[WAUI fs:15]] constrainedToSize:CGSizeMake(w, 400) lineBreakMode:NSLineBreakByWordWrapping];
  return ceilf(s.height);
}
+ (CGFloat)heightForMessage:(WAMessage *)m width:(CGFloat)w {
  return [self questionHeight:m width:w] + 24 + [m.pollOptions count] * kPollRow + kPollFoot;
}
- (id)initWithFrame:(CGRect)f {
  self = [super initWithFrame:f];
  if (self) { self.backgroundColor = [UIColor clearColor]; self.opaque = NO; self.contentMode = UIViewContentModeRedraw; [self addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped:)]]; }
  return self;
}
- (void)setMessage:(WAMessage *)m { _message = m; [self setNeedsDisplay]; }
- (void)counts:(int *)c total:(int *)tot mine:(int *)mine {
  NSUInteger n = [_message.pollOptions count], i; *tot = 0; *mine = -1;
  for (i = 0; i < n && i < 12; i++) c[i] = 0;
  for (NSString *k in _message.pollVotes) {
    NSArray *o = [[_message.pollVotes objectForKey:k] objectForKey:@"opts"];
    if ([o count]) (*tot)++;
    for (NSNumber *x in o) { int xi = [x intValue]; if (xi >= 0 && (NSUInteger)xi < n && xi < 12) c[xi]++; if ([k isEqualToString:@"me"]) *mine = xi; }
  }
}
- (void)tapped:(UITapGestureRecognizer *)g {
  CGFloat w = self.bounds.size.width, y = [g locationInView:self].y - ([WAPollView questionHeight:_message width:w] + 24);
  if (y < 0) return;
  int idx = (int)(y / kPollRow);
  if (idx >= 0 && (NSUInteger)idx < [_message.pollOptions count]) [[WAStore shared] voteOnPoll:_message option:idx];
}
- (void)drawRect:(CGRect)rect {
  if (!_message) return;
  CGFloat w = self.bounds.size.width; CGContextRef cx = UIGraphicsGetCurrentContext();
  int c[12], tot, mine; [self counts:c total:&tot mine:&mine];
  UIColor *ink = [UIColor colorWithWhite:0.1 alpha:1], *sub = [UIColor colorWithWhite:0.42 alpha:1];
  UIColor *green = [UIColor colorWithRed:0.18 green:0.66 blue:0.30 alpha:1], *blue = [UIColor colorWithRed:0.45 green:0.60 blue:0.80 alpha:1];
  CGFloat qh = [WAPollView questionHeight:_message width:w];
  [ink set]; [(_message.pollQuestion ? _message.pollQuestion : @"") drawInRect:CGRectMake(0, 0, w, qh) withFont:[UIFont boldSystemFontOfSize:[WAUI fs:15]] lineBreakMode:NSLineBreakByWordWrapping];
  [sub set]; [WAT(@"Seleziona un'opzione") drawInRect:CGRectMake(0, qh + 3, w, 16) withFont:[UIFont systemFontOfSize:12] lineBreakMode:NSLineBreakByTruncatingTail];
  NSUInteger i, n = [_message.pollOptions count]; CGFloat y = qh + 24;
  for (i = 0; i < n; i++, y += kPollRow) {
    BOOL sel = ((int)i == mine);
    CGRect rc = CGRectMake(0, y + 5, 20, 20);
    if (sel) { [green setFill]; [[UIBezierPath bezierPathWithOvalInRect:rc] fill];
      UIBezierPath *t = [UIBezierPath bezierPath]; [t moveToPoint:CGPointMake(5, y + 15.5)]; [t addLineToPoint:CGPointMake(9, y + 19.5)]; [t addLineToPoint:CGPointMake(15.5, y + 11)];
      t.lineWidth = 2.4; t.lineCapStyle = kCGLineCapRound; t.lineJoinStyle = kCGLineJoinRound; [[UIColor whiteColor] setStroke]; [t stroke]; }
    else { UIBezierPath *o = [UIBezierPath bezierPathWithOvalInRect:CGRectInset(rc, 1, 1)]; o.lineWidth = 1.6; [[UIColor colorWithWhite:0.62 alpha:1] setStroke]; [o stroke]; }
    [ink set]; [[_message.pollOptions objectAtIndex:i] drawInRect:CGRectMake(28, y + 5, w - 28 - 34, 20) withFont:[UIFont systemFontOfSize:[WAUI fs:15]] lineBreakMode:NSLineBreakByTruncatingTail];
    int cnt = i < 12 ? c[i] : 0;
    [sub set]; [[NSString stringWithFormat:@"%d", cnt] drawInRect:CGRectMake(w - 30, y + 6, 30, 18) withFont:[UIFont boldSystemFontOfSize:14] lineBreakMode:NSLineBreakByTruncatingTail alignment:NSTextAlignmentRight];
    CGRect track = CGRectMake(28, y + 29, w - 28, 6);
    [[UIColor colorWithWhite:0.0 alpha:0.10] setFill]; [[UIBezierPath bezierPathWithRoundedRect:track cornerRadius:3] fill];
    if (cnt > 0 && tot > 0) { CGRect fr = track; fr.size.width = MAX(6, floorf(track.size.width * cnt / tot)); [(sel ? green : blue) setFill]; [[UIBezierPath bezierPathWithRoundedRect:fr cornerRadius:3] fill]; }
  }
  (void)cx;
  [sub set]; NSString *foot = tot == 1 ? WAT(@"1 voto") : [NSString stringWithFormat:WAT(@"%d voti"), tot];
  [foot drawInRect:CGRectMake(0, y + 3, w, 16) withFont:[UIFont systemFontOfSize:12] lineBreakMode:NSLineBreakByTruncatingTail];
}
@end

// ---- Link preview (title, description, picture) fetched from the page's Open Graph tags; kept in memory.
@interface WALinkPreview : NSObject
+ (NSURL *)firstURL:(NSString *)text;
+ (NSArray *)linkResults:(NSString *)t;
+ (NSDictionary *)cachedFor:(NSURL *)u;      // nil if unknown / failed (never starts a download)
+ (NSDictionary *)infoFor:(NSURL *)u;        // like cachedFor, but starts the download when needed
+ (CGFloat)heightForText:(NSString *)t;
@end
@implementation WALinkPreview
static NSMutableDictionary *sLPInfo; static NSMutableSet *sLPBusy; static NSCache *sLPUrls; static int sLPActive;
static BOOL LPMayHaveLink(NSString *t) {          // cheap prefilter: the data detector is slow, only run it when a link is plausible
  if ([t length] < 5) return NO;
  static NSArray *hints; if (!hints) hints = [[NSArray alloc] initWithObjects:@"http", @"www.", @"://", @".com", @".it", @".org", @".net", @".io", @".me", @".co", @".app", @".dev", @".gl", @".ly", @".be", @".tv", @".xyz", @".info", @".eu", @".de", @".fr", @".es", @".uk", nil];
  NSString *l = [t lowercaseString]; NSUInteger i;
  for (i = 0; i < [hints count]; i++) if ([l rangeOfString:[hints objectAtIndex:i]].location != NSNotFound) return YES;
  return NO;
}
+ (NSArray *)linkResults:(NSString *)t {          // cached detector matches (http/https/other, no mailto)
  if (!LPMayHaveLink(t)) return nil;
  if (!sLPUrls) sLPUrls = [[NSCache alloc] init];
  id hit = [sLPUrls objectForKey:t]; if (hit) return [hit isKindOfClass:[NSArray class]] && [hit count] ? hit : nil;
  static NSDataDetector *dd; if (!dd) dd = [NSDataDetector dataDetectorWithTypes:NSTextCheckingTypeLink error:NULL];
  NSMutableArray *rs = [NSMutableArray array];
  for (NSTextCheckingResult *r in [dd matchesInString:t options:0 range:NSMakeRange(0, [t length])]) if (r.URL && ![[r.URL scheme] isEqualToString:@"mailto"]) [rs addObject:r];
  [sLPUrls setObject:rs forKey:t];
  return [rs count] ? rs : nil;
}
+ (NSURL *)firstURL:(NSString *)t {
  for (NSTextCheckingResult *r in [self linkResults:t]) {
    NSString *sc = [[r.URL scheme] lowercaseString];
    if ([sc isEqualToString:@"http"] || [sc isEqualToString:@"https"]) return r.URL;
  }
  return nil;
}
// Previews are kept on disk (Documents/Link Previews): title, text and picture are fetched once per link, not on every start.
static NSString *LPPath(NSString *key) {
  unsigned char dg[CC_SHA1_DIGEST_LENGTH]; NSData *kd = [key dataUsingEncoding:NSUTF8StringEncoding];
  CC_SHA1([kd bytes], (CC_LONG)[kd length], dg);
  NSMutableString *h = [NSMutableString string]; int i; for (i = 0; i < 10; i++) [h appendFormat:@"%02x", dg[i]];
  NSString *dir = [[WASettings documentsPath] stringByAppendingPathComponent:@"Link Previews"];
  [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
  return [dir stringByAppendingPathComponent:[h stringByAppendingString:@".plist"]];
}
static void LPDiskLoad(NSString *key) {
  if (!sLPInfo) { sLPInfo = [NSMutableDictionary dictionary]; sLPBusy = [NSMutableSet set]; }
  static BOOL watching; if (!watching) { watching = YES;                          // memory warning: previews leave memory, they come back from disk
    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidReceiveMemoryWarningNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *n) { [sLPInfo removeAllObjects]; }]; }
  if ([sLPInfo objectForKey:key]) return;
  NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:LPPath(key)];
  if (!d) return;
  NSDate *when = [d objectForKey:@"date"];
  BOOL empty = ![[d objectForKey:@"title"] length] && ![d objectForKey:@"png"];
  if (empty && (!when || [[NSDate date] timeIntervalSinceDate:when] > 7 * 86400)) return;     // nothing found last time: try again after a week
  NSMutableDictionary *m = [NSMutableDictionary dictionaryWithDictionary:d];
  NSData *png = [d objectForKey:@"png"]; [m removeObjectForKey:@"png"];
  UIImage *im = [png length] ? [UIImage imageWithData:png scale:[UIScreen mainScreen].scale] : nil; if (im) [m setObject:im forKey:@"image"];
  [sLPInfo setObject:m forKey:key];
}
static void LPDiskSave(NSString *key, NSDictionary *out) {
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  for (NSString *k in [NSArray arrayWithObjects:@"title", @"desc", @"host", nil]) if ([out objectForKey:k]) [d setObject:[out objectForKey:k] forKey:k];
  UIImage *im = [out objectForKey:@"image"]; NSData *png = im ? UIImageJPEGRepresentation(im, 0.85f) : nil; if (png) [d setObject:png forKey:@"png"];
  [d setObject:[NSDate date] forKey:@"date"];
  [d writeToFile:LPPath(key) atomically:YES];
}
+ (void)seedURL:(NSString *)url title:(NSString *)title desc:(NSString *)desc jpeg:(NSData *)jpeg {
  NSURL *u = [self firstURL:url]; if (!u) u = [NSURL URLWithString:url]; if (!u) return;
  NSString *key = [u absoluteString];
  LPDiskLoad(key);
  NSDictionary *have = [sLPInfo objectForKey:key];
  if ([have objectForKey:@"image"] && [[have objectForKey:@"title"] length]) return;          // already complete
  NSMutableDictionary *out = [NSMutableDictionary dictionary];
  if ([title length]) [out setObject:title forKey:@"title"];
  if ([desc length]) [out setObject:desc forKey:@"desc"];
  [out setObject:([[u host] length] ? [u host] : @"") forKey:@"host"];
  UIImage *im = [jpeg length] ? [UIImage imageWithData:jpeg] : nil;
  if (im && im.size.width > 1 && im.size.height > 1) {
    CGFloat sc = MAX(62.0 / im.size.width, 62.0 / im.size.height);
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(62, 62), YES, 0);
    [im drawInRect:CGRectMake((62 - im.size.width * sc) / 2, (62 - im.size.height * sc) / 2, im.size.width * sc, im.size.height * sc)];
    UIImage *th = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext();
    if (th) [out setObject:th forKey:@"image"];
  }
  [sLPInfo setObject:out forKey:key];
  LPDiskSave(key, out);
  [[NSNotificationCenter defaultCenter] postNotificationName:@"WALinkPreviewReady" object:nil];
}
+ (NSDictionary *)cachedFor:(NSURL *)u {
  if (u) LPDiskLoad([u absoluteString]);
  NSDictionary *d = u ? [sLPInfo objectForKey:[u absoluteString]] : nil;
  return [[d objectForKey:@"title"] length] || [d objectForKey:@"image"] ? d : nil;
}
+ (CGFloat)heightForText:(NSString *)t { return [self cachedFor:[self firstURL:t]] ? 76 : 0; }
static NSString *LPMeta(NSString *tag, NSString *name) {
  NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:[NSString stringWithFormat:@"%@\\s*=\\s*[\"']([^\"']*)[\"']", name] options:NSRegularExpressionCaseInsensitive error:NULL];
  NSTextCheckingResult *m = [re firstMatchInString:tag options:0 range:NSMakeRange(0, [tag length])];
  return m && m.numberOfRanges > 1 ? [tag substringWithRange:[m rangeAtIndex:1]] : nil;
}
static NSString *LPDecode(NSString *s) {
  if (!s) return nil;
  s = [s stringByReplacingOccurrencesOfString:@"&amp;" withString:@"&"]; s = [s stringByReplacingOccurrencesOfString:@"&quot;" withString:@"\""];
  s = [s stringByReplacingOccurrencesOfString:@"&#39;" withString:@"'"]; s = [s stringByReplacingOccurrencesOfString:@"&#x27;" withString:@"'"];
  s = [s stringByReplacingOccurrencesOfString:@"&lt;" withString:@"<"]; s = [s stringByReplacingOccurrencesOfString:@"&gt;" withString:@">"];
  s = [s stringByReplacingOccurrencesOfString:@"&nbsp;" withString:@" "];
  return [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}
+ (NSDictionary *)infoFor:(NSURL *)u {
  if (!u) return nil;
  if (!sLPInfo) { sLPInfo = [NSMutableDictionary dictionary]; sLPBusy = [NSMutableSet set]; }
  NSString *key = [u absoluteString];
  NSDictionary *d = [self cachedFor:u]; if (d) return d;
  if ([sLPInfo objectForKey:key] || [sLPBusy containsObject:key] || sLPActive >= 3 || ![WASettings flag:@"linkPreviews" def:YES]) return nil;
  [sLPBusy addObject:key]; sLPActive++;
  dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    NSMutableURLRequest *rq = [NSMutableURLRequest requestWithURL:u cachePolicy:NSURLRequestUseProtocolCachePolicy timeoutInterval:8];
    [rq setValue:@"facebookexternalhit/1.1 (+http://www.facebook.com/externalhit_uatext.php)" forHTTPHeaderField:@"User-Agent"];
    NSData *data = [NSURLConnection sendSynchronousRequest:rq returningResponse:NULL error:NULL];
    if ([data length]) {
      if ([data length] > 250000) data = [data subdataWithRange:NSMakeRange(0, 250000)];
      NSString *html = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]; if (!html) html = [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
      NSString *title = nil, *desc = nil, *img = nil;
      NSRegularExpression *mre = [NSRegularExpression regularExpressionWithPattern:@"<meta[^>]+>" options:NSRegularExpressionCaseInsensitive error:NULL];
      for (NSTextCheckingResult *mr in [mre matchesInString:html options:0 range:NSMakeRange(0, [html length])]) {
        NSString *tag = [html substringWithRange:mr.range];
        NSString *pnr = LPMeta(tag, @"property"); if (!pnr) pnr = LPMeta(tag, @"name");
        NSString *pn = [pnr lowercaseString], *ct = LPMeta(tag, @"content");
        if (![pn length] || ![ct length]) continue;
        if ([pn isEqualToString:@"og:title"] || [pn isEqualToString:@"twitter:title"]) { if (!title) title = ct; }
        else if ([pn isEqualToString:@"og:description"] || [pn isEqualToString:@"description"] || [pn isEqualToString:@"twitter:description"]) { if (!desc) desc = ct; }
        else if ([pn isEqualToString:@"og:image"] || [pn isEqualToString:@"twitter:image"]) { if (!img) img = ct; }
      }
      if (![title length]) {
        NSRegularExpression *tre = [NSRegularExpression regularExpressionWithPattern:@"<title[^>]*>([^<]*)</title>" options:NSRegularExpressionCaseInsensitive error:NULL];
        NSTextCheckingResult *tr = [tre firstMatchInString:html options:0 range:NSMakeRange(0, [html length])];
        if (tr && tr.numberOfRanges > 1) title = [html substringWithRange:[tr rangeAtIndex:1]];
      }
      title = LPDecode(title); desc = LPDecode(desc);
      if ([title length]) [out setObject:title forKey:@"title"];
      if ([desc length]) [out setObject:desc forKey:@"desc"];
      [out setObject:([[u host] length] ? [u host] : @"") forKey:@"host"];
      if ([img length]) {
        NSURL *iu = [NSURL URLWithString:LPDecode(img) relativeToURL:u];
        NSMutableURLRequest *ir = iu ? [NSMutableURLRequest requestWithURL:iu cachePolicy:NSURLRequestUseProtocolCachePolicy timeoutInterval:8] : nil;
        NSData *id_ = ir ? [NSURLConnection sendSynchronousRequest:ir returningResponse:NULL error:NULL] : nil;
        UIImage *im = ([id_ length] && [id_ length] < 900000) ? [UIImage imageWithData:id_] : nil;
        if (im && im.size.width > 1 && im.size.height > 1) {
          CGFloat sc = MAX(62.0 / im.size.width, 62.0 / im.size.height);
          UIGraphicsBeginImageContextWithOptions(CGSizeMake(62, 62), YES, 0);
          [im drawInRect:CGRectMake((62 - im.size.width * sc) / 2, (62 - im.size.height * sc) / 2, im.size.width * sc, im.size.height * sc)];
          UIImage *th = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext();
          if (th) [out setObject:th forKey:@"image"];
        }
      }
    }
    dispatch_async(dispatch_get_main_queue(), ^{
      sLPActive--; [sLPBusy removeObject:key]; [sLPInfo setObject:out forKey:key];
      LPDiskSave(key, out);
      if ([self cachedFor:u]) [[NSNotificationCenter defaultCenter] postNotificationName:@"WALinkPreviewReady" object:nil];
    });
  });
  return nil;
}
@end


// Very long text messages are shown clipped with "Continua a leggere"; a tap on the bubble expands them.
#define WA_LONG_TEXT 900
BOOL WAIsClipped(WAMessage *m) { return m.kind == WAKindText && !m.expanded && [m.text length] > WA_LONG_TEXT; }
NSString *WAClipText(WAMessage *m, NSString *t) {
  if (!m || m.kind != WAKindText || m.expanded || [t length] <= WA_LONG_TEXT) return t;
  NSUInteger cut = 700;
  NSRange sp = [t rangeOfCharacterFromSet:[NSCharacterSet whitespaceAndNewlineCharacterSet] options:NSBackwardsSearch range:NSMakeRange(600, 100)];
  if (sp.location != NSNotFound) cut = sp.location;
  cut = NSMaxRange([t rangeOfComposedCharacterSequenceAtIndex:cut > 0 ? cut - 1 : 0]);
  return [[t substringToIndex:cut] stringByAppendingFormat:@"\u2026\n\n%@", WAT(@"Continua a leggere")];
}

@implementation WAMessageCell {
  UIView *_lpCard; UIImageView *_lpImg; UILabel *_lpTitle, *_lpHost;
  UIImageView *_bubble, *_pic, *_check, *_icon;
  CAGradientLayer *_gloss;
  NSMutableArray *_tiles; UILabel *_more;
  UILabel *_text, *_time, *_react, *_sys, *_quoteName, *_quoteText, *_action, *_who; UIImageView *_avatar;
  UIImageView *_play;
  AVPlayerLayer *_inlineLayer; UIButton *_inlineBtn;      // a video that keeps playing in its bubble
  UIView *_audioHolder, *_quoteBar; UIImageView *_quoteThumb;
  WAMessage *_msg;
  CGFloat _cfgW;
}

+ (UIFont *)textFont { return [UIFont systemFontOfSize:[WAUI fs:17]]; }

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid {
  self = [super initWithStyle:style reuseIdentifier:rid];
  if (self) {
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    self.backgroundColor = [UIColor clearColor];
    self.contentView.backgroundColor = [UIColor clearColor];
    self.contentView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _bubble = [[UIImageView alloc] init];
    _gloss = [CAGradientLayer layer];
    _gloss.colors = [NSArray arrayWithObjects:(id)[[UIColor colorWithWhite:1 alpha:0.5] CGColor], (id)[[UIColor colorWithWhite:1 alpha:0.0] CGColor], nil];
    _gloss.cornerRadius = 4; [_bubble.layer addSublayer:_gloss];
    _lpCard = [[UIView alloc] init]; _lpCard.hidden = YES; _lpCard.backgroundColor = [UIColor colorWithWhite:1 alpha:0.10f]; _lpCard.layer.cornerRadius = 12; _lpCard.layer.borderWidth = 0; _lpCard.clipsToBounds = YES;
    _lpImg = [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, 76, 76)]; _lpImg.contentMode = UIViewContentModeScaleAspectFill; _lpImg.clipsToBounds = YES; _lpImg.backgroundColor = [UIColor colorWithWhite:0.85 alpha:1]; [_lpCard addSubview:_lpImg];
    _lpTitle = [[UILabel alloc] init]; _lpTitle.numberOfLines = 2; _lpTitle.font = [UIFont boldSystemFontOfSize:13]; _lpTitle.backgroundColor = [UIColor clearColor]; _lpTitle.textColor = [UIColor whiteColor]; [_lpCard addSubview:_lpTitle];
    _lpHost = [[UILabel alloc] init]; _lpHost.font = [UIFont systemFontOfSize:11]; _lpHost.backgroundColor = [UIColor clearColor]; _lpHost.textColor = WASecondaryText(); _lpHost.lineBreakMode = NSLineBreakByTruncatingTail; [_lpCard addSubview:_lpHost];
    _text = [[UILabel alloc] init];
    _text.numberOfLines = 0; _text.font = [WAMessageCell textFont]; _text.backgroundColor = [UIColor clearColor];
    _tiles = [NSMutableArray array];
    for (int ti = 0; ti < 4; ti++) {
      UIImageView *tv = [[UIImageView alloc] init]; tv.clipsToBounds = YES; tv.contentMode = UIViewContentModeScaleAspectFill; tv.hidden = YES; tv.backgroundColor = WAIncomingGray();
      UILabel *pl = [[UILabel alloc] initWithFrame:CGRectMake(6, 6, 26, 20)]; pl.tag = 7; pl.text = @"▶"; pl.textColor = [UIColor whiteColor]; pl.font = [UIFont boldSystemFontOfSize:13]; pl.backgroundColor = [UIColor colorWithWhite:0 alpha:0.5]; pl.textAlignment = NSTextAlignmentCenter; pl.hidden = YES; [tv addSubview:pl];
      [_tiles addObject:tv];
    }
    _more = [[UILabel alloc] init]; _more.hidden = YES; _more.textAlignment = NSTextAlignmentCenter; _more.textColor = [UIColor whiteColor]; _more.font = [UIFont boldSystemFontOfSize:26];
    _more.backgroundColor = [UIColor colorWithWhite:0 alpha:0.45];
    _pic = [[UIImageView alloc] init];
    _pic.clipsToBounds = YES; _pic.contentMode = UIViewContentModeScaleAspectFill;
    _audioHolder = [[UIView alloc] init]; _audioHolder.clipsToBounds = YES;
    _time = [[UILabel alloc] init];
    _time.font = [UIFont systemFontOfSize:[WAUI fs:11]]; _time.textAlignment = NSTextAlignmentRight;
    _time.backgroundColor = [UIColor clearColor]; _time.textColor = WASecondaryText();
    _check = [[UIImageView alloc] init];
    _check.contentMode = UIViewContentModeScaleAspectFit;
    _icon = [[UIImageView alloc] initWithImage:[WAUI unsupportedIcon]];
    _icon.hidden = YES;
    _quoteBar = [[UIView alloc] init];
    _quoteBar.backgroundColor = [UIColor colorWithWhite:1 alpha:0.12f];
    _quoteBar.layer.cornerRadius = 10;
    _quoteThumb = [[UIImageView alloc] init]; _quoteThumb.contentMode = UIViewContentModeScaleAspectFill; _quoteThumb.clipsToBounds = YES; _quoteThumb.layer.cornerRadius = 4; _quoteThumb.hidden = YES;
    _quoteName = [[UILabel alloc] init];
    _quoteName.font = [UIFont boldSystemFontOfSize:12]; _quoteName.backgroundColor = [UIColor clearColor];
    _quoteName.textColor = [UIColor whiteColor];
    _quoteText = [[UILabel alloc] init];
    _quoteText.font = [UIFont systemFontOfSize:12]; _quoteText.backgroundColor = [UIColor clearColor];
    _quoteText.textColor = [UIColor colorWithWhite:1 alpha:0.7f];
    _quoteText.lineBreakMode = NSLineBreakByTruncatingTail;
    _react = [[UILabel alloc] init];
    _react.font = [UIFont systemFontOfSize:14]; _react.textAlignment = NSTextAlignmentCenter;
    _react.backgroundColor = WA_RGB(44, 44, 46); _react.layer.cornerRadius = 10; _react.layer.borderWidth = 2;     // a tapback bubble
    _react.layer.borderColor = [[UIColor blackColor] CGColor]; _react.textColor = [UIColor whiteColor]; _react.clipsToBounds = YES; _react.layer.shouldRasterize = YES; _react.layer.rasterizationScale = [UIScreen mainScreen].scale;
    _action = [[UILabel alloc] init];
    _action.font = [UIFont boldSystemFontOfSize:14]; _action.textAlignment = NSTextAlignmentCenter;
    _action.textColor = [UIColor whiteColor]; _action.backgroundColor = [UIColor colorWithWhite:1 alpha:0.14f];
    _action.layer.cornerRadius = 15; _action.layer.borderWidth = 0;
    _action.clipsToBounds = YES; _action.hidden = YES;
    _play = [[UIImageView alloc] initWithImage:[WAUI playBadge]];
    _play.hidden = YES;
    _sys = [[UILabel alloc] init];
    _sys.font = [UIFont systemFontOfSize:[WAUI fs:12]]; _sys.textColor = [UIColor whiteColor]; _sys.textAlignment = NSTextAlignmentCenter;
    _sys.backgroundColor = [UIColor colorWithRed:0.31 green:0.35 blue:0.43 alpha:0.7];
    _sys.layer.cornerRadius = 10; _sys.clipsToBounds = YES; _sys.layer.shouldRasterize = YES; _sys.layer.rasterizationScale = [UIScreen mainScreen].scale;
    for (UIView *v in [NSArray arrayWithObjects:_bubble, _quoteBar, _quoteThumb, _quoteName, _quoteText, _icon, _text, _lpCard, _pic, _play, _action, _audioHolder, _time, _check, _react, _sys, nil])
      [self.contentView addSubview:v];
    for (UIImageView *tv in _tiles) [self.contentView insertSubview:tv aboveSubview:_bubble];
    [self.contentView insertSubview:_more aboveSubview:[_tiles lastObject]];
  }
  return self;
}

+ (CGFloat)quoteHeight:(WAMessage *)m { return ([m.replyText length] ? 40 : 0) + (m.showSender && !m.outgoing && [m.senderName length] ? 16 : 0); }

// One to three emoji and nothing else: shown big and without a bubble, like Messages.
static BOOL WAJumbo(WAMessage *m) {
  if (m.kind != WAKindText || [m.replyText length] || m.mediaTag > 0) return NO;
  NSString *t = [m.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
  if (![t length] || [t length] > 40) return NO;
  __block NSUInteger n = 0; __block BOOL ok = YES;
  [t enumerateSubstringsInRange:NSMakeRange(0, [t length]) options:NSStringEnumerationByComposedCharacterSequences usingBlock:^(NSString *cl, NSRange r, NSRange er, BOOL *stop) {
    unichar c = [cl characterAtIndex:0];
    BOOL emo = (c >= 0xD83C && c <= 0xD83E) || (c >= 0x2600 && c <= 0x27BF) || (c >= 0x2190 && c <= 0x21FF) || c == 0x2764 || c == 0x00A9 || c == 0x00AE || (c >= 0x2300 && c <= 0x23FF) || (c >= 0x2B00 && c <= 0x2BFF);
    if (!emo || ++n > 3) { ok = NO; *stop = YES; }
  }];
  return ok && n > 0;
}

// The last touches on a text: @mentions in bold, a message the sender deleted in red and struck through,
// and the first version of an edited message underneath, red and struck through. Used for measuring and drawing alike.
static NSAttributedString *WATextExtras(NSAttributedString *src, WAMessage *m, UIFont *f) {
  if (!src || !m) return src;
  BOOL mention = [[src string] rangeOfString:@"@"].location != NSNotFound;
  if (!mention && !m.deletedByOther && ![m.prevText length]) return src;
  NSMutableAttributedString *a = [src mutableCopy];
  if (mention) {
    static NSRegularExpression *re; if (!re) re = [NSRegularExpression regularExpressionWithPattern:@"@[^\\s@,.!?:;()]+(?: \\([^)]{1,40}\\))?" options:0 error:NULL];
    UIFont *b = [UIFont boldSystemFontOfSize:f.pointSize];
    for (NSTextCheckingResult *r in [re matchesInString:[a string] options:0 range:NSMakeRange(0, [a length])]) [a addAttribute:NSFontAttributeName value:b range:r.range];
  }
  UIColor *red = WA_RGB(255, 105, 97);
  if (m.deletedByOther) [a addAttributes:[NSDictionary dictionaryWithObjectsAndKeys:red, NSForegroundColorAttributeName, [NSNumber numberWithInt:NSUnderlineStyleSingle], NSStrikethroughStyleAttributeName, nil] range:NSMakeRange(0, [a length])];
  if ([m.prevText length]) {
    UIFont *sf = [UIFont systemFontOfSize:roundf(f.pointSize * 0.85f)];
    NSAttributedString *pv = [WAUI emojiAttributed:m.prevText font:sf color:red];
    NSMutableAttributedString *p = pv ? [pv mutableCopy] : [[NSMutableAttributedString alloc] initWithString:m.prevText attributes:[NSDictionary dictionaryWithObjectsAndKeys:sf, NSFontAttributeName, red, NSForegroundColorAttributeName, nil]];
    [p addAttribute:NSStrikethroughStyleAttributeName value:[NSNumber numberWithInt:NSUnderlineStyleSingle] range:NSMakeRange(0, [p length])];
    [a appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n" attributes:[NSDictionary dictionaryWithObject:sf forKey:NSFontAttributeName]]];
    [a appendAttributedString:p];
  }
  return a;
}

+ (CGSize)contentSize:(WAMessage *)m width:(CGFloat)w {
  CGSize r;
  CGFloat maxW = floorf(w * 0.72) - (m.showSender && !m.outgoing ? 34 : 0);
  if (m.kind == WAKindImage) {
    CGSize s = m.image ? m.image.size : CGSizeMake(200, 150);
    if (s.width < 1 || s.height < 1) s = CGSizeMake(200, 150);
    BOOL vid = [m.videoPath length] > 0;
    CGFloat bw = MIN(vid ? 230.0 : 210.0, maxW + 10), bh = vid ? 280.0 : 260.0;
    CGFloat sc = MIN(bw / s.width, bh / s.height);
    if (m.sticker) { bw = bh = 110; sc = MIN(110.0 / s.width, 110.0 / s.height); }
    // photos and videos always fill the box by their shape: the small preview and the final picture take exactly the same space
    r = CGSizeMake(MAX(m.sticker ? 40 : 60, floorf(s.width * sc)), MAX(40, floorf(s.height * sc)));
  } else if (m.kind == WAKindAlbum) {
    r = CGSizeMake(210, 210);
  } else if (m.kind == WAKindAudio) {
    r = CGSizeMake([WAAudioView widthForMessage:m], [WAAudioView heightForMessage:m]);
  } else if (m.kind == WAKindLocation) {
    r = CGSizeMake(200, 120);
  } else if (m.kind == WAKindContact || m.kind == WAKindDocument) {
    r = CGSizeMake(MIN(230, MAX(150, maxW - 28)), 78);
  } else if (m.kind == WAKindPoll) {
    CGFloat pw = MIN(250, MAX(190, maxW - 28)); r = CGSizeMake(pw, [WAPollView heightForMessage:m width:pw]);
  } else if (m.kind == WAKindUnsupported) {
    CGSize s = [(m.text ? [WAUI emojiFix:m.text] : @"") sizeWithFont:[UIFont systemFontOfSize:[WAUI fs:15]] constrainedToSize:CGSizeMake(MAX(60, maxW - 28 - 44), 4000) lineBreakMode:NSLineBreakByWordWrapping];
    r = CGSizeMake(MAX(ceilf(s.width) + 44, 150), MAX(ceilf(s.height), 34));
  } else if (WAJumbo(m)) {
    CGSize s = [[WAUI emojiFix:m.text] sizeWithFont:[UIFont systemFontOfSize:[WAUI fs:46]]];
    r = CGSizeMake(MAX(ceilf(s.width), 56), ceilf(s.height) + 4);
  } else {
    NSString *t = m.text ? [WAUI emojiFix:m.text] : @"";
    t = WAClipText(m, t);
    CGFloat ex = m.mediaTag > 0 ? 24 : 0;                 // room for the classic media icon in front of the label
    // measured exactly as the label draws it (emoji pictures, underlined links), so long texts are never cut off at the bubble's end
    UIFont *tf = [self textFont];
    NSAttributedString *ma = [WAUI emojiAttributed:t font:tf color:[UIColor whiteColor]];
    if (!ma) ma = [[NSAttributedString alloc] initWithString:t attributes:[NSDictionary dictionaryWithObject:tf forKey:NSFontAttributeName]];
    if (m.kind == WAKindText) ma = WATextExtras(ma, m, tf);
    CGRect br = [ma boundingRectWithSize:CGSizeMake(MAX(60, maxW - 28 - ex), 100000) options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading context:nil];
    CGSize s = CGSizeMake(ceilf(br.size.width) + 1, ceilf(br.size.height) + 2);
    r = CGSizeMake(MAX(s.width + ex, m.edited ? 118 : (m.starred ? 92 : 70)), MAX(s.height, 20));
    CGFloat lph = [WALinkPreview heightForText:t];
    m.timeInline = NO;
    if (m.kind == WAKindText && lph <= 0 && !m.edited && s.height < tf.lineHeight * 1.6f + 2) {        // one short line: the time goes beside it, the bubble fits the text
      NSString *ts = [WAUI clock:m.date]; if (m.starred) ts = [@"\u2605 " stringByAppendingString:ts];
      CGFloat timeW = ceilf([ts sizeWithAttributes:[NSDictionary dictionaryWithObject:[UIFont systemFontOfSize:[WAUI fs:11]] forKey:NSFontAttributeName]].width) + 10 + (m.outgoing ? 22 : 0);
      if (s.width + ex + timeW <= maxW - 28) { r.width = s.width + ex + timeW; m.timeInline = YES; }
    }
    if (lph > 0 && m.kind == WAKindText) { r.width = MAX(r.width, MIN(240, maxW - 28)); r.height += lph; }     // room for the link preview card under the text
  }
  if ([m.replyText length]) r.width = MAX(r.width, MIN(150, MAX(60, maxW - 28)));
  if (m.showSender && !m.outgoing && [m.senderName length]) { CGFloat nw = [m.senderName sizeWithFont:[UIFont boldSystemFontOfSize:13]].width; r.width = MAX(r.width, MIN(ceilf(nw), maxW - 28)); }
  return r;
}

+ (CGFloat)heightForMessage:(WAMessage *)m width:(CGFloat)w {
  if (!m) return 44;
  if (m.kind == WAKindSystem || m.kind == WAKindDate) return 34;
  // UITableView asks for every row's height up front; text measuring is the slow part, so cache it per message/width/content
  static NSCache *hc = nil; if (!hc) { hc = [[NSCache alloc] init]; hc.countLimit = 4000; }
  NSString *key = [NSString stringWithFormat:@"%p|%d|%lu|%d|%.0f|%lu|%d|%lu", m, (int)w, (unsigned long)[m.text length], (int)m.kind,
                   m.image ? m.image.size.width + m.image.size.height : 0.0, (unsigned long)[m.reactions count], (int)m.viewOnce + 2 * (int)m.edited + 4 * (int)m.starred + 8 * (int)m.deletedByOther + 16 * (int)([m.prevText length] > 0), (unsigned long)([m.replyText length] + ([m.senderName length] && m.showSender ? 1000 : 0)) + (m.kind == WAKindText && [WALinkPreview heightForText:m.text] > 0 ? 100000UL : 0UL)];
  key = [key stringByAppendingFormat:@"|%@|%d|%d%d%d%d%d%d|%lu", m.msgId ? m.msgId : @"", (int)[m.date timeIntervalSince1970],     // pointers get reused by new messages: add what really identifies and shapes the bubble
         [m.videoPath length] > 0, m.sticker ? 1 : 0, m.outgoing ? 1 : 0, m.showSender ? 1 : 0, ([m.audioTitle length] || [m.audioArtist length] || [m.audioAlbum length]) ? 1 : 0, m.mediaTag > 0,
         (unsigned long)(m.kind == WAKindAudio || m.kind == WAKindDocument || m.kind == WAKindContact ? 0 : [m.text hash])];
  if (m.expanded) key = [key stringByAppendingString:@"|x"];
  NSNumber *hit = [hc objectForKey:key]; if (hit) return (CGFloat)[hit floatValue];
  CGSize c = [self contentSize:m width:w];
  BOOL voice = (m.kind == WAKindAudio && ![m.audioTitle length] && ![m.audioArtist length]);
  CGFloat hh = c.height + [self quoteHeight:m] + 16 + (voice || m.timeInline ? 0 : 14) + 8 + ([m.reactions count] ? MAX(0.0, 26 - (4 + ((m.showSender && !m.outgoing && [m.senderName length]) ? 16 : 0) + ((WAJumbo(m) || m.sticker || m.kind == WAKindImage || m.kind == WAKindAlbum || m.kind == WAKindLocation) ? 8 : 0))) : 0);   // room above for the tapback
  [hc setObject:[NSNumber numberWithFloat:(float)hh] forKey:key];
  return hh;
}

static BOOL gVideoWanted;                    // (defined further down)
- (void)inlineGlyph {
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(16, 16), NO, 0); [[UIColor whiteColor] setFill];
  if (gInlinePlayer.rate > 0 || gVideoWanted) { [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(3, 2, 3.6f, 12) cornerRadius:1] fill]; [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(9.4f, 2, 3.6f, 12) cornerRadius:1] fill]; }
  else { UIBezierPath *b = [UIBezierPath bezierPath]; [b moveToPoint:CGPointMake(4, 2)]; [b addLineToPoint:CGPointMake(4, 14)]; [b addLineToPoint:CGPointMake(14, 8)]; [b closePath]; [b fill]; }
  UIImage *i = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext();
  [_inlineBtn setImage:i forState:UIControlStateNormal];
}
- (void)inlineToggle {                                                            // the small button: pause / go on, the rest of the video opens it big again
  if (!gInlinePlayer) return;
  if (gInlinePlayer.rate > 0) { [gInlinePlayer pause]; WASetVideoWanted(NO); } else { [gInlinePlayer play]; WASetVideoWanted(YES); }
  [self inlineGlyph];
}
- (void)layoutSubviews {
  [super layoutSubviews];
  CGFloat w = self.contentView.bounds.size.width;
  if (_msg && w > 1 && fabs(w - _cfgW) > 0.5) [self configure:_msg width:w];   // rotation / resize: always re-lay out for the real width
}

// Big photos are shrunk once, off the main thread, to the size they are shown at: decoding/scaling a full-size JPEG while scrolling was the main cause of the stutter.
// Index (0-3) of the album tile under a point given in the table's coordinates, or -1.
- (BOOL)reactionHitAtPoint:(CGPoint)p inView:(UIView *)v {
  if (_react.hidden) return NO;
  return CGRectContainsPoint(CGRectInset(_react.frame, -10, -10), [self convertPoint:p fromView:v]);
}
- (int)tileIndexAtPoint:(CGPoint)p inView:(UIView *)table {
  int i; for (i = 0; i < 4; i++) { UIImageView *tv = [_tiles objectAtIndex:i]; if (!tv.hidden && CGRectContainsPoint([table convertRect:tv.bounds fromView:tv], p)) return i; }
  return -1;
}

// One serial queue for all bubble renderings and video frames: never a dozen big decodes in parallel (on a 1 GB iPhone
// that froze the whole phone when a chat full of photos and videos was opened).
static dispatch_queue_t WARenderQueue(void) {
  static dispatch_queue_t q; static dispatch_once_t once;
  dispatch_once(&once, ^{ q = dispatch_queue_create("walegacy.render", DISPATCH_QUEUE_SERIAL); });
  return q;
}
static NSUInteger WAImageCost(UIImage *im) { return im ? (NSUInteger)(im.size.width * im.scale * im.size.height * im.scale * 4) : 0; }
- (UIImage *)displayImageFor:(WAMessage *)m size:(CGSize)sz into:(UIImageView *)target {
  UIImage *src = m.image; if (!src) return nil;
  if (m.sticker) return src;
  if ([m.videoPath length]) {                                              // videos: the stored thumbnail is tiny, so show a real frame of the file once it is on the phone
    static NSCache *pc = nil; static NSMutableSet *pbusy = nil, *pnone = nil;
    if (!pc) { pc = [[NSCache alloc] init]; pc.countLimit = WAIsSlowDevice() ? 10 : 20; pc.totalCostLimit = (WAIsSlowDevice() ? 8 : 16) * 1024 * 1024; pbusy = [NSMutableSet set]; pnone = [NSMutableSet set]; }
    NSString *vp = [m.videoPath isAbsolutePath] ? m.videoPath : [[WASettings documentsPath] stringByAppendingPathComponent:m.videoPath];
    UIImage *ph = [pc objectForKey:vp]; if (ph) return ph;
    if (![pnone containsObject:vp] && ![pbusy containsObject:vp] && [[NSFileManager defaultManager] fileExistsAtPath:vp]) {
      [pbusy addObject:vp];
      CGSize mx = CGSizeMake(MAX(sz.width, 1) * 2, MAX(sz.height, 1) * 2);
      dispatch_async(WARenderQueue(), ^{ @autoreleasepool {
        AVURLAsset *as = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:vp] options:nil];
        AVAssetImageGenerator *gen = [[AVAssetImageGenerator alloc] initWithAsset:as];
        gen.appliesPreferredTrackTransform = YES; gen.maximumSize = mx;
        CGImageRef cg = [gen copyCGImageAtTime:CMTimeMakeWithSeconds(0.3, 600) actualTime:NULL error:NULL];
        UIImage *img = cg ? [UIImage imageWithCGImage:cg] : nil; if (cg) CGImageRelease(cg);
        dispatch_async(dispatch_get_main_queue(), ^{
          [pbusy removeObject:vp];
          if (!img) { [pnone addObject:vp]; return; }
          [pc setObject:img forKey:vp cost:WAImageCost(img)];
          if (_msg == m) target.image = img;
        });
      } });
    }
  }
  if ([m.lazyImagePath length]) return src;                                         // the grey stand-in: never cached, the real photo replaces it
  if (MAX(src.size.width, src.size.height) <= MAX(sz.width, sz.height) * 1.3) return src;
  static NSCache *cache = nil; static NSMutableSet *busy = nil;
  if (!cache) { cache = [[NSCache alloc] init]; cache.countLimit = WAIsSlowDevice() ? 40 : 80; cache.totalCostLimit = (WAIsSlowDevice() ? 16 : 32) * 1024 * 1024; busy = [NSMutableSet set]; }   // limited by memory (was 400 pictures: hundreds of MB)
  NSString *key = [NSString stringWithFormat:@"%p|%p|%.0f|%.0f", m, src, sz.width, sz.height];   // per picture too: the small preview's rendering never stands in for the downloaded photo
  target.accessibilityLabel = key;
  UIImage *hit = [cache objectForKey:key]; if (hit) return hit;
  if ([busy containsObject:key]) return src;                                          // the picture itself meanwhile, never an empty bubble
  [busy addObject:key];
  dispatch_async(WARenderQueue(), ^{ @autoreleasepool {
    CGFloat k = MAX(sz.width / src.size.width, sz.height / src.size.height);
    CGSize d = CGSizeMake(src.size.width * k, src.size.height * k);
    UIGraphicsBeginImageContextWithOptions(sz, YES, 0);
    [src drawInRect:CGRectMake((sz.width - d.width) / 2, (sz.height - d.height) / 2, d.width, d.height)];
    UIImage *out = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext();
    dispatch_async(dispatch_get_main_queue(), ^{
      [busy removeObject:key]; if (out) [cache setObject:out forKey:key cost:WAImageCost(out)];
      if (out && [target.accessibilityLabel isEqualToString:key]) target.image = out;
    });
  } });
  return src;
}

- (void)animateSticker:(WAMessage *)m {
  static NSCache *cache = nil; static NSMutableSet *busy = nil, *none = nil;
  if (!cache) { cache = [[NSCache alloc] init]; cache.countLimit = 16; busy = [NSMutableSet set]; none = [NSMutableSet set]; }
  NSString *wp = [[[[WASettings documentsPath] stringByAppendingPathComponent:m.mediaFile] stringByDeletingPathExtension] stringByAppendingPathExtension:@"webp"];
  if ([none containsObject:wp]) return;
  UIImage *hit = [cache objectForKey:wp]; if (hit) { _pic.image = hit; return; }
  if ([busy containsObject:wp]) return;
  if (![[NSFileManager defaultManager] fileExistsAtPath:wp]) { [none addObject:wp]; return; }
  [busy addObject:wp];
  dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
    UIImage *an = [WAMedia animatedImageFromWebP:[NSData dataWithContentsOfFile:wp] maxSide:140];
    dispatch_async(dispatch_get_main_queue(), ^{
      [busy removeObject:wp];
      if (!an) { [none addObject:wp]; return; }
      [cache setObject:an forKey:wp];
      if (self->_msg == m) self->_pic.image = an;
    });
  });
}

- (void)configure:(WAMessage *)m width:(CGFloat)w {
  _msg = m; _cfgW = w;
  for (UIView *v in [_audioHolder subviews]) [v removeFromSuperview];
  _text.hidden = _pic.hidden = _audioHolder.hidden = _react.hidden = YES; _who.hidden = YES; _lpCard.hidden = YES;
  [self.contentView viewWithTag:4242].hidden = YES;
  _inlineBtn.hidden = YES; [_inlineLayer removeFromSuperlayer]; _inlineLayer.player = nil;   // a reused row must not keep another video's button (the "double pause")
  for (UIView *tv in _tiles) tv.hidden = YES; _more.hidden = YES;
  _text.numberOfLines = 0; _text.lineBreakMode = NSLineBreakByWordWrapping;
  _quoteBar.hidden = _quoteName.hidden = _quoteText.hidden = _check.hidden = _icon.hidden = YES;
  _quoteThumb.hidden = YES;
  if (!m) return;
  if (m.kind == WAKindSystem || m.kind == WAKindDate) {
    BOOL isDate = (m.kind == WAKindDate);
    _bubble.hidden = YES; _time.hidden = YES; _sys.hidden = NO; _avatar.hidden = YES;
    // Messages: centered grey text, no pill
    _sys.font = isDate ? [UIFont systemFontOfSize:[WAUI fs:12] weight:UIFontWeightSemibold] : [UIFont systemFontOfSize:[WAUI fs:12]];
    _sys.textColor = WASecondaryText();
    _sys.backgroundColor = [UIColor clearColor];
    _sys.layer.borderWidth = 0;
    _sys.shadowColor = nil;
    _sys.text = m.text;
    CGSize s = [m.text ? m.text : @"" sizeWithFont:_sys.font];
    CGFloat sw = MIN(s.width + 28, w - 20), sh = ceilf(s.height) + 8;
    _sys.frame = CGRectMake(floorf((w - sw) / 2), floorf((34 - sh) / 2), sw, sh);
    _sys.layer.cornerRadius = isDate ? 6 : 10;
    return;
  }
  _sys.hidden = YES; _bubble.hidden = NO; _time.hidden = NO;
  CGSize c = [WAMessageCell contentSize:m width:w];
  CGFloat qh = [WAMessageCell quoteHeight:m];
  BOOL isText = (m.kind == WAKindText || m.kind == WAKindUnsupported || m.kind == WAKindContact || m.kind == WAKindPoll || m.kind == WAKindDocument);
  _action.hidden = YES; _play.hidden = YES;
  CGFloat tw = [WAUI tailWidth];
  BOOL voice = (m.kind == WAKindAudio && ![m.audioTitle length] && ![m.audioArtist length]);
  CGFloat bw = c.width + (isText ? 28 : 16) + tw, bh = c.height + qh + 16 + (voice || m.timeInline ? 0 : 14);    // voice notes: one compact line, no time row
  BOOL hasAv = (m.showSender && !m.outgoing);
  CGFloat bx = m.outgoing ? w - bw - 10 : (hasAv ? 44 : 10);
  if (!_avatar) { _avatar = [[UIImageView alloc] init]; _avatar.layer.cornerRadius = 15; _avatar.layer.masksToBounds = YES; _avatar.layer.shouldRasterize = YES; _avatar.layer.rasterizationScale = [UIScreen mainScreen].scale; _avatar.contentMode = UIViewContentModeScaleAspectFill; [self.contentView addSubview:_avatar]; }
  _avatar.hidden = !hasAv;
  if (hasAv) { UIImage *pi = [m.senderPhone length] ? [WAStore personPhotoForPhone:m.senderPhone] : nil; _avatar.image = pi ? pi : [WAUI avatarForName:(m.senderName ? m.senderName : @"?") size:30]; _avatar.frame = CGRectMake(8, 4, 30, 30); }
  bx = floorf(bx); bw = ceilf(bw); bh = ceilf(bh);          // whole pixels: a fractional stretched image shows light hairlines
  _bubble.frame = CGRectMake(bx, 4, bw, bh);
  BOOL jumbo = WAJumbo(m);
  BOOL bare = jumbo || m.sticker || m.kind == WAKindImage || m.kind == WAKindAlbum || m.kind == WAKindLocation;     // photos stand alone with round corners, like Messages
  _bubble.image = bare ? nil : (m.outgoing ? [WAUI bubbleOutgoing] : [WAUI bubbleIncoming]);
  _gloss.hidden = YES;
  _pic.layer.cornerRadius = m.sticker ? 0 : 18;
  for (UIView *tv in _tiles) tv.layer.cornerRadius = 12; _pic.contentMode = m.sticker ? UIViewContentModeScaleAspectFit : UIViewContentModeScaleAspectFill;
  [CATransaction begin]; [CATransaction setDisableActions:YES];
  _gloss.masksToBounds = YES; _gloss.cornerRadius = [[NSUserDefaults standardUserDefaults] boolForKey:@"wa_bubround"] ? 14 : 3;      // the shine is clipped to the bubble corners (no square outline)
  _gloss.frame = CGRectMake((m.outgoing ? 1 : tw + 1), 1, bw - tw - 2, floorf((bh - 2) * 0.48));
  [CATransaction commit];
  CGFloat cx = bx + (isText ? 14 : 8) + (m.outgoing ? 0 : tw), cy = 12 + qh;
  CGFloat sh = (m.showSender && !m.outgoing && [m.senderName length]) ? 16 : 0;
  if (!_who) { _who = [[UILabel alloc] init]; _who.font = [UIFont boldSystemFontOfSize:13]; _who.backgroundColor = [UIColor clearColor]; _who.lineBreakMode = NSLineBreakByTruncatingTail; [self.contentView addSubview:_who]; }
  _who.hidden = (sh == 0);
  if (sh > 0) {
    NSUInteger hh = 0, i; for (i = 0; i < [m.senderName length]; i++) hh = hh * 31 + [m.senderName characterAtIndex:i];
    NSArray *pal = [NSArray arrayWithObjects:WA_RGB(196, 62, 54), WA_RGB(44, 120, 168), WA_RGB(52, 140, 70), WA_RGB(160, 90, 170), WA_RGB(200, 120, 30), WA_RGB(30, 130, 130), nil];
    _who.textColor = WASecondaryText(); (void)pal; _who.font = [UIFont systemFontOfSize:12]; _who.text = [WAContacts decorate:m.senderName];
    // Messages: the name in small grey above the bubble, the bubble below it, the picture beside its bottom
    _who.frame = CGRectMake(bx + tw + 12, 3, MAX(60, w - bx - tw - 24), 15);
    _bubble.frame = CGRectMake(bx, 4 + sh, bw, bh - sh);
    if (hasAv) _avatar.frame = CGRectMake(8, 4 + bh - 30, 30, 30);
  }
  if ([m.replyText length]) {
    _quoteBar.hidden = _quoteName.hidden = _quoteText.hidden = NO;
    _quoteBar.frame = CGRectMake(cx - 4, 10 + sh, c.width + 8, 36);
    _quoteName.text = [WAContacts decorate:m.replyName]; _quoteText.text = m.replyText;
    _quoteName.frame = CGRectMake(cx + 4, 12 + sh, c.width - 8, 15);
    _quoteText.frame = CGRectMake(cx + 4, 27 + sh, c.width - 8, 15);
    if (m.replyStatus && !m.outgoing && [m.replyId length]) {            // status mention: small picture of the status on the card
      UIImage *ti = nil; for (WAStatus *ws in [WAStatusStore shared].items) if ([ws.sid isEqualToString:m.replyId]) { ti = ws.image; break; }
      if (ti) { _quoteThumb.image = ti; _quoteThumb.hidden = NO; _quoteThumb.frame = CGRectMake(cx - 4 + c.width + 8 - 36, 10 + sh, 36, 36);
        _quoteName.frame = CGRectMake(cx + 4, 12 + sh, c.width - 48, 15); _quoteText.frame = CGRectMake(cx + 4, 27 + sh, c.width - 48, 15); }
    }
  }
  if (m.kind == WAKindImage) {
    _pic.hidden = NO; _pic.image = [self displayImageFor:m size:c into:_pic]; _pic.backgroundColor = m.sticker ? [UIColor clearColor] : WAIncomingGray(); _pic.frame = CGRectMake(cx, cy, c.width, c.height);
    if (m.sticker && [m.mediaFile length]) [self animateSticker:m];
    if ([m.videoPath length]) { _play.hidden = NO; _play.frame = CGRectMake(cx + (c.width - 52) / 2, cy + (c.height - 52) / 2, 52, 52); }
    if ([m.videoPath length] && m == gInlineMsg && gInlinePlayer) {               // swiped away while playing: it goes on right here
      if (!_inlineLayer) { _inlineLayer = [AVPlayerLayer playerLayerWithPlayer:nil]; _inlineLayer.videoGravity = AVLayerVideoGravityResizeAspectFill; WATrackVideoLayer(_inlineLayer); }
      _inlineLayer.player = gInlinePlayer;
      [CATransaction begin]; [CATransaction setDisableActions:YES]; _inlineLayer.frame = _pic.bounds; [CATransaction commit];
      if (_inlineLayer.superlayer != _pic.layer) [_pic.layer addSublayer:_inlineLayer];
      _play.hidden = YES;
      if (!_inlineBtn) {
        _inlineBtn = WAGlassButton(CGRectMake(0, 0, 36, 36), nil);
        [_inlineBtn addTarget:self action:@selector(inlineToggle) forControlEvents:UIControlEventTouchUpInside];
        [self.contentView addSubview:_inlineBtn];
      }
      _inlineBtn.hidden = NO; [self.contentView bringSubviewToFront:_inlineBtn];
      _inlineBtn.frame = CGRectMake(cx + 8, cy + c.height - 8 - 36, 36, 36);
      [self inlineGlyph];
    } else { [_inlineLayer removeFromSuperlayer]; _inlineLayer.player = nil; _inlineBtn.hidden = YES; }
  } else if (m.kind == WAKindAlbum) {
    CGFloat ts = 103, gap = 4; NSUInteger total = [m.albumItems count]; int i4;
    for (i4 = 0; i4 < 4 && (NSUInteger)i4 < total; i4++) {
      WAMessage *it = [m.albumItems objectAtIndex:i4]; UIImageView *tv = [_tiles objectAtIndex:i4];
      tv.hidden = NO; tv.frame = CGRectMake(cx + (i4 % 2) * (ts + gap), cy + (i4 / 2) * (ts + gap), ts, ts);
      tv.image = [self displayImageFor:it size:CGSizeMake(ts, ts) into:tv];
      [tv viewWithTag:7].hidden = ![it.videoPath length];
    }
    if (total > 4) { _more.hidden = NO; _more.frame = ((UIImageView *)[_tiles objectAtIndex:3]).frame; _more.text = [NSString stringWithFormat:@"+%lu", (unsigned long)(total - 3)]; }
  } else if (m.kind == WAKindContact) {
    _text.hidden = NO; _text.numberOfLines = 2;
    _text.text = [NSString stringWithFormat:@"%@\n%@", m.contactName ? m.contactName : @"", m.contactPhone ? m.contactPhone : @""];
    _text.font = [UIFont systemFontOfSize:[WAUI fs:15]]; _text.textColor = [UIColor whiteColor];
    _text.frame = CGRectMake(cx, cy, c.width, 40);
    if (!m.contactSaved && [m.contactPhone length]) {
      WAMessage *mm = m;
      [WAContacts checkSaved:m.contactPhone completion:^(BOOL saved) {
        mm.contactSaved = [NSNumber numberWithBool:saved];
        [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:nil];
      }];
    }
    _action.hidden = NO;
    _action.text = [m.contactSaved boolValue] ? WAT(@"Scrivi") : WAT(@"Salva contatto");
    _action.frame = CGRectMake(cx, cy + 44, c.width, 30);
  } else if (m.kind == WAKindDocument) {
    _text.hidden = NO; _text.numberOfLines = 2; _text.lineBreakMode = NSLineBreakByTruncatingMiddle;
    double sz = m.docSize; NSString *ss = sz <= 0 ? @"" : (sz < 1024 ? [NSString stringWithFormat:@"%.0f B", sz] : (sz < 1048576 ? [NSString stringWithFormat:@"%.0f KB", sz / 1024] : [NSString stringWithFormat:@"%.1f MB", sz / 1048576]));
    NSString *info = [m.docError length] ? m.docError : ([ss length] ? [NSString stringWithFormat:@"%@ \u00b7 %@", [m docKindLabel], ss] : [m docKindLabel]);
    _text.text = [NSString stringWithFormat:@"%@\n%@", m.docName ? m.docName : @"", info];
    _text.font = [UIFont systemFontOfSize:[WAUI fs:15]]; _text.textColor = [UIColor whiteColor];
    _text.frame = CGRectMake(cx, cy, c.width, 40);
    _action.hidden = NO;
    _action.text = [m docFullPath] ? WAT(@"Apri") : (m.dlBusy ? WAT(@"Download in corso...") : ([m.docError length] ? WAT(@"Riprova") : WAT(@"Scarica")));
    _action.frame = CGRectMake(cx, cy + 44, c.width, 30);
  } else if (m.kind == WAKindPoll) {
    _audioHolder.hidden = NO;
    WAPollView *pv = [[WAPollView alloc] initWithFrame:CGRectMake(0, 0, c.width, c.height)];
    pv.message = m;
    _audioHolder.frame = CGRectMake(cx, cy, c.width, c.height);
    [_audioHolder addSubview:pv];
  } else if (m.kind == WAKindLocation) {
    _pic.hidden = NO;
    _pic.image = m.image ? m.image : [WAUI mapPlaceholderSize:CGSizeMake(200, 120)];
    _pic.frame = CGRectMake(cx, cy, c.width, c.height);
    if (!m.image) [WALocationPreview loadForMessage:m];
  } else if (m.kind == WAKindUnsupported) {
    _icon.image = [WAUI unsupportedIcon]; _icon.hidden = NO; _icon.frame = CGRectMake(cx, cy, 34, 32);
    _text.hidden = NO; _text.text = [WAUI emojiFix:m.text];
    _text.font = [UIFont systemFontOfSize:[WAUI fs:15]];
    _text.textColor = [UIColor colorWithRed:0.38 green:0.40 blue:0.44 alpha:1];
    _text.frame = CGRectMake(cx + 42, cy, c.width - 42, c.height);
  } else if (m.kind == WAKindAudio) {
    _audioHolder.hidden = NO;
    if (!m.audioView) m.audioView = [[WAAudioView alloc] initWithMessage:m];
    UIView *av = m.audioView;
    if ([av respondsToSelector:@selector(setThumbName:)]) [(WAAudioView *)av setThumbName:m.senderName];
    [av removeFromSuperview];
    av.frame = CGRectMake(0, 0, c.width, c.height);
    _audioHolder.frame = CGRectMake(cx, cy, c.width, c.height);
    [_audioHolder addSubview:av];
  } else {
    _text.hidden = NO; _text.text = WAClipText(m, [WAUI emojiFix:m.text]);
    _text.font = jumbo ? [UIFont systemFontOfSize:[WAUI fs:46]] : [WAMessageCell textFont];
    _text.textColor = [UIColor whiteColor];
    _text.frame = CGRectMake(cx, cy, c.width, c.height);
    if (m.kind == WAKindText && [m.text length] > 5 && [m.text rangeOfString:@"."].location != NSNotFound) {
      NSString *shown = WAClipText(m, [WAUI emojiFix:m.text]); NSArray *rs = [WALinkPreview linkResults:shown];
      if ([rs count]) {                                                          // links look highlighted with a blue marker
        NSMutableAttributedString *as = [[NSMutableAttributedString alloc] initWithString:shown attributes:[NSDictionary dictionaryWithObjectsAndKeys:[WAMessageCell textFont], NSFontAttributeName, [UIColor whiteColor], NSForegroundColorAttributeName, nil]];
        for (NSTextCheckingResult *r in rs) [as addAttributes:[NSDictionary dictionaryWithObjectsAndKeys:[UIColor whiteColor], NSForegroundColorAttributeName, [NSNumber numberWithInt:NSUnderlineStyleSingle], NSUnderlineStyleAttributeName, nil] range:r.range];     // links: underlined, like Messages
        _text.attributedText = as;
      }
      NSURL *lu = [WALinkPreview firstURL:m.text];
      NSDictionary *li = lu ? [WALinkPreview infoFor:lu] : nil;
      if (li) {
        CGFloat lph = 76, th = c.height - lph;
        _text.frame = CGRectMake(cx, cy, c.width, th);
        _lpCard.hidden = NO; _lpCard.frame = CGRectMake(cx, cy + th + 2, c.width, lph - 4);
        _lpImg.image = [li objectForKey:@"image"]; _lpImg.frame = CGRectMake(0, 0, [li objectForKey:@"image"] ? lph - 4 : 0, lph - 4);
        CGFloat tx = [li objectForKey:@"image"] ? lph - 4 + 6 : 6;
        _lpTitle.text = [li objectForKey:@"title"] ? [li objectForKey:@"title"] : [li objectForKey:@"host"]; _lpTitle.frame = CGRectMake(tx, 5, c.width - tx - 5, 34);
        _lpHost.text = [li objectForKey:@"host"]; _lpHost.frame = CGRectMake(tx, 41, c.width - tx - 5, 16);
      }
    }
    { NSAttributedString *ea = [WAUI emojiAttributed:_text.text font:_text.font color:_text.textColor];     // emoji newer than iOS 12: Twemoji pictures
      if (ea) _text.attributedText = ea; }
    if (WAIsClipped(m)) {                                   // "Continua a leggere": bold + underlined so it is clearly a button (black text + blue line on iOS 7+, blue text on iOS 6)
      NSMutableAttributedString *cas = _text.attributedText ? [_text.attributedText mutableCopy] : [[NSMutableAttributedString alloc] initWithString:(_text.text ? _text.text : @"") attributes:[NSDictionary dictionaryWithObjectsAndKeys:[WAMessageCell textFont], NSFontAttributeName, [UIColor whiteColor], NSForegroundColorAttributeName, nil]];
      NSRange cr = [[cas string] rangeOfString:WAT(@"Continua a leggere") options:NSBackwardsSearch];
      if (cr.location != NSNotFound) {
        UIColor *blue = [UIColor whiteColor];                                   // readable on both bubble colours
        BOOL modern = ([[[UIDevice currentDevice] systemVersion] floatValue] >= 7.0);
        NSMutableDictionary *ca = [NSMutableDictionary dictionaryWithObjectsAndKeys:[UIFont boldSystemFontOfSize:[WAMessageCell textFont].pointSize], NSFontAttributeName, (modern ? [UIColor whiteColor] : blue), NSForegroundColorAttributeName, [NSNumber numberWithInt:1], NSUnderlineStyleAttributeName, [UIColor clearColor], NSBackgroundColorAttributeName, nil];
        if (modern) [ca setObject:blue forKey:@"NSUnderlineColor"];
        [cas addAttributes:ca range:cr];
        _text.attributedText = cas;
      }
    }
    if (m.kind == WAKindText && !jumbo) {
      NSAttributedString *base = _text.attributedText ? _text.attributedText : [[NSAttributedString alloc] initWithString:(_text.text ? _text.text : @"") attributes:[NSDictionary dictionaryWithObjectsAndKeys:_text.font, NSFontAttributeName, [UIColor whiteColor], NSForegroundColorAttributeName, nil]];
      NSAttributedString *fin = WATextExtras(base, m, _text.font); if (fin != base) _text.attributedText = fin;
    }
    if (m.mediaTag > 0) {                                   // classic "old WhatsApp" media label: icon + word
      UIImage *mi = m.mediaTag == 1 ? [WAIcons cameraIcon] : (m.mediaTag == 2 ? [WAIcons videoIcon] : (m.mediaTag == 3 ? [WAIcons micIcon] : [WAIcons pinIcon]));
      CGSize is = mi.size;
      _icon.image = mi; _icon.hidden = NO;
      _icon.frame = CGRectMake(cx, cy + floorf(([WAMessageCell textFont].lineHeight - is.height) / 2), is.width, is.height);
      _text.frame = CGRectMake(cx + 24, cy, c.width - 24, c.height);
    }
  }
  _time.text = m.edited ? [WAT(@"Modificato ") stringByAppendingString:[WAUI clock:m.date]] : [WAUI clock:m.date];
  if (m.starred) _time.text = [@"\u2605 " stringByAppendingString:_time.text];
  _time.textColor = bare ? [UIColor whiteColor] : (m.outgoing ? [UIColor colorWithWhite:1 alpha:0.72f] : WASecondaryText());
  _time.shadowColor = bare ? [UIColor colorWithWhite:0 alpha:0.6f] : nil; _time.shadowOffset = CGSizeMake(0, 1);
  CGFloat right = bx + bw - (m.outgoing ? tw : 0) - 14;
  CGFloat ty = 4 + bh - 18;
  _time.hidden = voice;
  if (m.outgoing) {
    _check.hidden = NO; _check.image = [WAUI ticksForState:m.state];
    _check.frame = CGRectMake(right - 20, ty, 20, 12);
    _time.frame = CGRectMake(right - 22 - 110, ty, 110, 13);
    if (voice) _check.frame = CGRectMake(right - 18, cy + (c.height - 12) / 2, 20, 12);   // ticks at the end of the line
  } else {
    _time.frame = CGRectMake(right - 110, ty, 110, 13);
  }
  if ([m.reactions count]) {
    // Messages tapbacks: round bubbles (mine green, the others grey) overlapping each other on the upper corner of the
    // message, with the two small "thought" dots trailing outwards; the message moves down to make room for them
    NSMutableArray *emo = [NSMutableArray array], *mineE = [NSMutableArray array];
    NSMutableArray *mineIdx = [NSMutableArray array];
    for (NSDictionary *r in m.reactions) {                                         // one bubble per person who reacted
      NSString *e = [r objectForKey:@"emoji"]; if (![e length]) continue;
      [emo addObject:e]; [mineIdx addObject:[NSNumber numberWithBool:[[r objectForKey:@"who"] isEqualToString:WAT(@"You")]]];
    }
    while ([emo count] > 3) { [emo removeObjectAtIndex:0]; [mineIdx removeObjectAtIndex:0]; }
    (void)mineE;
    CGFloat D = 30, step = 21, pad = 11, n = MAX(1, [emo count]);
    CGFloat iw = D + step * (n - 1) + pad, ih = D + 11;
    BOOL left = m.outgoing;                                                       // on my messages the tapback sits top-left, its dots trail left
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(iw, ih), NO, 0);
    NSUInteger k;
    for (k = 0; k < [emo count]; k++) {
      NSString *e = [emo objectAtIndex:k]; BOOL mine = [[mineIdx objectAtIndex:k] boolValue];
      CGFloat x = left ? pad + k * step : k * step;
      UIColor *fill = mine ? WAGreen() : WA_RGB(58, 58, 60);
      BOOL tailHere = left ? (k == 0) : (k == [emo count] - 1);
      if (tailHere) {                                                             // the dots, behind the bubble
        CGFloat tx = left ? x - 4 : x + D - 5;
        [[UIColor blackColor] setFill]; [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(tx - 1.5f, D - 7.5f, 12, 12)] fill];
        [fill setFill]; [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(tx, D - 6, 9, 9)] fill];
        CGFloat t2 = left ? x - 9 : x + D + 4;
        [[UIColor blackColor] setFill]; [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(t2 - 1, D + 4, 6.5f, 6.5f)] fill];
        [fill setFill]; [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(t2, D + 5, 4.5f, 4.5f)] fill];
      }
      [[UIColor blackColor] setFill]; [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(x - 2, -2 + 2, D + 4, D + 4)] fill];   // a black rim separates the bubbles
      [fill setFill]; [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(x, 2, D, D)] fill];
      UIFont *ef = [UIFont systemFontOfSize:17];                                     // emoji iOS 12 lacks as pictures, all centred the same way
      NSAttributedString *ea = [WAUI emojiAttributed:e font:ef color:[UIColor whiteColor]];
      if (!ea) ea = [[NSAttributedString alloc] initWithString:e attributes:[NSDictionary dictionaryWithObject:ef forKey:NSFontAttributeName]];
      CGRect eb = [ea boundingRectWithSize:CGSizeMake(100, 100) options:NSStringDrawingUsesLineFragmentOrigin context:nil];
      [ea drawWithRect:CGRectMake(x + (D - eb.size.width) / 2, 2 + (D - eb.size.height) / 2, eb.size.width, eb.size.height) options:NSStringDrawingUsesLineFragmentOrigin context:nil];
    }
    UIImage *tap = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext();
    CGFloat bubbleTop = _bubble.frame.origin.y + (bare ? 8 : 0), dy = MAX(0, 26 - bubbleTop);   // the visible top (a photo sits 8 pt inside its invisible bubble): every tapback overlaps the same way
    for (UIView *v in self.contentView.subviews) if (v != _react && v.tag != 4242) { CGRect f = v.frame; f.origin.y += dy; v.frame = f; }
    _react.hidden = NO; _react.text = nil; _react.backgroundColor = [UIColor clearColor];   // invisible: only marks where a tap shows who reacted
    _react.layer.borderWidth = 0; _react.layer.shouldRasterize = NO;
    CGFloat ry = MAX(0, _bubble.frame.origin.y + (bare ? 8 : 0) - 26);
    _react.frame = left ? CGRectMake(bx - pad + 2, ry, iw, ih) : CGRectMake(bx + bw - iw + pad - 2, ry, iw, ih);
    UIImageView *tiv = (UIImageView *)[self.contentView viewWithTag:4242];
    if (!tiv) { tiv = [[UIImageView alloc] init]; tiv.tag = 4242; [self.contentView addSubview:tiv]; }
    tiv.hidden = NO; tiv.image = tap; tiv.frame = _react.frame;
    [self.contentView bringSubviewToFront:tiv];
  }
}
@end

@implementation WATypingView
- (id)initWithWidth:(CGFloat)w outgoing:(BOOL)out {
  self = [super initWithFrame:CGRectMake(0, 0, w, 54)];
  if (self) {
    self.backgroundColor = [UIColor clearColor];
    CGFloat bw = 66, bx = out ? w - bw - 10 : 10;
    UIImageView *b = [[UIImageView alloc] initWithImage:out ? [WAUI bubbleOutgoing] : [WAUI bubbleIncoming]];
    b.frame = CGRectMake(bx, 4, bw, 34);
    [self addSubview:b];
    UIColor *dot = out ? WA_RGB(88, 128, 70) : WA_RGB(140, 140, 140);
    CGFloat startX = bx + (out ? 14 : 14 + [WAUI tailWidth]);
    for (int i = 0; i < 3; i++) {
      CALayer *d = [CALayer layer];
      d.bounds = CGRectMake(0, 0, 8, 8); d.cornerRadius = 4; d.backgroundColor = [dot CGColor];
      d.position = CGPointMake(startX + 4 + i * 13, 4 + 16);
      d.opacity = 0.3;
      [self.layer addSublayer:d];
      CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"opacity"];
      a.fromValue = [NSNumber numberWithFloat:0.3]; a.toValue = [NSNumber numberWithFloat:1.0];
      a.duration = 0.5; a.autoreverses = YES; a.repeatCount = HUGE_VALF;
      a.beginTime = CACurrentMediaTime() + i * 0.17; a.fillMode = kCAFillModeBackwards;
      [d addAnimation:a forKey:@"typing"];
    }
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(out ? w - 10 - 130 : 14, 38, 130, 13)];
    l.text = WAT(@"sta scrivendo..."); l.font = [UIFont italicSystemFontOfSize:11];
    l.textColor = WA_RGB(90, 96, 108); l.backgroundColor = [UIColor clearColor];
    l.textAlignment = out ? NSTextAlignmentRight : NSTextAlignmentLeft;
    [self addSubview:l];
  }
  return self;
}
@end


// The video player: pinch / double-tap to zoom, scrubber, sound on in the background and on the lock screen.
// Swiping it away while it plays hands the video to the chat, where it keeps playing inside its bubble.
AVPlayer *gInlinePlayer = nil;
__weak WAMessage *gInlineMsg = nil;
NSString *const WAInlineVideoChanged = @"WAInlineVideoChanged";
static AVPlayer *gNowVideo = nil; static NSString *gNowVideoTitle = nil;

static void WAPublishVideoNowPlaying(void) {
  AVPlayer *p = gNowVideo; if (!p) return;
  NSMutableDictionary *i = [NSMutableDictionary dictionary];
  [i setObject:(gNowVideoTitle ? gNowVideoTitle : @"Video") forKey:MPMediaItemPropertyTitle];
  [i setObject:@"WhatsApp" forKey:MPMediaItemPropertyArtist];
  double d = CMTimeGetSeconds(p.currentItem.duration), t = CMTimeGetSeconds(p.currentTime);
  if (d > 0) [i setObject:[NSNumber numberWithDouble:d] forKey:MPMediaItemPropertyPlaybackDuration];
  if (t >= 0) [i setObject:[NSNumber numberWithDouble:t] forKey:MPNowPlayingInfoPropertyElapsedPlaybackTime];
  [i setObject:[NSNumber numberWithDouble:p.rate] forKey:MPNowPlayingInfoPropertyPlaybackRate];
  [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo = i;
}
static void WAWireRemote(void) {
  static BOOL wired; if (wired) return; wired = YES;
  MPRemoteCommandCenter *rc = [MPRemoteCommandCenter sharedCommandCenter];
  [rc.playCommand addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *e) {
    if (gNowVideo) { [gNowVideo play]; WAPublishVideoNowPlaying(); [[NSNotificationCenter defaultCenter] postNotificationName:WAInlineVideoChanged object:nil]; return MPRemoteCommandHandlerStatusSuccess; }
    if (!gCurrentAudio) return MPRemoteCommandHandlerStatusNoActionableNowPlayingItem; [gCurrentAudio resume]; return MPRemoteCommandHandlerStatusSuccess; }];
  [rc.pauseCommand addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *e) {
    if (gNowVideo) { [gNowVideo pause]; WAPublishVideoNowPlaying(); [[NSNotificationCenter defaultCenter] postNotificationName:WAInlineVideoChanged object:nil]; return MPRemoteCommandHandlerStatusSuccess; }
    if (!gCurrentAudio) return MPRemoteCommandHandlerStatusNoActionableNowPlayingItem; [gCurrentAudio pauseOnly]; return MPRemoteCommandHandlerStatusSuccess; }];
  [rc.togglePlayPauseCommand addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *e) {
    if (gNowVideo) { if (gNowVideo.rate > 0) [gNowVideo pause]; else [gNowVideo play]; WAPublishVideoNowPlaying(); [[NSNotificationCenter defaultCenter] postNotificationName:WAInlineVideoChanged object:nil]; return MPRemoteCommandHandlerStatusSuccess; }
    if (!gCurrentAudio) return MPRemoteCommandHandlerStatusNoActionableNowPlayingItem; [gCurrentAudio toggle]; return MPRemoteCommandHandlerStatusSuccess; }];
  if (@available(iOS 9.1, *)) [rc.changePlaybackPositionCommand addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *e) {
    NSTimeInterval pt = ((MPChangePlaybackPositionCommandEvent *)e).positionTime;
    if (gNowVideo) { [gNowVideo seekToTime:CMTimeMakeWithSeconds(pt, 600)]; WAPublishVideoNowPlaying(); return MPRemoteCommandHandlerStatusSuccess; }
    if (!gCurrentAudio) return MPRemoteCommandHandlerStatusNoActionableNowPlayingItem; [gCurrentAudio seekTo:pt]; return MPRemoteCommandHandlerStatusSuccess; }];
}
// Background: the picture is unhooked (iOS would pause a visible video), the sound goes on; back in front it continues.
static BOOL gVideoWanted;                    // the user wants it playing (AVPlayer's own rate drops to 0 as the app leaves)
static NSHashTable *gVideoLayers;           // every layer showing a video right now
static void WATrackVideoLayer(AVPlayerLayer *l) { if (!gVideoLayers) gVideoLayers = [NSHashTable weakObjectsHashTable]; if (l) [gVideoLayers addObject:l]; }
static void WAVideoLifecycle(void) {
  static BOOL wired; if (wired) return; wired = YES;
  NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
  [nc addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *n) { if (gNowVideo) gVideoWanted = gNowVideo.rate > 0 || gVideoWanted; }];
  [nc addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *n) {
    if (!gNowVideo || !gVideoWanted) return;
    for (AVPlayerLayer *l in [gVideoLayers allObjects]) if (l.player == gNowVideo) { l.player = nil; [l setValue:@YES forKey:@"waDetached"]; }
    [[AVAudioSession sharedInstance] setActive:YES error:NULL];
    [gNowVideo play];
  }];
  [nc addObserverForName:UIApplicationWillEnterForegroundNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *n) {
    if (!gNowVideo) return;
    for (AVPlayerLayer *l in [gVideoLayers allObjects]) if ([[l valueForKey:@"waDetached"] boolValue]) { l.player = gNowVideo; [l setValue:@NO forKey:@"waDetached"]; }
    if (gVideoWanted) dispatch_async(dispatch_get_main_queue(), ^{ [gNowVideo play]; [[NSNotificationCenter defaultCenter] postNotificationName:WAInlineVideoChanged object:nil]; });
  }];
}
void WASetVideoWanted(BOOL on) { gVideoWanted = on; }
// First tap on a video in the chat: it plays inside its bubble.
void WAStartInlineVideo(WAMessage *m, NSString *path, NSString *title) {
  if (![path length]) return;
  AVAudioSession *as = [AVAudioSession sharedInstance];
  [as setCategory:AVAudioSessionCategoryPlayback error:NULL]; [as setActive:YES error:NULL];
  [[UIApplication sharedApplication] beginReceivingRemoteControlEvents];
  [WAAudioView stopCurrent];
  if (gInlinePlayer) [gInlinePlayer pause];
  AVPlayer *p = [AVPlayer playerWithURL:[NSURL fileURLWithPath:path]];
  gInlinePlayer = p; gInlineMsg = m; gNowVideo = p; gNowVideoTitle = title; gVideoWanted = YES;
  WAWireRemote(); WAVideoLifecycle();
  AVPlayerItem *it = p.currentItem;
  [[NSNotificationCenter defaultCenter] addObserverForName:AVPlayerItemDidPlayToEndTimeNotification object:it queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *n) {
    if (gInlinePlayer && gInlinePlayer.currentItem == it) WAStopInlineVideo(); }];
  [p play];
  WAPublishVideoNowPlaying();
  [[NSNotificationCenter defaultCenter] postNotificationName:WAInlineVideoChanged object:nil];
}
void WAStopInlineVideo(void) {
  if (gInlinePlayer == gNowVideo) gVideoWanted = NO;
  if (gInlinePlayer) { [gInlinePlayer pause]; if (gNowVideo == gInlinePlayer) { gNowVideo = nil; [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo = nil; } }
  gInlinePlayer = nil; gInlineMsg = nil;
  [[NSNotificationCenter defaultCenter] postNotificationName:WAInlineVideoChanged object:nil];
}

@interface WAPlayerSurface : UIView
@end
@implementation WAPlayerSurface
+ (Class)layerClass { return [AVPlayerLayer class]; }
@end

@interface WAVideoPlayer () <UIScrollViewDelegate>
@end
@implementation WAVideoPlayer {
  AVPlayer *_player; WAMessage *_msg; NSString *_title;
  UIScrollView *_zoom; WAPlayerSurface *_surface;
  UIView *_chrome; UIButton *_close, *_playBtn; UISlider *_slider; UILabel *_cur, *_left;
  id _obs; BOOL _scrubbing; NSTimer *_hide;
  CGPoint _panStart;
}
+ (void)play:(NSString *)path from:(UIViewController *)vc { [self play:path message:nil title:nil from:vc]; }
+ (void)play:(NSString *)path message:(WAMessage *)m title:(NSString *)title from:(UIViewController *)vc {
  AVAudioSession *as = [AVAudioSession sharedInstance];
  [as setCategory:AVAudioSessionCategoryPlayback error:NULL]; [as setActive:YES error:NULL];
  [[UIApplication sharedApplication] beginReceivingRemoteControlEvents];
  [WAAudioView stopCurrent];
  WAVideoPlayer *p = [[WAVideoPlayer alloc] init];
  if (m && m == gInlineMsg && gInlinePlayer) { p->_player = gInlinePlayer; gInlinePlayer = nil; gInlineMsg = nil; [[NSNotificationCenter defaultCenter] postNotificationName:WAInlineVideoChanged object:nil]; }   // back to full screen, same spot
  else { WAStopInlineVideo(); p->_player = [AVPlayer playerWithURL:[NSURL fileURLWithPath:path]]; }
  p->_msg = m; p->_title = title;
  p.modalPresentationStyle = UIModalPresentationOverFullScreen; p.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
  [vc presentViewController:p animated:YES completion:^{ [p->_player play]; [p syncUI]; }];
}
- (BOOL)prefersStatusBarHidden { return YES; }
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [[UIApplication sharedApplication] setStatusBarHidden:YES withAnimation:UIStatusBarAnimationFade]; }   // full screen: no clock/battery bar (the app manages the status bar itself)
- (void)viewWillDisappear:(BOOL)animated { [super viewWillDisappear:animated]; [[UIApplication sharedApplication] setStatusBarHidden:NO withAnimation:UIStatusBarAnimationFade]; }
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = [UIColor blackColor];
  gNowVideo = _player; gNowVideoTitle = _title; gVideoWanted = YES; WAWireRemote(); WAVideoLifecycle();
  _zoom = [[UIScrollView alloc] initWithFrame:self.view.bounds]; _zoom.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  _zoom.delegate = self; _zoom.minimumZoomScale = 1; _zoom.maximumZoomScale = 5; _zoom.showsVerticalScrollIndicator = _zoom.showsHorizontalScrollIndicator = NO;
  if (@available(iOS 11.0, *)) _zoom.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
  [self.view addSubview:_zoom];
  _surface = [[WAPlayerSurface alloc] initWithFrame:_zoom.bounds];
  ((AVPlayerLayer *)_surface.layer).player = _player; ((AVPlayerLayer *)_surface.layer).videoGravity = AVLayerVideoGravityResizeAspect;
  WATrackVideoLayer((AVPlayerLayer *)_surface.layer);
  [_zoom addSubview:_surface];
  UITapGestureRecognizer *dt = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(doubleTap:)]; dt.numberOfTapsRequired = 2; [_zoom addGestureRecognizer:dt];
  UITapGestureRecognizer *st = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(toggleChrome)]; [st requireGestureRecognizerToFail:dt]; [_zoom addGestureRecognizer:st];
  UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(panned:)]; [self.view addGestureRecognizer:pan];
  // controls
  _chrome = [[UIView alloc] initWithFrame:self.view.bounds]; _chrome.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight; _chrome.userInteractionEnabled = YES;
  _chrome.backgroundColor = [UIColor clearColor];
  [self.view addSubview:_chrome];
  _close = WAGlassButton(CGRectMake(16, 16, 40, 40), WAGlyph(@"close", 16, [UIColor whiteColor]));
  [_close addTarget:self action:@selector(closeTapped) forControlEvents:UIControlEventTouchUpInside]; [_chrome addSubview:_close];
  _playBtn = WAGlassButton(CGRectMake(0, 0, 64, 64), nil);
  [_playBtn addTarget:self action:@selector(playTapped) forControlEvents:UIControlEventTouchUpInside]; [_chrome addSubview:_playBtn];
  UIView *bottom = WAGlassView(CGRectMake(16, 0, 100, 44), 22); bottom.tag = 31; [_chrome addSubview:bottom];
  _cur = [[UILabel alloc] init]; _left = [[UILabel alloc] init];
  for (UILabel *l in [NSArray arrayWithObjects:_cur, _left, nil]) { l.font = [UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightMedium]; l.textColor = [UIColor whiteColor]; l.backgroundColor = [UIColor clearColor]; [_chrome addSubview:l]; }
  _left.textAlignment = NSTextAlignmentRight;
  _slider = [[UISlider alloc] init]; _slider.minimumTrackTintColor = [UIColor whiteColor]; _slider.maximumTrackTintColor = [UIColor colorWithWhite:1 alpha:0.3f];
  { UIGraphicsBeginImageContextWithOptions(CGSizeMake(14, 14), NO, 0); [[UIColor whiteColor] setFill]; [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, 14, 14)] fill];
    UIImage *th = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext(); [_slider setThumbImage:th forState:UIControlStateNormal]; }
  [_slider addTarget:self action:@selector(scrubStart) forControlEvents:UIControlEventTouchDown];
  [_slider addTarget:self action:@selector(scrubbed) forControlEvents:UIControlEventValueChanged];
  [_slider addTarget:self action:@selector(scrubEnd) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
  [_chrome addSubview:_slider];
  __weak WAVideoPlayer *ws = self;
  _obs = [_player addPeriodicTimeObserverForInterval:CMTimeMake(1, 10) queue:dispatch_get_main_queue() usingBlock:^(CMTime t) { [ws syncUI]; }];
  NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
  [nc addObserver:self selector:@selector(ended:) name:AVPlayerItemDidPlayToEndTimeNotification object:_player.currentItem];
  [self armHide];
}
- (void)viewDidLayoutSubviews {
  [super viewDidLayoutSubviews];
  CGFloat W = self.view.bounds.size.width, H = self.view.bounds.size.height, st = 0, sb = 0;
  if (@available(iOS 11.0, *)) { st = self.view.safeAreaInsets.top; sb = self.view.safeAreaInsets.bottom; }
  if (_zoom.zoomScale <= 1.01f) { _surface.frame = _zoom.bounds; _zoom.contentSize = _zoom.bounds.size; }
  _close.frame = CGRectMake(16, st + 10, 40, 40);
  _playBtn.center = CGPointMake(W / 2, H / 2);
  UIView *bottom = [_chrome viewWithTag:31]; bottom.frame = CGRectMake(16, H - sb - 16 - 44, W - 32, 44);
  _cur.frame = CGRectMake(30, bottom.frame.origin.y, 44, 44); _left.frame = CGRectMake(W - 30 - 48, bottom.frame.origin.y, 48, 44);
  _slider.frame = CGRectMake(80, bottom.frame.origin.y + 7, W - 80 - 84, 30);
}
- (UIView *)viewForZoomingInScrollView:(UIScrollView *)s { return _surface; }
- (void)doubleTap:(UITapGestureRecognizer *)g {
  if (_zoom.zoomScale > 1.01f) [_zoom setZoomScale:1 animated:YES];
  else { CGPoint p = [g locationInView:_surface]; CGFloat k = 2.5f; [_zoom zoomToRect:CGRectMake(p.x - _zoom.bounds.size.width / k / 2, p.y - _zoom.bounds.size.height / k / 2, _zoom.bounds.size.width / k, _zoom.bounds.size.height / k) animated:YES]; }
}
- (NSString *)fmt:(double)t { if (!(t >= 0)) t = 0; int s = (int)t; return [NSString stringWithFormat:@"%d:%02d", s / 60, s % 60]; }
- (void)syncUI {
  double d = CMTimeGetSeconds(_player.currentItem.duration), t = CMTimeGetSeconds(_player.currentTime);
  if (!_scrubbing && d > 0) _slider.value = (float)(t / d);
  _cur.text = [self fmt:t]; _left.text = d > 0 ? [@"-" stringByAppendingString:[self fmt:d - t]] : @"";
  UIImage *g;
  { UIGraphicsBeginImageContextWithOptions(CGSizeMake(24, 24), NO, 0); [[UIColor whiteColor] setFill];
    if (_player.rate > 0) { [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(5, 3, 5, 18) cornerRadius:1.5] fill]; [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(14, 3, 5, 18) cornerRadius:1.5] fill]; }
    else { UIBezierPath *b = [UIBezierPath bezierPath]; [b moveToPoint:CGPointMake(7, 3)]; [b addLineToPoint:CGPointMake(7, 21)]; [b addLineToPoint:CGPointMake(21, 12)]; [b closePath]; [b fill]; }
    g = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext(); }
  [_playBtn setImage:g forState:UIControlStateNormal];
  WAPublishVideoNowPlaying();
}
- (void)playTapped { if (_player.rate > 0) { [_player pause]; gVideoWanted = NO; } else { if (_slider.value >= 0.999f) [_player seekToTime:kCMTimeZero]; [_player play]; gVideoWanted = YES; } [self syncUI]; [self armHide]; }
- (void)scrubStart { _scrubbing = YES; [_hide invalidate]; }
- (void)scrubbed { double d = CMTimeGetSeconds(_player.currentItem.duration); if (d > 0) [_player seekToTime:CMTimeMakeWithSeconds(d * _slider.value, 600) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero]; }
- (void)scrubEnd { _scrubbing = NO; [self armHide]; }
- (void)armHide { [_hide invalidate]; _hide = [NSTimer scheduledTimerWithTimeInterval:3 target:self selector:@selector(autoHide) userInfo:nil repeats:NO]; }
- (void)autoHide { if (_player.rate > 0 && !_scrubbing) [UIView animateWithDuration:0.25 animations:^{ self->_chrome.alpha = 0; }]; }
- (void)toggleChrome { [UIView animateWithDuration:0.2 animations:^{ self->_chrome.alpha = self->_chrome.alpha > 0.5f ? 0 : 1; }]; [self armHide]; }
- (void)ended:(NSNotification *)n { [self syncUI]; [UIView animateWithDuration:0.2 animations:^{ self->_chrome.alpha = 1; }]; }
// swipe down (not zoomed) to close; while playing, the video goes on in the chat
- (void)panned:(UIPanGestureRecognizer *)g {
  if (_zoom.zoomScale > 1.01f) return;
  CGPoint t = [g translationInView:self.view];
  if (g.state == UIGestureRecognizerStateChanged) {
    CGFloat dy = MAX(0, t.y); _zoom.transform = CGAffineTransformMakeTranslation(t.x * 0.3f, dy);
    self.view.backgroundColor = [UIColor colorWithWhite:0 alpha:MAX(0.2f, 1 - dy / 400)]; _chrome.alpha = 0;
  } else if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled) {
    if (t.y > 110 || [g velocityInView:self.view].y > 900) [self closeKeepingPlayback:YES];
    else [UIView animateWithDuration:0.25 animations:^{ self->_zoom.transform = CGAffineTransformIdentity; self.view.backgroundColor = [UIColor blackColor]; self->_chrome.alpha = 1; }];
  }
}
- (void)closeTapped { [self closeKeepingPlayback:YES]; }
- (void)closeKeepingPlayback:(BOOL)keep {
  [_hide invalidate];
  if (_obs) { [_player removeTimeObserver:_obs]; _obs = nil; }
  [[NSNotificationCenter defaultCenter] removeObserver:self];
  ((AVPlayerLayer *)_surface.layer).player = nil;
  if (keep && _msg && _player.rate > 0) {                                            // keeps playing in its bubble, until it ends
    gInlinePlayer = _player; gInlineMsg = _msg;
    AVPlayerItem *it = _player.currentItem;
    [[NSNotificationCenter defaultCenter] addObserverForName:AVPlayerItemDidPlayToEndTimeNotification object:it queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *n) {
      if (gInlinePlayer && gInlinePlayer.currentItem == it) WAStopInlineVideo(); }];
  }
  else { [_player pause]; if (gNowVideo == _player) { gNowVideo = nil; gVideoWanted = NO; [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo = nil; } }
  [[NSNotificationCenter defaultCenter] postNotificationName:WAInlineVideoChanged object:nil];
  [self dismissViewControllerAnimated:YES completion:nil];
}
- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; if (_obs) [_player removeTimeObserver:_obs]; }
@end

void WASeedLinkPreview(NSString *url, NSString *title, NSString *desc, NSData *jpeg) { [WALinkPreview seedURL:url title:title desc:desc jpeg:jpeg]; }
