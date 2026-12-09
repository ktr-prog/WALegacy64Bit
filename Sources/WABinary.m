#import "WABinary.h"
#import "WATokens.h"
#import <zlib.h>

enum { T_LIST_EMPTY = 0, T_DICT0 = 236, T_INTEROP = 245, T_FB = 246, T_AD = 247, T_LIST8 = 248, T_LIST16 = 249,
  T_JIDPAIR = 250, T_HEX8 = 251, T_BIN8 = 252, T_BIN20 = 253, T_BIN32 = 254, T_NIB8 = 255 };

@interface WABinReader : NSObject { @public const uint8_t *b; NSUInteger n, i; BOOL bad; } @end
@implementation WABinReader
- (int)byte { if (i + 1 > n) { bad = YES; return 0; } return b[i++]; }
- (int)intN:(int)k { int v = 0, j; for (j = 0; j < k; j++) v = (v << 8) | [self byte]; return v; }
- (int)int20 { int a = [self byte], c = [self byte], d = [self byte]; return ((a & 15) << 16) + (c << 8) + d; }
- (NSData *)bytes:(NSUInteger)k { if (bad || i + k > n) { bad = YES; return nil; } NSData *d = [NSData dataWithBytes:b + i length:k]; i += k; return d; }
- (NSString *)chars:(NSUInteger)k { NSData *d = [self bytes:k]; if (!d) return @""; NSString *s = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding]; return s ? s : @""; }
- (NSString *)packed:(int)tag {
  int start = [self byte]; int cnt = start & 127, j; NSMutableString *s = [NSMutableString string];
  for (j = 0; j < cnt * 2 && !bad; j += 2) {
    int c = [self byte]; int k;
    for (k = 0; k < 2; k++) { int v = k == 0 ? (c >> 4) : (c & 15); unichar ch;
      if (tag == T_NIB8) { if (v <= 9) ch = '0' + v; else if (v == 10) ch = '-'; else if (v == 11) ch = '.'; else if (v == 15) ch = 0; else { bad = YES; return @""; } }
      else ch = v < 10 ? '0' + v : 'A' + v - 10;
      [s appendFormat:@"%C", ch]; }
  }
  if ((start >> 7) != 0 && [s length]) [s deleteCharactersInRange:NSMakeRange([s length] - 1, 1)];
  return s;
}
- (NSString *)string:(int)tag {
  if (tag >= 1 && tag < WA_SINGLE_N) return [NSString stringWithUTF8String:WA_SINGLE[tag]];
  switch (tag) {
    case 236: case 237: case 238: case 239: { int d = tag - T_DICT0; int idx = [self byte]; if (bad || d >= WA_DICT_N || idx >= WA_DICT_LEN[d]) { bad = YES; return @""; } return [NSString stringWithUTF8String:WA_DICT[d][idx]]; }
    case T_LIST_EMPTY: return @"";
    case T_BIN8: return [self chars:[self byte]];
    case T_BIN20: return [self chars:[self int20]];
    case T_BIN32: return [self chars:[self intN:4]];
    case T_JIDPAIR: { NSString *u = [self string:[self byte]]; NSString *s = [self string:[self byte]]; if (![s length]) { bad = YES; return @""; } return [NSString stringWithFormat:@"%@@%@", u, s]; }
    case T_FB: { NSString *u = [self string:[self byte]]; int dev = [self intN:2]; NSString *s = [self string:[self byte]]; return [NSString stringWithFormat:@"%@:%d@%@", u, dev, s]; }
    case T_INTEROP: { NSString *u = [self string:[self byte]]; int dev = [self intN:2]; int integ = [self intN:2]; NSString *s = [self string:[self byte]]; return [NSString stringWithFormat:@"%d-%@:%d@%@", integ, u, dev, s]; }
    case T_AD: { int dom = [self byte]; int dev = [self byte]; NSString *u = [self string:[self byte]];
      NSString *srv = dom == 1 ? @"lid" : dom == 128 ? @"hosted" : dom == 129 ? @"hosted.lid" : @"s.whatsapp.net";
      return dev ? [NSString stringWithFormat:@"%@:%d@%@", u, dev, srv] : [NSString stringWithFormat:@"%@@%@", u, srv]; }
    case T_HEX8: case T_NIB8: return [self packed:tag];
  }
  bad = YES; return @"";
}
- (int)listSize:(int)tag { if (tag == T_LIST_EMPTY) return 0; if (tag == T_LIST8) return [self byte]; if (tag == T_LIST16) return [self intN:2]; bad = YES; return 0; }
- (NSDictionary *)node {
  int size = [self listSize:[self byte]]; NSString *header = [self string:[self byte]];
  if (bad || !size || ![header length]) { bad = YES; return nil; }
  NSMutableDictionary *attrs = [NSMutableDictionary dictionary]; id content = nil; int na = (size - 1) >> 1, j;
  for (j = 0; j < na && !bad; j++) { NSString *k = [self string:[self byte]]; NSString *v = [self string:[self byte]]; [attrs setObject:v forKey:k]; }
  if (size % 2 == 0 && !bad) {
    int tag = [self byte];
    if (tag == T_LIST_EMPTY || tag == T_LIST8 || tag == T_LIST16) {
      int cnt = [self listSize:tag]; NSMutableArray *arr = [NSMutableArray array];
      for (j = 0; j < cnt && !bad; j++) { NSDictionary *c = [self node]; if (c) [arr addObject:c]; }
      content = arr;
    } else if (tag == T_BIN8) content = [self bytes:[self byte]];
    else if (tag == T_BIN20) content = [self bytes:[self int20]];
    else if (tag == T_BIN32) content = [self bytes:[self intN:4]];
    else content = [self string:tag];
  }
  if (bad) return nil;
  NSMutableDictionary *r = [NSMutableDictionary dictionary];
  [r setObject:header forKey:@"tag"]; [r setObject:attrs forKey:@"attrs"]; if (content) [r setObject:content forKey:@"content"];
  return r;
}
@end

