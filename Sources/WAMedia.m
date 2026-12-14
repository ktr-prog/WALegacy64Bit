#import "WAMedia.h"
#import "WANoise.h"
#import "WACryptoCore.h"
#import <Security/Security.h>
#import "WAOpus.h"
#import "WAWebP.h"
#import <ImageIO/ImageIO.h>
#import <UIKit/UIKit.h>
#import <CoreGraphics/CoreGraphics.h>

@implementation WAMedia

+ (NSString *)hkdfInfoForKind:(NSString *)kind {
  if ([kind isEqualToString:@"image"]) return @"WhatsApp Image Keys";
  if ([kind isEqualToString:@"audio"]) return @"WhatsApp Audio Keys";
  if ([kind isEqualToString:@"video"]) return @"WhatsApp Video Keys";
  if ([kind isEqualToString:@"history"]) return @"WhatsApp History Keys";
  return @"WhatsApp Document Keys";
}

+ (NSData *)opusFromWav:(NSData *)wav {
  int16_t *pcm = NULL; size_t n = 0;
  if (!wav || wa_wav_to_pcm16k([wav bytes], [wav length], &pcm, &n) != 0) return nil;
  uint8_t *o = NULL; size_t ol = 0; NSData *r = nil;
  if (wa_opus_pcm_to_ogg(pcm, n, &o, &ol) == 0) { r = [NSData dataWithBytes:o length:ol]; free(o); }
  free(pcm); return r;
}
+ (NSData *)wavFromOgg:(NSData *)ogg {
  int16_t *pcm = NULL; size_t n = 0;
  if (!ogg || wa_opus_ogg_to_pcm([ogg bytes], [ogg length], &pcm, &n) != 0) return nil;
  uint8_t *w = NULL; size_t wl = 0; NSData *r = nil;
  if (wa_pcm16k_to_wav(pcm, n, &w, &wl) == 0) { r = [NSData dataWithBytes:w length:wl]; free(w); }
  free(pcm); return r;
}
+ (NSData *)sha256:(NSData *)d { uint8_t h[32]; wa_n_sha256([d bytes], [d length], h); return [NSData dataWithBytes:h length:32]; }

static NSData *Expand(NSData *mediaKey, NSString *info) {
  NSMutableData *o = [NSMutableData dataWithLength:112]; uint8_t zero[32]; memset(zero, 0, 32);
  const char *ci = [info UTF8String];
  if (wa_n_hkdf([mediaKey bytes], [mediaKey length], zero, 32, (const uint8_t *)ci, strlen(ci), [o mutableBytes], 112) != 0) return nil;
  return o;
}

+ (NSData *)decrypt:(NSData *)file mediaKey:(NSData *)key kind:(NSString *)kind error:(NSString **)err {
  __autoreleasing NSString *dummy = nil; if (!err) err = &dummy;
  if ([key length] != 32) { *err = @"mediaKey non valida"; return nil; }
  if ([file length] < 26) { *err = @"file troppo corto"; return nil; }
  NSData *k = Expand(key, [self hkdfInfoForKind:kind]); if (!k) { *err = @"HKDF fallito"; return nil; }
  const uint8_t *kb = [k bytes]; const uint8_t *iv = kb, *ck = kb + 16, *mk = kb + 48;
  NSUInteger clen = [file length] - 10;
  NSMutableData *macIn = [NSMutableData dataWithBytes:iv length:16]; [macIn appendBytes:[file bytes] length:clen];
  uint8_t mac[32]; wa_n_hmac_sha256(mk, 32, [macIn bytes], [macIn length], mac);
  if (!wa_ct_equal(mac, (const uint8_t *)[file bytes] + clen, 10)) { *err = @"MAC del media non valido (chiave o file errati)"; return nil; }
  NSMutableData *pt = [NSMutableData dataWithLength:clen + 16]; size_t plen = 0;
  if (wa_aes256cbc_decrypt(ck, iv, [file bytes], clen, [pt mutableBytes], [pt length], &plen) != WA_CRYPTO_OK) { *err = @"AES-CBC del media fallito"; return nil; }
  [pt setLength:plen];
  return pt;
}

+ (NSData *)encrypt:(NSData *)plain mediaKey:(NSData *)key kind:(NSString *)kind {
  NSData *k = Expand(key, [self hkdfInfoForKind:kind]); if (!k) return nil;
  const uint8_t *kb = [k bytes]; const uint8_t *iv = kb, *ck = kb + 16, *mk = kb + 48;
  NSMutableData *ct = [NSMutableData dataWithLength:[plain length] + 32]; size_t clen = 0;
  if (wa_aes256cbc_encrypt(ck, iv, [plain bytes], [plain length], [ct mutableBytes], [ct length], &clen) != WA_CRYPTO_OK) return nil;
  [ct setLength:clen];
  NSMutableData *macIn = [NSMutableData dataWithBytes:iv length:16]; [macIn appendData:ct];
  uint8_t mac[32]; wa_n_hmac_sha256(mk, 32, [macIn bytes], [macIn length], mac);
  [ct appendBytes:mac length:10];
  return ct;
}

