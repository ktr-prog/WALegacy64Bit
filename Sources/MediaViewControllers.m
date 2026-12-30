#import "MediaViewControllers.h"
#import <AudioToolbox/AudioToolbox.h>
#import "WAUI.h"
#import "WAViews.h"
#import "WAModels.h"
#import "WAPairing.h"
#import "WACallManager.h"
#import <AssetsLibrary/AssetsLibrary.h>
#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>

#pragma mark - All Media

@implementation MediaOverviewViewController {
  ALAssetsLibrary *_lib;
  NSMutableArray *_assets;
}

- (id)init {
  UICollectionViewFlowLayout *l = [[UICollectionViewFlowLayout alloc] init];
  l.itemSize = CGSizeMake(76, 76);
  l.minimumInteritemSpacing = 2; l.minimumLineSpacing = 2;
  l.sectionInset = UIEdgeInsetsMake(2, 2, 2, 2);
  self = [super initWithCollectionViewLayout:l];
  if (self) self.title = WAT(@"All Media");
  return self;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.collectionView.backgroundColor = [WAUI linen];
  [self.collectionView registerClass:[UICollectionViewCell class] forCellWithReuseIdentifier:@"m"];
  _assets = [NSMutableArray array];
  _lib = [[ALAssetsLibrary alloc] init];
  [_lib enumerateGroupsWithTypes:ALAssetsGroupSavedPhotos usingBlock:^(ALAssetsGroup *g, BOOL *stop) {
    if (g) {
      [g setAssetsFilter:[ALAssetsFilter allAssets]];
      [g enumerateAssetsWithOptions:NSEnumerationReverse usingBlock:^(ALAsset *a, NSUInteger i, BOOL *s) {
        if (a && [_assets count] < 500) [_assets addObject:a];
      }];
    } else {
      [self.collectionView reloadData];
    }
  } failureBlock:^(NSError *e) {
    [WAUI alert:WAT(@"Consenti l\u2019accesso alle Foto in Impostazioni per vedere i media.")];
  }];
}

- (NSInteger)collectionView:(UICollectionView *)cv numberOfItemsInSection:(NSInteger)s { return [_assets count]; }

- (UICollectionViewCell *)collectionView:(UICollectionView *)cv cellForItemAtIndexPath:(NSIndexPath *)ip {
  UICollectionViewCell *c = [cv dequeueReusableCellWithReuseIdentifier:@"m" forIndexPath:ip];
  UIImageView *iv = (UIImageView *)[c.contentView viewWithTag:7];
  if (!iv) {
    iv = [[UIImageView alloc] initWithFrame:c.contentView.bounds];
    iv.tag = 7; iv.contentMode = UIViewContentModeScaleAspectFill; iv.clipsToBounds = YES;
    [c.contentView addSubview:iv];
  }
  ALAsset *a = [_assets objectAtIndex:ip.item];
  iv.image = [UIImage imageWithCGImage:[a thumbnail]];
  return c;
}

- (void)collectionView:(UICollectionView *)cv didSelectItemAtIndexPath:(NSIndexPath *)ip {
  ALAsset *a = [_assets objectAtIndex:ip.item];
  CGImageRef full = [[a defaultRepresentation] fullScreenImage];
  if (!full) return;
  PhotoViewerViewController *v = [[PhotoViewerViewController alloc] initWithImage:[UIImage imageWithCGImage:full]];
  [self presentViewController:[[UINavigationController alloc] initWithRootViewController:v] animated:YES completion:nil];
}
@end

#pragma mark - Photo viewer

@interface PhotoViewerViewController () <UIScrollViewDelegate>
@end

@implementation PhotoViewerViewController {
  UIImage *_img;
  UIScrollView *_scroll;
  UIImageView *_iv;
}
@synthesize caption;
- (id)initWithImage:(UIImage *)image {
  self = [super init];
  if (self) _img = image;
  return self;
}
- (void)setDisplayImage:(UIImage *)image { if (!image) return; _img = image; _iv.image = image; }

// Pinch to zoom (1x - 4x), double tap toggles zoom, pan while zoomed. The image is always re-centred.
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = [UIColor blackColor];
  _scroll = [[UIScrollView alloc] initWithFrame:self.view.bounds];
  _scroll.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  _scroll.delegate = self;
  _scroll.minimumZoomScale = 1.0; _scroll.maximumZoomScale = 4.0;
  _scroll.showsHorizontalScrollIndicator = NO; _scroll.showsVerticalScrollIndicator = NO;
  _scroll.bouncesZoom = YES;
  [self.view addSubview:_scroll];
  _iv = [[UIImageView alloc] initWithFrame:_scroll.bounds];
  _iv.contentMode = UIViewContentModeScaleAspectFit; _iv.image = _img;
  [_scroll addSubview:_iv];
  UITapGestureRecognizer *dt = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(doubleTap:)];
  dt.numberOfTapsRequired = 2;
  [_scroll addGestureRecognizer:dt];
  if ([self.caption length]) {
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(0, self.view.bounds.size.height - 70, self.view.bounds.size.width, 40)];
    l.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    l.text = self.caption; l.textAlignment = NSTextAlignmentCenter; l.textColor = [UIColor whiteColor];
    l.backgroundColor = [UIColor colorWithRed:0 green:0 blue:0 alpha:0.5]; l.font = [UIFont systemFontOfSize:15];
    [self.view addSubview:l];
  }
  self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(done)];      // Done left, Save right
  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:WAT(@"Salva") style:UIBarButtonItemStyleBordered target:self action:@selector(saveToGallery)];
}
- (void)saveToGallery { if (_img) UIImageWriteToSavedPhotosAlbum(_img, self, @selector(image:didFinishSavingWithError:contextInfo:), NULL); }
- (void)image:(UIImage *)i didFinishSavingWithError:(NSError *)e contextInfo:(void *)c {
  UIAlertView *a = [[UIAlertView alloc] initWithTitle:e ? WAT(@"Non salvata") : WAT(@"Salvata nella galleria") message:e ? WAT(@"Consenti l'accesso alle foto in Impostazioni → Privacy.") : nil delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil]; [a show];
}
- (UIView *)viewForZoomingInScrollView:(UIScrollView *)sv { return _iv; }
- (void)scrollViewDidZoom:(UIScrollView *)sv {
  CGSize b = sv.bounds.size, c = sv.contentSize;
  CGFloat ox = c.width < b.width ? (b.width - c.width) / 2 : 0, oy = c.height < b.height ? (b.height - c.height) / 2 : 0;
  _iv.center = CGPointMake(c.width / 2 + ox, c.height / 2 + oy);
}
- (void)doubleTap:(UITapGestureRecognizer *)g {
  if (_scroll.zoomScale > 1.01) { [_scroll setZoomScale:1.0 animated:YES]; return; }
  CGPoint p = [g locationInView:_iv];
  CGFloat z = 2.5, w = _scroll.bounds.size.width / z, h = _scroll.bounds.size.height / z;
  [_scroll zoomToRect:CGRectMake(p.x - w / 2, p.y - h / 2, w, h) animated:YES];
}
- (void)viewDidLayoutSubviews {
  [super viewDidLayoutSubviews];
  if (_scroll.zoomScale <= 1.01) { _iv.frame = _scroll.bounds; _scroll.contentSize = _scroll.bounds.size; }
}
- (void)done { [self dismissViewControllerAnimated:YES completion:nil]; }
@end