@interface WABinWriter : NSObject { @public NSMutableData *d; } @end
@implementation WABinWriter
- (id)init { if ((self = [super init])) { d = [NSMutableData data]; } return self; }
- (void)b:(int)v { uint8_t x = (uint8_t)v; [d appendBytes:&x length:1]; }
- (void)len:(NSUInteger)l { if (l >= (1u << 20)) { [self b:T_BIN32]; [self b:(int)(l >> 24)]; [self b:(int)(l >> 16)]; [self b:(int)(l >> 8)]; [self b:(int)l]; }
  else if (l >= 256) { [self b:T_BIN20]; [self b:(int)((l >> 16) & 15)]; [self b:(int)(l >> 8)]; [self b:(int)l]; }
  else { [self b:T_BIN8]; [self b:(int)l]; } }
- (void)raw:(NSString *)s { NSData *u = [s dataUsingEncoding:NSUTF8StringEncoding]; [self len:[u length]]; [d appendData:u]; }
- (BOOL)token:(NSString *)s {
  const char *c = [s UTF8String]; int i, k;
  for (i = 1; i < WA_SINGLE_N; i++) if (WA_SINGLE[i][0] && strcmp(WA_SINGLE[i], c) == 0) { [self b:i]; return YES; }
  for (k = 0; k < WA_DICT_N; k++) for (i = 0; i < WA_DICT_LEN[k]; i++) if (WA_DICT[k][i][0] && strcmp(WA_DICT[k][i], c) == 0) { [self b:T_DICT0 + k]; [self b:i]; return YES; }
  return NO;
}
- (BOOL)isNibble:(NSString *)s { NSUInteger i, n = [s length]; if (!n || n > 127) return NO; for (i = 0; i < n; i++) { unichar c = [s characterAtIndex:i]; if (!((c >= '0' && c <= '9') || c == '-' || c == '.')) return NO; } return YES; }
- (int)nib:(unichar)c { if (c == '-') return 10; if (c == '.') return 11; if (c == 0) return 15; return c - '0'; }
- (void)packedNibble:(NSString *)s {
  NSUInteger n = [s length], i; [self b:T_NIB8]; int rl = (int)((n + 1) / 2); if (n % 2) rl |= 128; [self b:rl];
  for (i = 0; i + 1 < n; i += 2) [self b:([self nib:[s characterAtIndex:i]] << 4) | [self nib:[s characterAtIndex:i + 1]]];
  if (n % 2) [self b:([self nib:[s characterAtIndex:n - 1]] << 4) | 15];
}
- (void)string:(NSString *)s {
  if (!s) { [self b:T_LIST_EMPTY]; return; }
  if ([s length] == 0) { [self raw:s]; return; }
  if ([self token:s]) return;
  if ([self isNibble:s]) { [self packedNibble:s]; return; }
  NSRange at = [s rangeOfString:@"@"];
  { // device address  user:dev@server  ->  AD_JID (domain byte, device byte, user)
    NSRange co = [s rangeOfString:@":"];
    if (at.location != NSNotFound && co.location != NSNotFound && co.location > 0 && co.location < at.location) {
      NSString *u = [s substringToIndex:co.location], *dv = [s substringWithRange:NSMakeRange(co.location + 1, at.location - co.location - 1)], *srv = [s substringFromIndex:at.location + 1];
      BOOL digits = [u length] > 0 && [dv length] > 0 && [dv length] < 4; NSUInteger i;
      for (i = 0; i < [u length] && digits; i++) { unichar c = [u characterAtIndex:i]; if (c < '0' || c > '9') digits = NO; }
      for (i = 0; i < [dv length] && digits; i++) { unichar c = [dv characterAtIndex:i]; if (c < '0' || c > '9') digits = NO; }
      int dom = [srv isEqualToString:@"s.whatsapp.net"] ? 0 : [srv isEqualToString:@"lid"] ? 1 : [srv isEqualToString:@"hosted"] ? 128 : [srv isEqualToString:@"hosted.lid"] ? 129 : -1;
      if (digits && dom >= 0) {
        int dn = [dv intValue];
        if (dn == 0) { [self b:T_JIDPAIR]; [self string:u]; [self string:srv]; return; }
        [self b:T_AD]; [self b:dom]; [self b:dn]; [self string:u]; return;
      }
    }
  }
  if (at.location != NSNotFound && at.location > 0 && [s rangeOfString:@":"].location == NSNotFound) {
    NSString *u = [s substringToIndex:at.location], *srv = [s substringFromIndex:at.location + 1];
    [self b:T_JIDPAIR]; [self string:u]; [self string:srv]; return;
  }
  [self raw:s];
}
- (void)listStart:(NSUInteger)n { if (n == 0) [self b:T_LIST_EMPTY]; else if (n < 256) { [self b:T_LIST8]; [self b:(int)n]; } else { [self b:T_LIST16]; [self b:(int)(n >> 8)]; [self b:(int)n]; } }
- (void)node:(NSDictionary *)node {
  NSDictionary *attrs = [node objectForKey:@"attrs"]; id content = [node objectForKey:@"content"];
  NSArray *keys = [[attrs allKeys] sortedArrayUsingSelector:@selector(compare:)];
  [self listStart:2 * [keys count] + 1 + (content ? 1 : 0)];
  [self string:[node objectForKey:@"tag"]];
  for (NSString *k in keys) { [self string:k]; [self string:[attrs objectForKey:k]]; }
  if ([content isKindOfClass:[NSString class]]) [self string:content];
  else if ([content isKindOfClass:[NSData class]]) { [self len:[content length]]; [d appendData:content]; }
  else if ([content isKindOfClass:[NSArray class]]) { [self listStart:[content count]]; for (NSDictionary *c in content) [self node:c]; }
}
@end