// Every photo, video, voice note and sticker, once downloaded, is kept decrypted in Documents/Media (visible in the Files
// app) under a name made from its media key: seen again, it is read from there and never downloaded again.
+ (NSString *)localPathFor:(NSDictionary *)media {
  NSString *kind = [media objectForKey:@"kind"]; NSData *key = [media objectForKey:@"mediaKey"];
  if (![key isKindOfClass:[NSData class]] || [key length] < 16) return nil;
  NSString *dir = nil, *ext = nil;
  BOOL sticker = [[media objectForKey:@"sticker"] boolValue];
  if ([kind isEqualToString:@"image"]) { dir = sticker ? @"Stickers" : @"Photos"; ext = sticker ? @"webp" : @"jpg"; }
  else if ([kind isEqualToString:@"video"]) { dir = @"Videos"; ext = @"mp4"; }
  else if ([kind isEqualToString:@"audio"]) { dir = @"Audio"; ext = @"ogg"; }
  else if ([kind isEqualToString:@"sticker"]) { dir = @"Stickers"; ext = @"webp"; }
  else return nil;                                                              // documents have their own folder, history is not media
  // one folder per contact or group (its name as shown here), the kind inside: Media/Anna/Photos/...
  NSString *who = [[[media objectForKey:@"chatName"] description] stringByReplacingOccurrencesOfString:@"/" withString:@"-"];
  who = [[who stringByReplacingOccurrencesOfString:@":" withString:@"-"] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
  if ([[media objectForKey:@"mine"] boolValue]) dir = [@"Sent" stringByAppendingPathComponent:dir];
  if ([who length] && ![who hasPrefix:@"."] && [media objectForKey:@"chatName"]) dir = [who stringByAppendingPathComponent:dir];
  NSData *h = [self sha256:key]; const uint8_t *b = [h bytes]; NSMutableString *hex = [NSMutableString string]; int i;
  for (i = 0; i < 10; i++) [hex appendFormat:@"%02x", b[i]];
  NSString *docs = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) objectAtIndex:0];
  NSString *folder = [[docs stringByAppendingPathComponent:@"Media"] stringByAppendingPathComponent:dir];
  [[NSFileManager defaultManager] createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:NULL];
  return [folder stringByAppendingPathComponent:[NSString stringWithFormat:@"WA-%@.%@", hex, ext]];
}

+ (void)download:(NSDictionary *)media completion:(void (^)(NSData *, NSString *))done {
  dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
    NSString *local = [self localPathFor:media];
    NSData *kept = local ? [NSData dataWithContentsOfFile:local] : nil;
    if (![kept length] && local && [media objectForKey:@"chatName"]) {            // kept by an earlier build in the shared folder: move it into the chat's folder
      NSMutableDictionary *flat = [NSMutableDictionary dictionaryWithDictionary:media]; [flat removeObjectForKey:@"mine"];
      NSString *old = [self localPathFor:flat];                                  // mine, kept before the Sent folder existed
      if (old && ![old isEqualToString:local] && [[NSFileManager defaultManager] moveItemAtPath:old toPath:local error:NULL]) kept = [NSData dataWithContentsOfFile:local];
      if (![kept length]) {
        [flat removeObjectForKey:@"chatName"]; old = [self localPathFor:flat];
        if (old && [[NSFileManager defaultManager] moveItemAtPath:old toPath:local error:NULL]) kept = [NSData dataWithContentsOfFile:local];
      }
    }
    if ([kept length]) { dispatch_async(dispatch_get_main_queue(), ^{ done(kept, nil); }); return; }

    NSString *url = [media objectForKey:@"url"], *dp = [media objectForKey:@"directPath"];
    NSMutableArray *cands = [NSMutableArray array];
    if ([url length]) [cands addObject:url];
    if ([dp length]) { NSString *fb = [@"https://mmg.whatsapp.net" stringByAppendingString:dp]; if (![cands containsObject:fb]) [cands addObject:fb]; }     // the url host may not resolve: fall back to the main media host
    NSString *err = nil; NSData *plain = nil;
    if (![cands count]) err = @"nessun indirizzo di download";
    NSUInteger ci;
    for (ci = 0; ci < [cands count] && !plain; ci++) {
      NSString *cu = [cands objectAtIndex:ci]; err = nil;
      NSMutableURLRequest *rq = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:cu] cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:60];
      [rq setValue:@"https://web.whatsapp.com" forHTTPHeaderField:@"Origin"];
      NSHTTPURLResponse *resp = nil; NSError *ne = nil;
      NSData *enc = [NSURLConnection sendSynchronousRequest:rq returningResponse:&resp error:&ne];
      if (!enc) err = [NSString stringWithFormat:@"download fallito (%@): %@", [[NSURL URLWithString:cu] host], [ne localizedDescription] ? [ne localizedDescription] : @"rete"];
      else if ([resp statusCode] != 200) { err = [NSString stringWithFormat:@"download: HTTP %ld", (long)[resp statusCode]];
        long sc = (long)[resp statusCode]; if (sc == 403 || sc == 404 || sc == 410) break; }   // link expired/removed: the other host has the same signed path, asking it too only adds a refused request
      else {
        NSString *e2 = nil;
        plain = [self decrypt:enc mediaKey:[media objectForKey:@"mediaKey"] kind:[media objectForKey:@"kind"] error:&e2];
        if (!plain) err = e2;
      }
    }
    if ([plain length] && local) [plain writeToFile:local atomically:YES];
    dispatch_async(dispatch_get_main_queue(), ^{ done(plain, err); });
  });
}

