#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

// WhatsApp media crypto + CDN transfer (images, voice notes).
// File = AES-256-CBC(plain) || HMAC-SHA256(macKey, iv||cipher)[0:10]; keys = HKDF(mediaKey, "WhatsApp <Type> Keys", 112 bytes).
@interface WAMedia : NSObject
+ (NSString *)hkdfInfoForKind:(NSString *)kind;                  // @"image" / @"audio" / @"video" / @"document"
+ (NSData *)decrypt:(NSData *)file mediaKey:(NSData *)key kind:(NSString *)kind error:(NSString **)err;
+ (NSData *)encrypt:(NSData *)plain mediaKey:(NSData *)key kind:(NSString *)kind;   // cipher || mac10
+ (NSData *)sha256:(NSData *)d;
// Downloads and decrypts. media: url, directPath, mediaKey, kind, fileEncSha256 (optional). Completion runs on the MAIN queue.
+ (void)download:(NSDictionary *)media completion:(void (^)(NSData *plain, NSString *err))done;
// Blocking (call from a background queue). Returns @{url, directPath} or nil with *err.
+ (NSDictionary *)upload:(NSData *)encrypted kind:(NSString *)kind encSha:(NSData *)encSha host:(NSString *)host auth:(NSString *)auth error:(NSString **)err;
+ (NSData *)opusFromWav:(NSData *)wav;      // WAV recording -> Ogg/Opus voice note (nil on failure)
+ (NSData *)wavFromOgg:(NSData *)ogg;        // Ogg/Opus voice note -> 16 kHz WAV playable by AVAudioPlayer (nil on failure)
// Decodes a WebP (sticker) to PNG data, scaled so the longest side is at most maxSide. nil on failure.
+ (NSData *)pngFromWebP:(NSData *)webp maxSide:(int)maxSide;
// Memory-safe decode: ImageIO thumbnail (orientation applied) with longest side <= maxSide. nil on failure.
+ (UIImage *)scaledImageWithData:(NSData *)d maxSide:(int)maxSide;
+ (UIImage *)scaledImageAtPath:(NSString *)path maxSide:(int)maxSide;
// Animated WebP sticker -> animated UIImage (frames <= maxSide). nil if the file is not animated.
+ (UIImage *)animatedImageFromWebP:(NSData *)webp maxSide:(int)maxSide;
@end