@implementation WABinary
+ (NSDictionary *)decodeFrame:(NSData *)frame {
  if ([frame length] < 2) return nil;
  const uint8_t *p = [frame bytes]; NSData *body;
  if (p[0] & 2) {
    uLongf cap = [frame length] * 8 + 1024, out; NSMutableData *o = nil; int rc;
    for (;;) { o = [NSMutableData dataWithLength:cap]; out = cap; rc = uncompress([o mutableBytes], &out, p + 1, [frame length] - 1); if (rc != Z_BUF_ERROR || cap > (1u << 26)) break; cap *= 4; }
    if (rc != Z_OK) return nil; [o setLength:out]; body = o;
  } else body = [frame subdataWithRange:NSMakeRange(1, [frame length] - 1)];
  WABinReader *r = [[WABinReader alloc] init]; r->b = [body bytes]; r->n = [body length]; r->i = 0;
  return [r node];
}
+ (NSData *)encodeNode:(NSDictionary *)node {
  WABinWriter *w = [[WABinWriter alloc] init]; [w b:0]; [w node:node]; return w->d;
}
+ (NSDictionary *)node:(NSString *)tag attrs:(NSDictionary *)attrs content:(id)content {
  NSMutableDictionary *r = [NSMutableDictionary dictionary]; [r setObject:tag forKey:@"tag"]; [r setObject:(attrs ? attrs : @{}) forKey:@"attrs"];
  if (content) [r setObject:content forKey:@"content"]; return r;
}
+ (NSDictionary *)child:(NSDictionary *)node tag:(NSString *)tag { for (NSDictionary *c in [self children:node tag:nil]) if (!tag || [[c objectForKey:@"tag"] isEqualToString:tag]) return c; return nil; }
+ (NSArray *)children:(NSDictionary *)node tag:(NSString *)tag {
  id c = [node objectForKey:@"content"]; if (![c isKindOfClass:[NSArray class]]) return @[];
  if (!tag) return c; NSMutableArray *r = [NSMutableArray array];
  for (NSDictionary *n in c) if ([[n objectForKey:@"tag"] isEqualToString:tag]) [r addObject:n]; return r;
}
@end