static NSString *B64URL(NSData *d) {
  char b[128]; size_t n = wa_base64_encode([d bytes], [d length], b); NSMutableString *s = [NSMutableString stringWithCapacity:n]; size_t i;
  for (i = 0; i < n; i++) { char c = b[i]; if (c == '=') continue; if (c == '+') c = '-'; else if (c == '/') c = '_'; [s appendFormat:@"%c", c]; }
  return s;
}

+ (NSDictionary *)upload:(NSData *)enc kind:(NSString *)kind encSha:(NSData *)encSha host:(NSString *)host auth:(NSString *)auth error:(NSString **)err {
  __autoreleasing NSString *dummy = nil; if (!err) err = &dummy;
  NSString *tok = B64URL(encSha), *seg = [kind isEqualToString:@"audio"] ? @"audio" : ([kind isEqualToString:@"video"] ? @"video" : ([kind isEqualToString:@"document"] ? @"document" : @"image"));
  NSString *au = (__bridge_transfer NSString *)CFURLCreateStringByAddingPercentEscapes(NULL, (__bridge CFStringRef)auth, NULL, CFSTR("!*'();:@&=+$,/?%#[]"), kCFStringEncodingUTF8);
  NSString *u = [NSString stringWithFormat:@"https://%@/mms/%@/%@?auth=%@&token=%@", host, seg, tok, au ? au : auth, tok];
  NSMutableURLRequest *rq = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:u] cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:120];
  [rq setHTTPMethod:@"POST"]; [rq setHTTPBody:enc];
  [rq setValue:@"application/octet-stream" forHTTPHeaderField:@"Content-Type"];
  [rq setValue:@"https://web.whatsapp.com" forHTTPHeaderField:@"Origin"];
  NSHTTPURLResponse *resp = nil; NSError *ne = nil;
  NSData *body = [NSURLConnection sendSynchronousRequest:rq returningResponse:&resp error:&ne];
  if (!body) { *err = [NSString stringWithFormat:@"upload fallito: %@", [ne localizedDescription] ? [ne localizedDescription] : @"rete"]; return nil; }
  if ([resp statusCode] != 200) { *err = [NSString stringWithFormat:@"upload: HTTP %ld", (long)[resp statusCode]]; return nil; }
  id j = [NSJSONSerialization JSONObjectWithData:body options:0 error:NULL];
  if (![j isKindOfClass:[NSDictionary class]] || ![[j objectForKey:@"url"] length]) { *err = @"upload: risposta del server non valida"; return nil; }
  return [NSDictionary dictionaryWithObjectsAndKeys:[j objectForKey:@"url"], @"url", ([j objectForKey:@"direct_path"] ? [j objectForKey:@"direct_path"] : @""), @"directPath", nil];
}
+ (NSData *)pngFromWebP:(NSData *)webp maxSide:(int)maxSide {
  int w = 0, h = 0; uint8_t *px = NULL;
  if (!WAWebPDecode((const uint8_t *)[webp bytes], [webp length], &w, &h, &px) || !px) return nil;
  size_t n = (size_t)w * h, k;
  for (k = 0; k < n; k++) { uint8_t *p = px + k * 4; uint32_t a = p[3]; if (a < 255) { p[0] = (uint8_t)((p[0] * a + 127) / 255); p[1] = (uint8_t)((p[1] * a + 127) / 255); p[2] = (uint8_t)((p[2] * a + 127) / 255); } }   // premultiply for CoreGraphics
  CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
  CGContextRef c = CGBitmapContextCreate(px, w, h, 8, (size_t)w * 4, cs, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
  CGImageRef cg = c ? CGBitmapContextCreateImage(c) : NULL;
  NSData *out = nil;
  if (cg) {
    UIImage *img = [UIImage imageWithCGImage:cg];
    CGFloat sc = (CGFloat)maxSide / (CGFloat)MAX(w, h);
    if (sc < 1) {
      CGSize d = CGSizeMake(floorf(w * sc), floorf(h * sc));
      UIGraphicsBeginImageContextWithOptions(d, NO, 1);
      [img drawInRect:CGRectMake(0, 0, d.width, d.height)];
      img = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext();
    }
    out = UIImagePNGRepresentation(img);
    CGImageRelease(cg);
  }
  if (c) CGContextRelease(c);
  CGColorSpaceRelease(cs); free(px);
  return out;
}

static void AnimFrameCB(void *ctx, const uint8_t *rgba, int w, int h, int dur) {
  NSMutableDictionary *st = (__bridge NSMutableDictionary *)ctx;
  size_t n = (size_t)w * h, k; uint8_t *px = (uint8_t *)malloc(n * 4); if (!px) return;
  for (k = 0; k < n; k++) { uint32_t a = rgba[k * 4 + 3]; px[k * 4] = (uint8_t)((rgba[k * 4] * a + 127) / 255); px[k * 4 + 1] = (uint8_t)((rgba[k * 4 + 1] * a + 127) / 255); px[k * 4 + 2] = (uint8_t)((rgba[k * 4 + 2] * a + 127) / 255); px[k * 4 + 3] = (uint8_t)a; }
  CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
  CGContextRef c = CGBitmapContextCreate(px, w, h, 8, (size_t)w * 4, cs, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
  CGImageRef cg = c ? CGBitmapContextCreateImage(c) : NULL;
  if (cg) {
    UIImage *u = [UIImage imageWithCGImage:cg]; CGImageRelease(cg);
    [[st objectForKey:@"frames"] addObject:u];
    [st setObject:[NSNumber numberWithInt:[[st objectForKey:@"ms"] intValue] + dur] forKey:@"ms"];
  }
  if (c) CGContextRelease(c);
  CGColorSpaceRelease(cs); free(px);
}
+ (UIImage *)animatedImageFromWebP:(NSData *)webp maxSide:(int)maxSide {
  if ([webp length] < 30) return nil;
  NSMutableDictionary *st = [NSMutableDictionary dictionaryWithObjectsAndKeys:[NSMutableArray array], @"frames", [NSNumber numberWithInt:0], @"ms", nil];
  int n = WAWebPAnimate((const uint8_t *)[webp bytes], [webp length], maxSide, 48, AnimFrameCB, (__bridge void *)st);
  NSArray *fr = [st objectForKey:@"frames"];
  if (n < 2 || [fr count] < 2) return nil;
  return [UIImage animatedImageWithImages:fr duration:[[st objectForKey:@"ms"] intValue] / 1000.0];
}

static UIImage *ThumbFromSource(CGImageSourceRef src, int maxSide) {
  if (!src) return nil;
  NSDictionary *o = [NSDictionary dictionaryWithObjectsAndKeys:(id)kCFBooleanTrue, (id)kCGImageSourceCreateThumbnailFromImageAlways, (id)kCFBooleanTrue, (id)kCGImageSourceCreateThumbnailWithTransform, (id)kCFBooleanTrue, (id)kCGImageSourceShouldCache, [NSNumber numberWithInt:maxSide], (id)kCGImageSourceThumbnailMaxPixelSize, nil];
  CGImageRef cg = CGImageSourceCreateThumbnailAtIndex(src, 0, (__bridge CFDictionaryRef)o);
  CFRelease(src);
  if (!cg) return nil;
  UIImage *u = [UIImage imageWithCGImage:cg]; CGImageRelease(cg); return u;
}
+ (UIImage *)scaledImageWithData:(NSData *)d maxSide:(int)maxSide {
  if (![d length]) return nil;
  UIImage *u = ThumbFromSource(CGImageSourceCreateWithData((__bridge CFDataRef)d, NULL), maxSide);
  return u ? u : [UIImage imageWithData:d];
}
+ (UIImage *)scaledImageAtPath:(NSString *)path maxSide:(int)maxSide {
  if (![path length]) return nil;
  UIImage *u = ThumbFromSource(CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], NULL), maxSide);
  return u ? u : [UIImage imageWithContentsOfFile:path];
}
@end