@interface PhotoPagerViewController () <UIScrollViewDelegate>
@end
void WAVideoPoster(NSString *path, CGFloat maxSide, void (^done)(UIImage *img)) {
  if (![path length] || !done) return;
  static NSCache *cache; static dispatch_queue_t q;
  if (!cache) { cache = [[NSCache alloc] init]; cache.countLimit = 40; cache.totalCostLimit = 24 * 1024 * 1024; q = dispatch_queue_create("wa.poster", DISPATCH_QUEUE_SERIAL); }
  NSString *key = [NSString stringWithFormat:@"%@|%.0f", path, maxSide];
  UIImage *hit = [cache objectForKey:key]; if (hit) { done(hit); return; }
  dispatch_async(q, ^{ @autoreleasepool {
    AVAssetImageGenerator *g = [AVAssetImageGenerator assetImageGeneratorWithAsset:[AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:path] options:nil]];
    g.appliesPreferredTrackTransform = YES; g.maximumSize = CGSizeMake(maxSide, maxSide);
    g.requestedTimeToleranceBefore = kCMTimeZero; g.requestedTimeToleranceAfter = CMTimeMake(1, 2);
    CGImageRef cg = [g copyCGImageAtTime:CMTimeMake(1, 10) actualTime:NULL error:NULL];
    UIImage *im = cg ? [UIImage imageWithCGImage:cg] : nil; if (cg) CGImageRelease(cg);
    if (im) { [cache setObject:im forKey:key cost:(NSUInteger)(im.size.width * im.size.height * 4)]; }
    dispatch_async(dispatch_get_main_queue(), ^{ if (im) done(im); });
  } });
}

@implementation PhotoPagerViewController {
  NSArray *_imgs, *_vids; NSUInteger _start; UIScrollView *_pager; NSMutableArray *_kids; BOOL _laidOut, _autoplay, _appeared;
}
- (id)initWithImages:(NSArray *)images index:(NSUInteger)index { return [self initWithImages:images index:index videos:nil autoplay:NO]; }
- (id)initWithImages:(NSArray *)images index:(NSUInteger)index videos:(NSArray *)videos autoplay:(BOOL)autoplay {
  self = [super init]; if (self) { _imgs = images; _start = index; _vids = ([videos count] == [images count]) ? videos : nil; _autoplay = autoplay; } return self;
}
- (NSString *)videoAt:(NSUInteger)i { id v = i < [_vids count] ? [_vids objectAtIndex:i] : nil; return [v isKindOfClass:[NSString class]] ? v : nil; }
- (BOOL)isVideoAt:(NSUInteger)i { return i < [_vids count] && ![[_vids objectAtIndex:i] isKindOfClass:[NSNull class]]; }
- (void)playAt:(NSUInteger)i {
  NSString *p = [self videoAt:i];
  if (![p length] || ![[NSFileManager defaultManager] fileExistsAtPath:p]) { [WAUI alert:WAT(@"The video is still loading.")]; return; }
  [WAVideoPlayer play:p from:self];                                                 // full screen, no message: cannot be shrunk into the chat
}
- (void)playTapped:(UIButton *)b { [self playAt:(NSUInteger)b.tag]; }
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  if (!_appeared) { _appeared = YES; if (_autoplay && [self isVideoAt:_start]) [self playAt:_start]; }
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = [UIColor blackColor];
  _pager = [[UIScrollView alloc] initWithFrame:self.view.bounds];
  _pager.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  _pager.pagingEnabled = YES; _pager.delegate = self; _pager.showsHorizontalScrollIndicator = NO;
  [self.view addSubview:_pager];
  _kids = [NSMutableArray array];
  for (NSUInteger i = 0; i < [_imgs count]; i++) {
    PhotoViewerViewController *k = [[PhotoViewerViewController alloc] initWithImage:[_imgs objectAtIndex:i]];
    [self addChildViewController:k]; [_pager addSubview:k.view]; [k didMoveToParentViewController:self]; [_kids addObject:k];
    if ([self isVideoAt:i]) {                                                       // a video: its frame (sharp, from the file) with the chat's play badge
      UIButton *pb = [UIButton buttonWithType:UIButtonTypeCustom]; pb.frame = CGRectMake(0, 0, 52, 52); pb.tag = (NSInteger)i;
      [pb setImage:[WAUI playBadge] forState:UIControlStateNormal]; pb.adjustsImageWhenHighlighted = YES;
      NSString *vp = [self videoAt:i];
      if ([vp length]) { __weak PhotoViewerViewController *wk = k; CGFloat side = MIN(1280, MAX([UIScreen mainScreen].bounds.size.width, [UIScreen mainScreen].bounds.size.height) * [UIScreen mainScreen].scale);
        WAVideoPoster(vp, side, ^(UIImage *img) { [wk setDisplayImage:img]; }); }
      pb.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin | UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
      pb.center = CGPointMake(k.view.bounds.size.width / 2, k.view.bounds.size.height / 2);
      [pb addTarget:self action:@selector(playTapped:) forControlEvents:UIControlEventTouchUpInside];
      [k.view addSubview:pb];
    }
  }
  self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(done)];      // Done left, Save right
  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:WAT(@"Salva") style:UIBarButtonItemStyleBordered target:self action:@selector(saveCurrent)];
  [self updateTitle];
}
- (void)viewDidLayoutSubviews {
  [super viewDidLayoutSubviews];
  CGSize b = _pager.bounds.size; NSUInteger i, n = [_kids count];
  NSUInteger cur = b.width > 0 ? (NSUInteger)(_pager.contentOffset.x / b.width + 0.5) : _start;
  if (!_laidOut) { cur = _start; _laidOut = YES; }
  for (i = 0; i < n; i++) [[(UIViewController *)[_kids objectAtIndex:i] view] setFrame:CGRectMake(i * b.width, 0, b.width, b.height)];
  _pager.contentSize = CGSizeMake(n * b.width, b.height);
  [_pager setContentOffset:CGPointMake(MIN(cur, n ? n - 1 : 0) * b.width, 0) animated:NO];
}
- (NSUInteger)current { CGFloat w = _pager.bounds.size.width; return w > 0 ? MIN((NSUInteger)(_pager.contentOffset.x / w + 0.5), [_imgs count] - 1) : 0; }
- (void)updateTitle { self.title = [NSString stringWithFormat:WAT(@"%lu di %lu"), (unsigned long)[self current] + 1, (unsigned long)[_imgs count]]; }
- (void)scrollViewDidScroll:(UIScrollView *)sv { [self updateTitle]; }
- (void)saveCurrent {
  NSUInteger i = [self current];
  if ([self isVideoAt:i]) {                                                         // a video page saves the video
    NSString *p = [self videoAt:i];
    if ([p length] && UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(p)) UISaveVideoAtPathToSavedPhotosAlbum(p, self, @selector(video:didFinishSavingWithError:contextInfo:), NULL);
    else [WAUI alert:WAT(@"The video is still loading.")];
    return;
  }
  UIImageWriteToSavedPhotosAlbum([_imgs objectAtIndex:i], self, @selector(image:didFinishSavingWithError:contextInfo:), NULL);
}
- (void)video:(NSString *)p didFinishSavingWithError:(NSError *)e contextInfo:(void *)c { [self image:nil didFinishSavingWithError:e contextInfo:c]; }
- (void)image:(UIImage *)i didFinishSavingWithError:(NSError *)e contextInfo:(void *)c {
  UIAlertView *a = [[UIAlertView alloc] initWithTitle:e ? WAT(@"Non salvata") : WAT(@"Salvata nella galleria") message:e ? WAT(@"Consenti l'accesso alle foto in Impostazioni → Privacy.") : nil delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil]; [a show];
}
- (void)done { [self dismissViewControllerAnimated:YES completion:nil]; }
@end

