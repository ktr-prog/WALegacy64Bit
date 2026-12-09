#import <Foundation/Foundation.h>
// WhatsApp binary XML ("WABinary"), ported from Baileys src/WABinary. A node is an NSDictionary:
//   @"tag" NSString, @"attrs" NSDictionary<NSString*,NSString*>, @"content" nil | NSString | NSData | NSArray of nodes
@interface WABinary : NSObject
// Frame payload (after the Noise decrypt): flag byte (0 = plain, 2 = zlib) + node. Returns nil on malformed input.
+ (NSDictionary *)decodeFrame:(NSData *)frame;
+ (NSData *)encodeNode:(NSDictionary *)node;   // includes the leading 0x00 flag byte
+ (NSDictionary *)node:(NSString *)tag attrs:(NSDictionary *)attrs content:(id)content;
+ (NSDictionary *)child:(NSDictionary *)node tag:(NSString *)tag;
+ (NSArray *)children:(NSDictionary *)node tag:(NSString *)tag;
@end
