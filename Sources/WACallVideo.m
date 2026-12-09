#import "WACallVideo.h"
#import <ImageIO/ImageIO.h>
#import <MobileCoreServices/MobileCoreServices.h>
#import <CoreVideo/CoreVideo.h>

#define kMaxSide 192
#define kMinInterval 0.1              // 10 fps
#define kChunk 1000

@implementation WACallVideo {
  AVCaptureSession *_session; AVCaptureVideoDataOutput *_out; dispatch_queue_t _capQ, _decQ;
  CFTimeInterval _last; uint16_t _frameId;
  NSMutableArray *_chunks; int _curFrame, _curCount; BOOL _haveFrame;       // reassembly (network queue)
  CALayer *_remote; volatile int _decoding;
}
@synthesize onPacket;
- (CALayer *)remoteLayer {
  if (!_remote) { _remote = [CALayer layer]; _remote.contentsGravity = kCAGravityResizeAspectFill; _remote.masksToBounds = YES; _remote.backgroundColor = [UIColor blackColor].CGColor; }
  return _remote;
}

- (void)attachToSession:(AVCaptureSession *)s {
  if (_out || !s) return;
  _session = s; _capQ = dispatch_queue_create("walegacy.callvideo.cap", DISPATCH_QUEUE_SERIAL);
  _out = [[AVCaptureVideoDataOutput alloc] init];
  _out.videoSettings = [NSDictionary dictionaryWithObject:[NSNumber numberWithUnsignedInt:kCVPixelFormatType_32BGRA] forKey:(id)kCVPixelBufferPixelFormatTypeKey];
  _out.alwaysDiscardsLateVideoFrames = YES;
  [_out setSampleBufferDelegate:self queue:_capQ];
  [s beginConfiguration];
  if ([s canAddOutput:_out]) [s addOutput:_out]; else _out = nil;
  [s commitConfiguration];
  AVCaptureConnection *cn = [_out connectionWithMediaType:AVMediaTypeVideo];
  if (cn && [cn isVideoOrientationSupported]) cn.videoOrientation = AVCaptureVideoOrientationPortrait;
}
- (void)detach {
  if (_out) { [_out setSampleBufferDelegate:nil queue:NULL]; [_session beginConfiguration]; [_session removeOutput:_out]; [_session commitConfiguration]; }
  _out = nil; _session = nil; self.onPacket = nil;
}

- (void)captureOutput:(AVCaptureOutput *)o didOutputSampleBuffer:(CMSampleBufferRef)sb fromConnection:(AVCaptureConnection *)c {
  CFTimeInterval now = CACurrentMediaTime(); if (now - _last < kMinInterval || !onPacket) return; _last = now;
  CVImageBufferRef pb = CMSampleBufferGetImageBuffer(sb); if (!pb) return;
  CVPixelBufferLockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
  size_t w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb);
  CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
  CGContextRef src = CGBitmapContextCreate(CVPixelBufferGetBaseAddress(pb), w, h, 8, CVPixelBufferGetBytesPerRow(pb), cs, kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst);
  CGImageRef full = src ? CGBitmapContextCreateImage(src) : NULL;
  CGFloat sc = (CGFloat)kMaxSide / (w > h ? w : h); size_t tw = (size_t)(w * sc), th = (size_t)(h * sc); if (tw < 16) tw = 16; if (th < 16) th = 16;
  CGContextRef dst = CGBitmapContextCreate(NULL, tw, th, 8, 0, cs, kCGBitmapByteOrder32Little | kCGImageAlphaNoneSkipFirst);
  CGImageRef small = NULL;
  if (full && dst) { CGContextSetInterpolationQuality(dst, kCGInterpolationLow); CGContextDrawImage(dst, CGRectMake(0, 0, tw, th), full); small = CGBitmapContextCreateImage(dst); }
  if (full) CGImageRelease(full);
  if (src) CGContextRelease(src); if (dst) CGContextRelease(dst); CGColorSpaceRelease(cs);
  CVPixelBufferUnlockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
  if (!small) return;
  NSMutableData *jpg = [NSMutableData data];
  CGImageDestinationRef d = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)jpg, CFSTR("public.jpeg"), 1, NULL);
  if (d) {
    NSDictionary *opt = [NSDictionary dictionaryWithObject:[NSNumber numberWithFloat:0.38f] forKey:(id)kCGImageDestinationLossyCompressionQuality];
    CGImageDestinationAddImage(d, small, (__bridge CFDictionaryRef)opt); CGImageDestinationFinalize(d); CFRelease(d);
  }
  CGImageRelease(small);
  if ([jpg length] < 100) return;
  uint32_t ts = (uint32_t)(now * 90000.0); uint16_t fid = _frameId++;
  NSUInteger total = [jpg length], count = (total + kChunk - 1) / kChunk, i;
  if (count > 255) return;
  for (i = 0; i < count; i++) {                                                        // 4-byte header: frame id (2), fragment index, fragment count
    NSUInteger off = i * kChunk, len = MIN((NSUInteger)kChunk, total - off);
    NSMutableData *p = [NSMutableData dataWithCapacity:4 + len]; uint8_t hd[4] = { (uint8_t)(fid >> 8), (uint8_t)fid, (uint8_t)i, (uint8_t)count };
    [p appendBytes:hd length:4]; [p appendBytes:(const uint8_t *)[jpg bytes] + off length:len];
    onPacket(p, ts, i == count - 1);
  }
}