#pragma mark - Call icons (iOS 6 style, drawn in code)

// kinds: 0 mute, 1 keypad, 2 speaker, 3 add, 4 hold, 5 contacts, 6 camera, 7 flip
static UIImage *CallIcon(int k, CGFloat s) {
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(s, s), NO, 0);
  CGContextRef c = UIGraphicsGetCurrentContext();
  CGContextSetShadowWithColor(c, CGSizeMake(0, -1), 1.5f, [[UIColor colorWithWhite:0 alpha:0.9f] CGColor]);
  [[UIColor whiteColor] setFill]; [[UIColor whiteColor] setStroke];
  CGFloat lw = s * 0.07f;
  if (k == 0) {
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(s*.37f, s*.10f, s*.26f, s*.44f) cornerRadius:s*.13f] fill];
    UIBezierPath *u = [UIBezierPath bezierPathWithArcCenter:CGPointMake(s*.5f, s*.42f) radius:s*.22f startAngle:0 endAngle:M_PI clockwise:YES];
    u.lineWidth = lw; [u stroke];
    UIBezierPath *st = [UIBezierPath bezierPath]; st.lineWidth = lw; st.lineCapStyle = kCGLineCapRound;
    [st moveToPoint:CGPointMake(s*.5f, s*.64f)]; [st addLineToPoint:CGPointMake(s*.5f, s*.80f)];
    [st moveToPoint:CGPointMake(s*.36f, s*.82f)]; [st addLineToPoint:CGPointMake(s*.64f, s*.82f)]; [st stroke];
    CGContextSetShadowWithColor(c, CGSizeZero, 0, NULL);
    [[UIColor colorWithWhite:0.1f alpha:1] setStroke];
    UIBezierPath *g = [UIBezierPath bezierPath]; g.lineWidth = lw * 2.6f; g.lineCapStyle = kCGLineCapRound;
    [g moveToPoint:CGPointMake(s*.20f, s*.14f)]; [g addLineToPoint:CGPointMake(s*.82f, s*.88f)]; [g stroke];
    [[UIColor whiteColor] setStroke];
    UIBezierPath *sl = [UIBezierPath bezierPath]; sl.lineWidth = lw; sl.lineCapStyle = kCGLineCapRound;
    [sl moveToPoint:CGPointMake(s*.20f, s*.14f)]; [sl addLineToPoint:CGPointMake(s*.82f, s*.88f)]; [sl stroke];
  } else if (k == 1) {
    for (int r = 0; r < 3; r++) for (int q = 0; q < 3; q++) {
      CGFloat cx = s*(.24f + .26f*q), cy = s*(.24f + .26f*r), rr = s*.075f;
      [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(cx-rr, cy-rr, rr*2, rr*2)] fill];
    }
  } else if (k == 2) {
    UIBezierPath *sp = [UIBezierPath bezierPath];
    [sp moveToPoint:CGPointMake(s*.10f, s*.39f)]; [sp addLineToPoint:CGPointMake(s*.26f, s*.39f)]; [sp addLineToPoint:CGPointMake(s*.44f, s*.22f)];
    [sp addLineToPoint:CGPointMake(s*.44f, s*.78f)]; [sp addLineToPoint:CGPointMake(s*.26f, s*.61f)]; [sp addLineToPoint:CGPointMake(s*.10f, s*.61f)];
    [sp closePath]; [sp fill];
    for (int i = 0; i < 3; i++) {
      UIBezierPath *a = [UIBezierPath bezierPathWithArcCenter:CGPointMake(s*.44f, s*.5f) radius:s*(.14f + .12f*i) startAngle:-M_PI/4 endAngle:M_PI/4 clockwise:YES];
      a.lineWidth = lw; a.lineCapStyle = kCGLineCapRound; [a stroke];
    }
  } else if (k == 3) {
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(s*.14f, s*.43f, s*.72f, s*.14f) cornerRadius:s*.03f] fill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(s*.43f, s*.14f, s*.14f, s*.72f) cornerRadius:s*.03f] fill];
  } else if (k == 4) {
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(s*.24f, s*.16f, s*.20f, s*.68f) cornerRadius:s*.04f] fill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(s*.56f, s*.16f, s*.20f, s*.68f) cornerRadius:s*.04f] fill];
  } else if (k == 5) {
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(s*.33f, s*.12f, s*.34f, s*.34f)] fill];
    UIBezierPath *b = [UIBezierPath bezierPath];
    [b moveToPoint:CGPointMake(s*.14f, s*.88f)];
    [b addCurveToPoint:CGPointMake(s*.5f, s*.50f) controlPoint1:CGPointMake(s*.14f, s*.62f) controlPoint2:CGPointMake(s*.30f, s*.50f)];
    [b addCurveToPoint:CGPointMake(s*.86f, s*.88f) controlPoint1:CGPointMake(s*.70f, s*.50f) controlPoint2:CGPointMake(s*.86f, s*.62f)];
    [b closePath]; [b fill];
  } else if (k == 6) {
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(s*.10f, s*.28f, s*.54f, s*.44f) cornerRadius:s*.06f] fill];
    UIBezierPath *t = [UIBezierPath bezierPath];
    [t moveToPoint:CGPointMake(s*.68f, s*.48f)]; [t addLineToPoint:CGPointMake(s*.92f, s*.30f)]; [t addLineToPoint:CGPointMake(s*.92f, s*.70f)]; [t addLineToPoint:CGPointMake(s*.68f, s*.52f)];
    [t closePath]; [t fill];
  } else if (k == 8) {                                                   // hang-up handset
    UIBezierPath *hs = [UIBezierPath bezierPathWithArcCenter:CGPointMake(s*.5f, s*.80f) radius:s*.36f startAngle:(CGFloat)(1.16*M_PI) endAngle:(CGFloat)(1.84*M_PI) clockwise:YES];
    hs.lineWidth = s*.17f; hs.lineCapStyle = kCGLineCapRound; [hs stroke];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(s*.08f, s*.46f, s*.22f, s*.22f) cornerRadius:s*.05f] fill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(s*.70f, s*.46f, s*.22f, s*.22f) cornerRadius:s*.05f] fill];
  } else {
    for (int i = 0; i < 2; i++) {
      UIBezierPath *a = [UIBezierPath bezierPathWithArcCenter:CGPointMake(s*.5f, s*.5f) radius:s*.30f startAngle:(i ? M_PI : 0) + 0.5 endAngle:(i ? M_PI : 0) + M_PI - 0.5 clockwise:YES];
      a.lineWidth = lw; a.lineCapStyle = kCGLineCapRound; [a stroke];
      CGPoint e = CGPointMake(s*.5f + s*.30f*cos((i ? M_PI : 0) + M_PI - 0.5), s*.5f + s*.30f*sin((i ? M_PI : 0) + M_PI - 0.5));
      CGFloat d = i ? -1 : 1;
      UIBezierPath *h = [UIBezierPath bezierPath];
      [h moveToPoint:CGPointMake(e.x - d*s*.10f, e.y - d*s*.02f)]; [h addLineToPoint:CGPointMake(e.x + d*s*.10f, e.y - d*s*.02f)]; [h addLineToPoint:CGPointMake(e.x, e.y + d*s*.12f)];
      [h closePath]; [h fill];
    }
  }
  UIImage *im = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  return im;
}

#pragma mark - Call (local test)

@implementation CallViewController {
  NSString *_name;
  BOOL _video, _speaker, _camOn, _ended;
  AVCaptureSession *_session;
  AVCaptureDeviceInput *_camInput;
  AVCaptureVideoPreviewLayer *_preview;
  UILabel *_timeLabel, *_camOffLabel;
  UIImageView *_avatar;
  UIButton *_speakerBtn, *_camBtn, *_flipBtn, *_muteBtn, *_holdBtn;
  UIView *_grid;
  BOOL _backCam;
  NSTimer *_timer;
  NSDate *_start;
  // ringing / connection state
  BOOL _incoming, _connected;
  AVAudioPlayer *_ring;
  NSTimer *_vibe;
  UIView *_ringPanel, *_knob, *_track;
  UIButton *_endBtn;
  UILabel *_slideLabel;
  CGFloat _knobMax;
}

- (id)initWithName:(NSString *)name video:(BOOL)video {
  return [self initWithName:name video:video incoming:NO];
}
- (id)initWithName:(NSString *)name video:(BOOL)video incoming:(BOOL)incoming {
  self = [super init];
  if (self) { _name = [name copy]; _video = video; _incoming = incoming; [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(remoteEnded:) name:@"WACallEnded" object:nil]; }
  return self;
}

// Generates a 16-bit mono WAV in memory: classic double-ring (two bursts, then silence), no bundled audio file needed.
static NSData *RingData(BOOL incoming) {
  const int sr = 8000, secs = 4;
  int n = sr * secs;
  NSMutableData *d = [NSMutableData dataWithLength:44 + n * 2];
  uint8_t *h = (uint8_t *)[d mutableBytes];
  #define W32(o, v) do { uint32_t _v = (v); h[o] = _v & 255; h[o+1] = (_v >> 8) & 255; h[o+2] = (_v >> 16) & 255; h[o+3] = (_v >> 24) & 255; } while (0)
  #define W16(o, v) do { uint32_t _v = (v); h[o] = _v & 255; h[o+1] = (_v >> 8) & 255; } while (0)
  memcpy(h, "RIFF", 4); W32(4, 36 + n * 2); memcpy(h + 8, "WAVEfmt ", 8); W32(16, 16); W16(20, 1); W16(22, 1);
  W32(24, sr); W32(28, sr * 2); W16(32, 2); W16(34, 16); memcpy(h + 36, "data", 4); W32(40, n * 2);
  int16_t *pcm = (int16_t *)(h + 44);
  for (int i = 0; i < n; i++) {
    double t = (double)i / sr, ph = fmod(t, 4.0);
    BOOL on = incoming ? ((ph < 0.4) || (ph > 0.6 && ph < 1.0)) : (ph < 1.0);
    double v = 0;
    if (on) {
      double f1 = incoming ? 880 : 425, f2 = incoming ? 1320 : 425;
      v = 0.35 * sin(2 * M_PI * f1 * t) + 0.25 * sin(2 * M_PI * f2 * t);
    }
    int16_t sv = (int16_t)(v * 30000);
    pcm[i] = sv;   // little-endian host (armv7/arm64)
  }
  return d;
}

- (void)startRing {
  AVAudioSession *as = [AVAudioSession sharedInstance];
  [as setCategory:AVAudioSessionCategoryPlayAndRecord error:nil];
  [as setActive:YES error:nil];
  if (_incoming) [as overrideOutputAudioPort:AVAudioSessionPortOverrideSpeaker error:nil];   // ringtone is audible on the speaker
  NSError *e = nil;
  if (_incoming) {                                                    // the phone's default ringtone (iOS 6: Marimba), if it can be read
    NSArray *names = [NSArray arrayWithObjects:@"Marimba", @"Opening", @"Old Phone", nil];
    for (NSString *nm in names) {
      NSString *src = [NSString stringWithFormat:@"/Library/Ringtones/%@.m4r", nm];
      if (![[NSFileManager defaultManager] fileExistsAtPath:src]) continue;
      NSError *e2 = nil; AVAudioPlayer *pl = [[AVAudioPlayer alloc] initWithContentsOfURL:[NSURL fileURLWithPath:src] error:&e2];
      if (!pl) {                                                      // some systems only accept the .m4a extension
        NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:[nm stringByAppendingString:@".m4a"]];
        [[NSFileManager defaultManager] removeItemAtPath:tmp error:nil];
        if ([[NSFileManager defaultManager] copyItemAtPath:src toPath:tmp error:nil]) pl = [[AVAudioPlayer alloc] initWithContentsOfURL:[NSURL fileURLWithPath:tmp] error:&e2];
      }
      if (pl) { _ring = pl; break; }
    }
  }
  if (!_ring) _ring = [[AVAudioPlayer alloc] initWithData:RingData(_incoming) error:&e];
  _ring.numberOfLoops = -1;
  _ring.volume = 1.0;
  [_ring prepareToPlay];
  [_ring play];
  if (_incoming) {
    AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
    _vibe = [NSTimer scheduledTimerWithTimeInterval:2.0 target:self selector:@selector(vibrate) userInfo:nil repeats:YES];
  }
}
- (void)vibrate { AudioServicesPlaySystemSound(kSystemSoundID_Vibrate); }
- (void)stopRing {
  _ring.delegate = nil; [_ring stop]; _ring = nil;
  [_vibe invalidate]; _vibe = nil;
  [[AVAudioSession sharedInstance] overrideOutputAudioPort:AVAudioSessionPortOverrideNone error:nil];
}