- (void)receivePacket:(NSData *)p timestamp:(uint32_t)ts marker:(BOOL)marker {
  if ([p length] < 5) return;
  const uint8_t *b = [p bytes]; int fid = (b[0] << 8) | b[1], idx = b[2], cnt = b[3];
  if (cnt == 0 || idx >= cnt) return;
  if (!_chunks) _chunks = [NSMutableArray array];
  if (!_haveFrame || fid != _curFrame || cnt != _curCount) {                           // a new frame starts: drop what was left of the previous one
    _curFrame = fid; _curCount = cnt; _haveFrame = YES; [_chunks removeAllObjects]; int k; for (k = 0; k < cnt; k++) [_chunks addObject:[NSNull null]];
  }
  [_chunks replaceObjectAtIndex:idx withObject:[p subdataWithRange:NSMakeRange(4, [p length] - 4)]];
  int k; for (k = 0; k < cnt; k++) if ([_chunks objectAtIndex:k] == [NSNull null]) return;
  NSMutableData *jpg = [NSMutableData data]; for (k = 0; k < cnt; k++) [jpg appendData:[_chunks objectAtIndex:k]];
  _haveFrame = NO; [_chunks removeAllObjects];
  if (_decoding) return;                                                               // still busy with the previous frame: skip this one
  _decoding = 1;
  if (!_decQ) _decQ = dispatch_queue_create("walegacy.callvideo.dec", DISPATCH_QUEUE_SERIAL);
  dispatch_async(_decQ, ^{
    CGDataProviderRef dp = CGDataProviderCreateWithCFData((__bridge CFDataRef)jpg);
    CGImageRef img = dp ? CGImageCreateWithJPEGDataProvider(dp, NULL, false, kCGRenderingIntentDefault) : NULL;
    if (dp) CGDataProviderRelease(dp);
    if (img) {                                                                         // force the decode here, off the main thread
      size_t w = CGImageGetWidth(img), h = CGImageGetHeight(img); CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
      CGContextRef cx = CGBitmapContextCreate(NULL, w, h, 8, 0, cs, kCGBitmapByteOrder32Little | kCGImageAlphaNoneSkipFirst);
      if (cx) { CGContextDrawImage(cx, CGRectMake(0, 0, w, h), img); CGImageRef dec = CGBitmapContextCreateImage(cx); CGContextRelease(cx); CGImageRelease(img); img = dec; }
      CGColorSpaceRelease(cs);
    }
    dispatch_async(dispatch_get_main_queue(), ^{
      if (img) { [CATransaction begin]; [CATransaction setDisableActions:YES]; self.remoteLayer.contents = (__bridge id)img; [CATransaction commit]; CGImageRelease(img); }
      self->_decoding = 0;
    });
  });
}
@end