// iPhone lock-screen style: grey "slide to answer" bar with a knob, and a red Decline button under it.
- (void)buildRingPanel {
  CGRect b = self.view.bounds;
  _ringPanel = [[UIView alloc] initWithFrame:CGRectMake(0, b.size.height - 170, b.size.width, 170)];
  _ringPanel.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
  CGFloat tw = MIN(b.size.width - 40, 300);
  _track = [[UIView alloc] initWithFrame:CGRectMake((b.size.width - tw) / 2, 12, tw, 56)];
  _track.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
  _track.clipsToBounds = YES; _track.layer.cornerRadius = 10; _track.layer.borderWidth = 1; _track.layer.borderColor = [[UIColor colorWithWhite:0 alpha:0.8f] CGColor];
  CAGradientLayer *tg = [CAGradientLayer layer]; tg.frame = CGRectMake(0, 0, tw, 56);
  tg.colors = [NSArray arrayWithObjects:(id)[[UIColor colorWithWhite:0.32f alpha:0.85f] CGColor], (id)[[UIColor colorWithWhite:0.08f alpha:0.85f] CGColor], nil];
  [_track.layer addSublayer:tg];
  _slideLabel = [[UILabel alloc] initWithFrame:CGRectMake(64, 0, tw - 76, 56)];
  _slideLabel.backgroundColor = [UIColor clearColor]; _slideLabel.textColor = [UIColor whiteColor];
  _slideLabel.font = [UIFont systemFontOfSize:24]; _slideLabel.textAlignment = NSTextAlignmentCenter;
  _slideLabel.adjustsFontSizeToFitWidth = YES; _slideLabel.minimumScaleFactor = 0.6f;
  _slideLabel.text = WAT(@"slide to answer");
  [_track addSubview:_slideLabel];
  _knob = [[UIView alloc] initWithFrame:CGRectMake(4, 4, 60, 48)];
  _knob.layer.cornerRadius = 7; _knob.layer.borderWidth = 1; _knob.layer.borderColor = [WAAccentTone(-0.55f) CGColor]; _knob.clipsToBounds = YES;
  CAGradientLayer *g = [CAGradientLayer layer]; g.frame = _knob.bounds;
  g.colors = [NSArray arrayWithObjects:(id)[WAAccentTone(0.45f) CGColor], (id)[WAGreen() CGColor], nil];
  [_knob.layer addSublayer:g];
  UILabel *ph = [[UILabel alloc] initWithFrame:_knob.bounds]; ph.text = @"\u260E"; ph.textAlignment = NSTextAlignmentCenter;
  ph.font = [UIFont systemFontOfSize:28]; ph.textColor = [UIColor whiteColor]; ph.backgroundColor = [UIColor clearColor];
  [_knob addSubview:ph];
  [_track addSubview:_knob];
  _knobMax = tw - 64 - 4;
  UIPanGestureRecognizer *pg = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(slide:)];
  [_knob addGestureRecognizer:pg];
  [_ringPanel addSubview:_track];
  UIButton *dec = [WAUI glossyButton:WAT(@"Decline") top:WA_RGB(240, 110, 100) bottom:WA_RGB(190, 30, 25) border:WA_RGB(120, 20, 18)
                              frame:CGRectMake((b.size.width - 220) / 2, 90, 220, 52)];
  dec.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
  dec.titleLabel.font = [UIFont boldSystemFontOfSize:20];
  [dec addTarget:self action:@selector(decline) forControlEvents:UIControlEventTouchUpInside];
  [_ringPanel addSubview:dec];
  [self.view addSubview:_ringPanel];
}

- (void)slide:(UIPanGestureRecognizer *)g {
  CGFloat x = [g translationInView:_track].x;
  x = MAX(0, MIN(_knobMax, x));
  if (g.state == UIGestureRecognizerStateChanged) {
    _knob.frame = CGRectMake(4 + x, 4, 60, 48);
    _slideLabel.alpha = 1 - x / _knobMax;
  } else if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled) {
    if (x > _knobMax * 0.8) { [self answer]; return; }
    [UIView animateWithDuration:0.2 animations:^{ _knob.frame = CGRectMake(4, 4, 60, 48); _slideLabel.alpha = 1; }];
  }
}

- (void)setControlsVisible:(BOOL)v {
  _grid.hidden = !v;
}

- (void)remoteEnded:(NSNotification *)n {
  id o = [n object]; NSString *cid = [o isKindOfClass:[NSString class]] ? o : nil;
  NSString *mine = self.callId;
  if (_ended || ![mine length] || ![cid isEqualToString:mine]) return;
  _ended = YES;                                                           // the caller hung up, or another device answered
  [[NSNotificationCenter defaultCenter] removeObserver:self name:@"WACallEnded" object:nil];
  [self performSelector:@selector(endedCleanup) withObject:nil afterDelay:0];   // never tear the screen down inside the notification callback
}
- (void)endedCleanup { [self stopRing]; [self finish]; }

- (void)answer {
  if (_connected || _ended) return;
  if ([self.callId length]) {                                              // real call: WhatsApp calls need WebRTC, which iOS 6 does not have
    _ended = YES; [self stopRing];
    UIAlertView *av = [[UIAlertView alloc] initWithTitle:WAT(@"Rispondi dal telefono") message:WAT(@"Le chiamate WhatsApp usano WebRTC, che non esiste su iOS 6: la chiamata sta ancora squillando sul tuo telefono.") delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil];
    [av show]; [self finish]; return;
  }
  [_ringPanel removeFromSuperview]; _ringPanel = nil;
  [self connect];
}

- (void)decline {
  if (_ended) return;
  _ended = YES;
  [self stopRing];
  [[NSObject class] cancelPreviousPerformRequestsWithTarget:self];
  if ([self.callId length]) [[WAPairing live] rejectCall:self.callId creator:self.callCreator];      // really decline it
  [WACallLog addName:_name video:_video incoming:YES missed:YES duration:0];
  [self finish];
}

- (void)outgoingAnswered { if (!_ended && !_connected) [self connect]; }

- (void)connect {
  _connected = YES;
  [self stopRing];
  AVAudioSession *as = [AVAudioSession sharedInstance];
  [as setCategory:AVAudioSessionCategoryPlayAndRecord error:nil];
  [as setActive:YES error:nil];
  [self setControlsVisible:YES];
  _endBtn.hidden = NO;
  _start = [NSDate date];
  [_timer invalidate];
  _timer = [NSTimer scheduledTimerWithTimeInterval:1 target:self selector:@selector(tick) userInfo:nil repeats:YES];
  AVCaptureSession *s = _session;
  dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{ [s startRunning]; });
  [self tick];
}

- (void)finish {
  AVAudioSession *as = [AVAudioSession sharedInstance];
  [as overrideOutputAudioPort:AVAudioSessionPortOverrideNone error:nil];
  [as setCategory:AVAudioSessionCategoryPlayback error:nil];
  [self dismissViewControllerAnimated:YES completion:nil];
}

// Portrait lock: the call screen never rotates, so the camera stream cannot twist.
- (BOOL)shouldAutorotate { return NO; }
- (NSUInteger)supportedInterfaceOrientations { return UIInterfaceOrientationMaskPortrait; }
- (UIInterfaceOrientation)preferredInterfaceOrientationForPresentation { return UIInterfaceOrientationPortrait; }

static void StyleToggle(UIButton *b, BOOL on) {
  b.backgroundColor = on ? [UIColor colorWithWhite:1 alpha:0.22f] : [UIColor clearColor];
}

// Glossy dark square button with an icon and a small caption below.
- (UIButton *)gridButton:(int)kind title:(NSString *)title frame:(CGRect)f action:(SEL)sel enabled:(BOOL)en {
  UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
  b.frame = f; b.layer.cornerRadius = 8;
  [b setImage:CallIcon(kind, 50) forState:UIControlStateNormal];
  b.imageEdgeInsets = UIEdgeInsetsMake(-18, 0, 0, 0);
  UILabel *cap = [[UILabel alloc] initWithFrame:CGRectMake(0, f.size.height - 36, f.size.width, 20)];
  cap.text = title; cap.textAlignment = NSTextAlignmentCenter; cap.font = [UIFont boldSystemFontOfSize:15]; cap.textColor = [UIColor whiteColor];
  cap.backgroundColor = [UIColor clearColor]; cap.shadowColor = [UIColor blackColor]; cap.shadowOffset = CGSizeMake(0, -1); [b addSubview:cap];
  b.enabled = en; if (!en) b.alpha = 0.38f;
  if (en) [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
  return b;
}

- (void)toggleMute { _muteBtn.selected = !_muteBtn.selected; StyleToggle(_muteBtn, _muteBtn.selected); [WACallManager shared].muted = _muteBtn.selected; }
- (void)unavailable { [WAUI alert:WAT(@"Non disponibile in questa chiamata.")]; }


// Caller's profile photo (nil if none): looked up by the call creator's number, then by the chat name.
- (UIImage *)callerPhoto {
  NSString *d = nil;
  if ([self.callCreator length]) {
    NSMutableString *m = [NSMutableString string];
    for (NSUInteger i = 0; i < [self.callCreator length]; i++) { unichar ch = [self.callCreator characterAtIndex:i]; if (ch == '@' || ch == ':') break; if (ch >= '0' && ch <= '9') [m appendFormat:@"%C", ch]; }
    d = m;
  }
  UIImage *im = [d length] ? [WAStore personPhotoForPhone:d] : nil;
  if (!im) { WAChat *c = [[WAStore shared] chatNamed:_name create:NO]; if ([c.phone length]) im = [WAStore personPhotoForPhone:c.phone]; if (!im) im = c.groupPhoto; }
  return im;
}
// Cheap blur: shrink to a tiny bitmap and let the view scale it up smoothly.
static UIImage *TinyBlur(UIImage *im) {
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(24, 36), YES, 1);
  CGContextSetInterpolationQuality(UIGraphicsGetCurrentContext(), kCGInterpolationMedium);
  CGSize z = im.size; CGFloat k = MAX(24 / z.width, 36 / z.height);
  [im drawInRect:CGRectMake((24 - z.width * k) / 2, (36 - z.height * k) / 2, z.width * k, z.height * k)];
  UIImage *o = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext(); return o;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  CGRect b = self.view.bounds;
  self.view.backgroundColor = [UIColor blackColor];
  UIImage *cp = [self callerPhoto];


  _session = [[AVCaptureSession alloc] init];
  NSError *e = nil;
  AVCaptureDevice *mic = [AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeAudio];
  if (mic) {
    AVCaptureDeviceInput *ai = [AVCaptureDeviceInput deviceInputWithDevice:mic error:&e];
    if (ai && [_session canAddInput:ai]) [_session addInput:ai];
  }

  CGFloat W = b.size.width, H = b.size.height, midY = 112 + (H - 112 - 89) / 2;
  CGFloat es = 0;
  _avatar = [[UIImageView alloc] initWithImage:cp ? cp : [WAUI avatarForName:_name size:300]];            // the caller's photo fills the middle (hidden while the camera is on)
  _avatar.frame = CGRectMake(0, 112, W, H - 112 - 89); _avatar.contentMode = UIViewContentModeScaleAspectFill; _avatar.clipsToBounds = YES; (void)es; (void)midY;
  _avatar.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [self.view addSubview:_avatar];
  _camOffLabel = [[UILabel alloc] initWithFrame:CGRectMake(0, 130, b.size.width, 22)];
  _camOffLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  _camOffLabel.textAlignment = NSTextAlignmentCenter; _camOffLabel.font = [UIFont systemFontOfSize:15];
  _camOffLabel.textColor = WA_RGB(207, 227, 255); _camOffLabel.backgroundColor = [UIColor clearColor];
  _camOffLabel.text = WAT(@"Camera off");
  _camOffLabel.hidden = !_video;
  [self.view addSubview:_camOffLabel];

  // Dark header: name + subtitle on the left, square badge (photo or initial) on the right.
  UIView *hd = [[UIView alloc] initWithFrame:CGRectMake(0, 0, W, 112)];
  hd.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  CAGradientLayer *hg = [CAGradientLayer layer]; hg.frame = CGRectMake(0, 0, 4000, 112);
  hg.colors = [NSArray arrayWithObjects:(id)[WA_RGB(70, 70, 74) CGColor], (id)[WA_RGB(24, 24, 26) CGColor], (id)[WA_RGB(8, 8, 9) CGColor], nil];
  [hd.layer addSublayer:hg];
  CALayer *hl = [CALayer layer]; hl.frame = CGRectMake(0, 111, 4000, 1); hl.backgroundColor = [[UIColor colorWithWhite:1 alpha:0.14f] CGColor]; [hd.layer addSublayer:hl];
  [self.view addSubview:hd];
  UILabel *n = [[UILabel alloc] initWithFrame:CGRectMake(23, 22, W - 23 - 90, 42)];
  n.autoresizingMask = UIViewAutoresizingFlexibleWidth; n.textAlignment = NSTextAlignmentLeft;
  n.font = [UIFont boldSystemFontOfSize:34]; n.textColor = [UIColor whiteColor]; n.backgroundColor = [UIColor clearColor];
  n.adjustsFontSizeToFitWidth = YES; n.minimumScaleFactor = 0.5f;
  n.shadowColor = [UIColor blackColor]; n.shadowOffset = CGSizeMake(0, -1); n.text = _name;
  [hd addSubview:n];
  _timeLabel = [[UILabel alloc] initWithFrame:CGRectMake(23, 66, W - 23 - 90, 26)];
  _timeLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth; _timeLabel.textAlignment = NSTextAlignmentLeft;
  _timeLabel.numberOfLines = 1; _timeLabel.font = [UIFont systemFontOfSize:18]; _timeLabel.textColor = [UIColor colorWithWhite:0.72f alpha:1];
  _timeLabel.backgroundColor = [UIColor clearColor];
  _timeLabel.text = _incoming ? (_video ? WAT(@"Incoming video call") : @"WhatsApp") : WAT(@"Calling...");
  [hd addSubview:_timeLabel];
  UIView *bd = [[UIView alloc] initWithFrame:CGRectMake(W - 79, 36, 60, 60)];
  bd.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin; bd.clipsToBounds = YES;
  bd.layer.cornerRadius = 6; bd.layer.borderWidth = 2; bd.layer.borderColor = [WA_RGB(222, 230, 180) CGColor];
  if (cp) { UIImageView *pv = [[UIImageView alloc] initWithImage:cp]; pv.frame = bd.bounds; pv.contentMode = UIViewContentModeScaleAspectFill; [bd addSubview:pv]; }
  else {
    CAGradientLayer *og = [CAGradientLayer layer]; og.frame = bd.bounds;
    og.colors = [NSArray arrayWithObjects:(id)[WA_RGB(176, 192, 84) CGColor], (id)[WA_RGB(118, 136, 36) CGColor], nil]; [bd.layer addSublayer:og];
    CALayer *og2 = [CALayer layer]; og2.frame = CGRectMake(0, 0, 60, 28); og2.backgroundColor = [[UIColor colorWithWhite:1 alpha:0.16f] CGColor]; [bd.layer addSublayer:og2];
    UILabel *lt = [[UILabel alloc] initWithFrame:bd.bounds]; lt.textAlignment = NSTextAlignmentCenter; lt.backgroundColor = [UIColor clearColor];
    lt.font = [UIFont boldSystemFontOfSize:36]; lt.textColor = [UIColor whiteColor]; lt.shadowColor = [UIColor colorWithWhite:0 alpha:0.5f]; lt.shadowOffset = CGSizeMake(0, -1);
    lt.text = [_name length] ? [[_name substringWithRange:[_name rangeOfComposedCharacterSequenceAtIndex:0]] uppercaseString] : @"?"; [bd addSubview:lt];
  }
  [self.view addSubview:bd];

  // Translucent 3x2 grid over the globe: thin borders, dividers, glossy highlight. Only mute and speaker (and the camera buttons on video calls) are live.
  CGFloat gw = W - 50, gh = MIN(205.0f, (H - 112 - 89) - 24), cwid = gw / 3, chgt = gh / 2;
  _grid = [[UIView alloc] initWithFrame:CGRectMake(25, 112 + ((H - 112 - 89) - gh) / 2, gw, gh)];
  _grid.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin | UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
  _grid.backgroundColor = [UIColor colorWithWhite:0 alpha:0.42f];
  _grid.layer.cornerRadius = 14; _grid.layer.borderWidth = 2; _grid.layer.borderColor = [[UIColor colorWithWhite:0.85f alpha:0.8f] CGColor];
  CAGradientLayer *gg = [CAGradientLayer layer]; gg.frame = CGRectMake(0, 0, gw, gh * 0.5f); gg.cornerRadius = 12;
  gg.colors = [NSArray arrayWithObjects:(id)[[UIColor colorWithWhite:1 alpha:0.20f] CGColor], (id)[[UIColor colorWithWhite:1 alpha:0.04f] CGColor], nil];
  [_grid.layer addSublayer:gg];
  for (int i = 1; i < 3; i++) { CALayer *v = [CALayer layer]; v.frame = CGRectMake(cwid * i, 0, 1, gh); v.backgroundColor = [[UIColor colorWithWhite:1 alpha:0.28f] CGColor]; [_grid.layer addSublayer:v]; }
  { CALayer *hz = [CALayer layer]; hz.frame = CGRectMake(0, chgt, gw, 1); hz.backgroundColor = [[UIColor colorWithWhite:1 alpha:0.28f] CGColor]; [_grid.layer addSublayer:hz]; }
  [self.view addSubview:_grid];
  int kinds[6]; SEL acts[6]; BOOL ens[6]; NSString *titles[6];
  kinds[0] = 0; acts[0] = @selector(toggleMute);   ens[0] = YES; titles[0] = @"mute";
  kinds[1] = _video ? 6 : 1; acts[1] = @selector(toggleCamera); ens[1] = _video; titles[1] = _video ? @"camera" : @"keypad";
  kinds[2] = 2; acts[2] = @selector(toggleSpeaker); ens[2] = YES; titles[2] = @"speaker";
  kinds[3] = _video ? 7 : 3; acts[3] = @selector(flipCamera); ens[3] = _video; titles[3] = _video ? @"flip" : @"aggiungi";
  kinds[4] = 4; acts[4] = @selector(toggleMute); ens[4] = NO; titles[4] = @"hold";
  kinds[5] = 5; acts[5] = @selector(toggleMute); ens[5] = NO; titles[5] = @"contacts";
  for (int i = 0; i < 6; i++) {
    UIButton *gb = [self gridButton:kinds[i] title:titles[i] frame:CGRectMake((i % 3) * cwid, (i / 3) * chgt, cwid, chgt) action:acts[i] enabled:ens[i]];
    [_grid addSubview:gb];
    if (i == 0) _muteBtn = gb;
    if (i == 1 && _video) _camBtn = gb;
    if (i == 2) _speakerBtn = gb;
    if (i == 3 && _video) _flipBtn = gb;
  }

  // Bottom bar with the wide glossy red button.
  UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(0, H - 89, W, 89)];
  bar.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
  CAGradientLayer *bg2 = [CAGradientLayer layer]; bg2.frame = CGRectMake(0, 0, 4000, 89);
  bg2.colors = [NSArray arrayWithObjects:(id)[WA_RGB(52, 52, 56) CGColor], (id)[WA_RGB(14, 14, 16) CGColor], nil]; [bar.layer addSublayer:bg2];
  CALayer *bl = [CALayer layer]; bl.frame = CGRectMake(0, 0, 4000, 1); bl.backgroundColor = [[UIColor colorWithWhite:1 alpha:0.14f] CGColor]; [bar.layer addSublayer:bl];
  [self.view addSubview:bar];
  UIButton *end = [UIButton buttonWithType:UIButtonTypeCustom];
  end.frame = CGRectMake(23, H - 89 + 18, W - 46, 47);
  end.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
  end.layer.cornerRadius = 10; end.layer.borderWidth = 1; end.layer.borderColor = [WA_RGB(60, 6, 6) CGColor]; end.clipsToBounds = YES;
  CAGradientLayer *eg = [CAGradientLayer layer]; eg.frame = CGRectMake(0, 0, 2000, 47);
  eg.colors = [NSArray arrayWithObjects:(id)[WA_RGB(226, 92, 86) CGColor], (id)[WA_RGB(184, 26, 22) CGColor], (id)[WA_RGB(150, 8, 8) CGColor], (id)[WA_RGB(120, 2, 2) CGColor], nil];
  eg.locations = [NSArray arrayWithObjects:[NSNumber numberWithFloat:0], [NSNumber numberWithFloat:0.5f], [NSNumber numberWithFloat:0.51f], [NSNumber numberWithFloat:1], nil];
  [end.layer insertSublayer:eg atIndex:0];
  end.titleLabel.font = [UIFont boldSystemFontOfSize:24];
  [end setTitle:WAT(@"Termina") forState:UIControlStateNormal];
  [end setTitleShadowColor:[UIColor colorWithWhite:0 alpha:0.6f] forState:UIControlStateNormal]; end.titleLabel.shadowOffset = CGSizeMake(0, -1);
  [end setImage:CallIcon(8, 30) forState:UIControlStateNormal];
  end.titleEdgeInsets = UIEdgeInsetsMake(0, 10, 0, -10); end.imageEdgeInsets = UIEdgeInsetsMake(0, -6, 0, 6);
  _endBtn = end;
  end.hidden = _incoming;
  [end addTarget:self action:@selector(hangUp) forControlEvents:UIControlEventTouchUpInside];
  [self.view addSubview:end];
  [self setControlsVisible:NO];
  if (_incoming) [self buildRingPanel];
}

- (void)toggleSpeaker {
  _speaker = !_speaker;
  NSError *err = nil;
  [[AVAudioSession sharedInstance] overrideOutputAudioPort:_speaker ? AVAudioSessionPortOverrideSpeaker : AVAudioSessionPortOverrideNone error:&err];
  if (err) { _speaker = !_speaker; return; }
  StyleToggle(_speakerBtn, _speaker);
}

- (void)toggleCamera {
  if (_camOn) { [self cameraOff]; return; }
  [self attachCamera];
}

// Switches between the front and the back camera (turns the camera on if it was off).
- (void)flipCamera {
  _backCam = !_backCam;
  [self attachCamera];
}

// (Re)opens the camera for the current side; replaces the previous input when flipping.
- (void)attachCamera {
  AVCaptureDevicePosition want = _backCam ? AVCaptureDevicePositionBack : AVCaptureDevicePositionFront;
  AVCaptureDevice *cam = nil;
  for (AVCaptureDevice *d in [AVCaptureDevice devicesWithMediaType:AVMediaTypeVideo]) if (d.position == want) cam = d;
  if (!cam) {
    if (_camOn || !_backCam) cam = [AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeVideo];
    _backCam = (cam && cam.position == AVCaptureDevicePositionBack);
  }
  if (!cam) { [WAUI alert:WAT(@"Camera not available on this device.")]; return; }
  NSError *e = nil;
  AVCaptureDeviceInput *vi = [AVCaptureDeviceInput deviceInputWithDevice:cam error:&e];
  if (!vi) { [WAUI alert:WAT(@"Could not open the camera.")]; return; }
  [_session beginConfiguration];
  if (_camInput) [_session removeInput:_camInput];
  BOOL ok = [_session canAddInput:vi];
  if (ok) [_session addInput:vi];
  else if (_camInput && [_session canAddInput:_camInput]) [_session addInput:_camInput];   // keep the old one if the new fails
  [_session commitConfiguration];
  if (!ok) { [WAUI alert:WAT(@"Could not open the camera.")]; return; }
  _camInput = vi;
  if (!_preview) {
    _preview = [AVCaptureVideoPreviewLayer layerWithSession:_session];
    _preview.videoGravity = AVLayerVideoGravityResizeAspectFill;
  }
  _preview.frame = self.view.bounds;
  if ([_preview.connection isVideoOrientationSupported]) _preview.connection.videoOrientation = AVCaptureVideoOrientationPortrait;
  if (!_preview.superlayer) [self.view.layer insertSublayer:_preview atIndex:0];
  _camOn = YES;
  _avatar.hidden = YES; _camOffLabel.hidden = YES;
  StyleToggle(_camBtn, YES);
}

- (void)cameraOff {
  if (_camInput) {
    [_session beginConfiguration];
    [_session removeInput:_camInput];
    [_session commitConfiguration];
    _camInput = nil;
  }
  [_preview removeFromSuperlayer];
  _camOn = NO;
  _avatar.hidden = NO; _camOffLabel.hidden = !_video;
  StyleToggle(_camBtn, NO);
}

- (void)viewDidLayoutSubviews { [super viewDidLayoutSubviews]; _preview.frame = self.view.bounds; }

- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  if (_connected || _ring || _ended) return;
  [self startRing];
}

- (void)tick {
  int s = (int)[[NSDate date] timeIntervalSinceDate:_start];
  _timeLabel.text = [NSString stringWithFormat:@"WhatsApp - %02d:%02d", s / 60, s % 60];
}

- (void)hangUp {
  if (_ended) return;
  _ended = YES;
  [NSObject cancelPreviousPerformRequestsWithTarget:self];
  [_timer invalidate]; _timer = nil;
  [self stopRing];
  NSTimeInterval d = (_connected && _start) ? [[NSDate date] timeIntervalSinceDate:_start] : 0;
  [WACallLog addName:_name video:_video incoming:_incoming missed:NO duration:d];
  AVCaptureSession *sess = _session;
  dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{ [sess stopRunning]; });
  [self finish];
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; [NSObject cancelPreviousPerformRequestsWithTarget:self]; [_timer invalidate]; [_vibe invalidate]; }
@end
