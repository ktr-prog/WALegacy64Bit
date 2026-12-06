#import "WASignal.h"
#import "WANoise.h"
#import "WACryptoCore.h"
#import "Curve25519.h"
#import "WAXed.h"
#import "WAPairing.h"
#import <Security/Security.h>
#import "WAKeychain.h"

static NSString *const kStoreKCService = @"WALegacy.store", *const kStoreKCAccount = @"signal";

#pragma mark - small protobuf reader

static BOOL SBVar(const uint8_t *p, size_t n, size_t *pos, uint64_t *out) {
  uint64_t v = 0; int sh = 0;
  while (*pos < n && sh < 64) { uint8_t b = p[(*pos)++]; v |= (uint64_t)(b & 0x7f) << sh; if (!(b & 0x80)) { *out = v; return YES; } sh += 7; }
  return NO;
}
static NSData *SBBytes(NSData *msg, uint32_t want) {
  const uint8_t *p = [msg bytes]; size_t n = [msg length], pos = 0;
  while (pos < n) {
    uint64_t key; if (!SBVar(p, n, &pos, &key)) return nil;
    uint32_t f = (uint32_t)(key >> 3), wt = (uint32_t)(key & 7);
    if (wt == 0) { uint64_t d; if (!SBVar(p, n, &pos, &d)) return nil; }
    else if (wt == 2) { uint64_t l; if (!SBVar(p, n, &pos, &l) || l > n - pos) return nil; if (f == want) return [NSData dataWithBytes:p + pos length:(NSUInteger)l]; pos += (size_t)l; }
    else if (wt == 1) { if (n - pos < 8) return nil; pos += 8; }
    else if (wt == 5) { if (n - pos < 4) return nil; pos += 4; }
    else return nil;
  }
  return nil;
}
static BOOL SBUInt(NSData *msg, uint32_t want, uint64_t *out) {
  const uint8_t *p = [msg bytes]; size_t n = [msg length], pos = 0;
  while (pos < n) {
    uint64_t key; if (!SBVar(p, n, &pos, &key)) return NO;
    uint32_t f = (uint32_t)(key >> 3), wt = (uint32_t)(key & 7);
    if (wt == 0) { uint64_t d; if (!SBVar(p, n, &pos, &d)) return NO; if (f == want) { *out = d; return YES; } }
    else if (wt == 2) { uint64_t l; if (!SBVar(p, n, &pos, &l) || l > n - pos) return NO; pos += (size_t)l; }
    else if (wt == 1) { if (n - pos < 8) return NO; pos += 8; }
    else if (wt == 5) { if (n - pos < 4) return NO; pos += 4; }
    else return NO;
  }
  return NO;
}

#pragma mark - crypto helpers

static NSData *Raw(const uint8_t *p, size_t n) { return [NSData dataWithBytes:p length:n]; }
static NSData *Strip(NSData *k) {            // Signal public keys carry a 0x05 type byte
  if ([k length] == 33 && ((const uint8_t *)[k bytes])[0] == 5) return [k subdataWithRange:NSMakeRange(1, 32)];
  return k;
}
static NSData *With05(NSData *k) {
  if ([k length] != 32) return k;
  NSMutableData *d = [NSMutableData dataWithLength:1]; ((uint8_t *)[d mutableBytes])[0] = 5; [d appendData:k]; return d;
}
static NSString *Hex(NSData *d) {
  const uint8_t *p = [d bytes]; NSMutableString *s = [NSMutableString stringWithCapacity:[d length] * 2]; NSUInteger i;
  for (i = 0; i < [d length]; i++) [s appendFormat:@"%02x", p[i]];
  return s;
}
static NSData *DH(NSData *priv, NSData *pub) {
  pub = Strip(pub);
  if ([priv length] != 32 || [pub length] != 32) return nil;
  uint8_t out[32]; wa_curve25519_scalarmult(out, [priv bytes], [pub bytes]); return Raw(out, 32);
}
static NSData *HMAC(NSData *key, NSData *data) {
  uint8_t out[32]; wa_n_hmac_sha256([key bytes], [key length], [data bytes], [data length], out); return Raw(out, 32);
}
static NSData *HKDF(NSData *ikm, NSData *salt, const char *info, size_t outLen) {
  NSMutableData *o = [NSMutableData dataWithLength:outLen];
  if (wa_n_hkdf([ikm bytes], [ikm length], [salt bytes], [salt length], (const uint8_t *)info, strlen(info), [o mutableBytes], outLen) != 0) return nil;
  return o;
}
static NSData *Zeros(NSUInteger n) { return [NSMutableData dataWithLength:n]; }
static NSMutableDictionary *DeepCopy(NSDictionary *d) {
  NSData *b = [NSPropertyListSerialization dataFromPropertyList:d format:NSPropertyListBinaryFormat_v1_0 errorDescription:NULL];
  if (!b) return nil;
  return [NSPropertyListSerialization propertyListWithData:b options:NSPropertyListMutableContainersAndLeaves format:NULL error:NULL];
}
static NSData *Cat(NSData *a, NSData *b) { NSMutableData *m = [NSMutableData dataWithData:a]; [m appendData:b]; return m; }

#pragma mark - store

static NSRecursiveLock *WASigLk(void) { static NSRecursiveLock *l; static dispatch_once_t o; dispatch_once(&o, ^{ l = [[NSRecursiveLock alloc] init]; }); return l; }
static void WAUnlockCleanup(NSRecursiveLock *__strong *p) { [*p unlock]; }
#define WA_LOCKED NSRecursiveLock *__strong _wal __attribute__((cleanup(WAUnlockCleanup))) = WASigLk(); [_wal lock];

static NSMutableDictionary *sAFwd, *sARev; static NSObject *sAMu;
static NSObject *AMu(void) { static dispatch_once_t o; dispatch_once(&o, ^{ sAMu = [[NSObject alloc] init]; }); return sAMu; }
@implementation WASignal {
  NSData *_idPriv, *_idPub, *_spkPriv, *_spkPub;
  uint32_t _regId;
  NSMutableDictionary *_root;     // prekeys / nextId / sessions / uploaded
  BOOL _loaded;
}

+ (WASignal *)shared {
  static WASignal *s; static dispatch_once_t once;
  dispatch_once(&once, ^{ s = [[WASignal alloc] init]; });
  return s;
}

static NSString *StorePath(void) {
  NSArray *a = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
  return [[a objectAtIndex:0] stringByAppendingPathComponent:@"walegacy_signal.plist"];
}
static NSMutableDictionary *ParseStore(NSData *b) {
  if (![b length]) return nil;
  NSMutableDictionary *d = [NSPropertyListSerialization propertyListWithData:b options:NSPropertyListMutableContainersAndLeaves format:NULL error:NULL];
  return [d isKindOfClass:[NSMutableDictionary class]] ? d : nil;
}
- (void)load { { WA_LOCKED
  if (_loaded) return;
  NSString *p = StorePath(), *bp = [p stringByAppendingString:@".bak"]; NSFileManager *fm = [NSFileManager defaultManager];
  BOOL exists = [fm fileExistsAtPath:p];
  NSData *b = exists ? [NSData dataWithContentsOfFile:p] : nil;
  NSMutableDictionary *d = ParseStore(b);
  if (!d && exists && !b) {                                  // file is there but cannot be read right now (device locked?): keep it, retry later, never overwrite it
    if (!_root) _root = [NSMutableDictionary dictionary];
    static BOOL warned; if (!warned) { warned = YES; [WAPairing appendLog:@"store segnale: file non leggibile ora, riprovo (non lo sovrascrivo)"]; }
    return;
  }
  if (!d) {                                                   // missing or corrupt: try the backup copy
    d = ParseStore([NSData dataWithContentsOfFile:bp]);
    if (d) [WAPairing appendLog:@"store segnale: ripristinato dalla copia di sicurezza"];
    else if (!exists && (d = ParseStore([WAKeychain dataForAccount:kStoreKCAccount service:kStoreKCService error:NULL]))) [WAPairing appendLog:@"store segnale: ripristinato dal Portachiavi (reinstallazione)"];   // the app was reinstalled: the Keychain copy survived
    else if (exists) { [fm removeItemAtPath:[p stringByAppendingString:@".corrotto"] error:NULL]; [fm moveItemAtPath:p toPath:[p stringByAppendingString:@".corrotto"] error:NULL]; [WAPairing appendLog:@"store segnale: file corrotto, ripartito da zero"]; }
  }
  _loaded = YES;
  _root = d ? d : [NSMutableDictionary dictionary];
  if (![_root objectForKey:@"prekeys"]) [_root setObject:[NSMutableDictionary dictionary] forKey:@"prekeys"];
  if (![_root objectForKey:@"sessions"]) [_root setObject:[NSMutableDictionary dictionary] forKey:@"sessions"];
  if (![_root objectForKey:@"nextId"]) [_root setObject:[NSNumber numberWithInt:1] forKey:@"nextId"];
}}
- (void)save { { WA_LOCKED
  if (!_loaded) return;                                       // never write an empty store over a file we could not read
  NSData *b = [NSPropertyListSerialization dataFromPropertyList:_root format:NSPropertyListBinaryFormat_v1_0 errorDescription:NULL];
  if (!b) { [WAPairing appendLog:@"store segnale: ERRORE serializzazione, non salvato"]; return; }
  NSString *p = StorePath(); NSFileManager *fm = [NSFileManager defaultManager];
  static NSTimeInterval lastBak;
  NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
  if (now - lastBak > 60 && [fm fileExistsAtPath:p]) { NSString *bp = [p stringByAppendingString:@".bak"]; [fm removeItemAtPath:bp error:NULL]; [fm copyItemAtPath:p toPath:bp error:NULL]; lastBak = now; }
  NSError *we = nil;
  if (![b writeToFile:p options:NSDataWritingAtomic | NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication error:&we]) [WAPairing appendLog:[NSString stringWithFormat:@"store segnale: ERRORE scrittura: %@", [we localizedDescription]]];
  [WASignal mirrorToKeychain:b];
}}
// The Keychain outlives a reinstall, the app's files do not: a copy of the store there keeps the sessions readable after one.
// Written at most every 3 seconds (the latest bytes win); flushed when the app goes to the background.
static NSData *sPendingKC; static BOOL sKCQueued;
+ (void)mirrorToKeychain:(NSData *)b {
  @synchronized ([WASignal class]) {
    sPendingKC = b;
    if (sKCQueued) return;
    sKCQueued = YES;
  }
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)), dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{ [WASignal flushKeychainCopy]; });
}
+ (void)flushKeychainCopy {
  NSData *b;
  @synchronized ([WASignal class]) { b = sPendingKC; sPendingKC = nil; sKCQueued = NO; }
  if ([b length]) [WAKeychain setData:b account:kStoreKCAccount service:kStoreKCService error:NULL];
}
+ (BOOL)hasKeychainCopy { return [[WAKeychain dataForAccount:kStoreKCAccount service:kStoreKCService error:NULL] length] > 0; }
+ (void)dropKeychainCopy { @synchronized ([WASignal class]) { sPendingKC = nil; } [WAKeychain removeAccount:kStoreKCAccount service:kStoreKCService error:NULL]; }
- (NSMutableDictionary *)prekeys { { WA_LOCKED [self load]; return [_root objectForKey:@"prekeys"]; } }
- (NSMutableDictionary *)sessions { { WA_LOCKED [self load]; return [_root objectForKey:@"sessions"]; } }

- (void)setIdentityPriv:(const uint8_t *)idPriv pub:(const uint8_t *)idPub signedPreKeyPriv:(const uint8_t *)spkPriv pub:(const uint8_t *)spkPub registrationId:(uint32_t)regId { { WA_LOCKED
  _idPriv = Raw(idPriv, 32); _idPub = Raw(idPub, 32); _spkPriv = Raw(spkPriv, 32); _spkPub = Raw(spkPub, 32); _regId = regId;
  [self load];
}}
- (BOOL)prekeysUploaded { { WA_LOCKED [self load]; return [[_root objectForKey:@"uploaded"] boolValue]; } }
- (void)setPrekeysUploaded:(BOOL)v { { WA_LOCKED [self load]; [_root setObject:[NSNumber numberWithBool:v] forKey:@"uploaded"]; [self save]; } }
- (int)preKeyCount { { WA_LOCKED return (int)[[self prekeys] count]; } }
- (BOOL)hasSessionWith:(NSString *)a { { WA_LOCKED return [[[self sessions] objectForKey:a] count] > 0; } }

- (NSArray *)generatePreKeys:(int)n { { WA_LOCKED
  [self load];
  NSMutableArray *out = [NSMutableArray array]; int next = [[_root objectForKey:@"nextId"] intValue], i;
  { int dn = (int)[[NSUserDefaults standardUserDefaults] integerForKey:@"wa_prekey_next"]; if (dn > next) next = dn; }
  if (next < 1000 || next > 16000000) next = 1000 + (int)(arc4random() % 8000000);        // never reuse ids the server may still hold with other keys
  for (i = 0; i < n; i++) {
    uint8_t priv[32], pub[32]; SecRandomCopyBytes(kSecRandomDefault, 32, priv); wa_curve25519_base(pub, priv);
    [[self prekeys] setObject:Raw(priv, 32) forKey:[NSString stringWithFormat:@"%d", next]];
    [out addObject:[NSDictionary dictionaryWithObjectsAndKeys:[NSNumber numberWithInt:next], @"id", Raw(pub, 32), @"pub", nil]];
    next++;
  }
  [_root setObject:[NSNumber numberWithInt:next] forKey:@"nextId"];
  [[NSUserDefaults standardUserDefaults] setInteger:next forKey:@"wa_prekey_next"];
  [self save];
  return out;
}}

- (void)wipe { { WA_LOCKED
  @synchronized (AMu()) { sAFwd = nil; sARev = nil; }
  [self load];
  NSNumber *keepId = [_root objectForKey:@"nextId"];
  [_root removeAllObjects];
  [_root setObject:[NSMutableDictionary dictionary] forKey:@"prekeys"];
  [_root setObject:[NSMutableDictionary dictionary] forKey:@"sessions"];
  [_root setObject:(keepId ? keepId : [NSNumber numberWithInt:1]) forKey:@"nextId"];
  [self save];
}}

#pragma mark - ratchet

static NSMutableDictionary *NewChain(BOOL sending, NSData *key) {
  return [NSMutableDictionary dictionaryWithObjectsAndKeys:[NSNumber numberWithBool:sending], @"send", [NSNumber numberWithInt:-1], @"ctr", key, @"key", [NSMutableDictionary dictionary], @"mk", nil];
}

// Port of fillMessageKeys. Returns an error text or nil.
static NSString *Fill(NSMutableDictionary *chain, int counter) {
  int cur = [[chain objectForKey:@"ctr"] intValue];
  if (cur >= counter) return nil;
  if (counter - cur > 2000) return @"messaggio troppo avanti (>2000)";
  NSData *key = [chain objectForKey:@"key"];
  if (!key) return @"catena chiusa";
  NSMutableDictionary *mk = [chain objectForKey:@"mk"];
  static const uint8_t one = 1, two = 2;
  while (cur < counter) {
    [mk setObject:HMAC(key, Raw(&one, 1)) forKey:[NSString stringWithFormat:@"%d", cur + 1]];
    key = HMAC(key, Raw(&two, 1));
    cur++;
  }
  [chain setObject:key forKey:@"key"]; [chain setObject:[NSNumber numberWithInt:cur] forKey:@"ctr"];
  return nil;
}

static BOOL CalcRatchet(NSMutableDictionary *s, NSData *remote, BOOL sending) {
  NSData *shared = DH([s objectForKey:@"ephPriv"], remote);
  NSData *out = shared ? HKDF(shared, [s objectForKey:@"root"], "WhisperRatchet", 64) : nil;
  if (!out) return NO;
  NSData *chainKey = [out subdataWithRange:NSMakeRange(32, 32)];
  NSData *name = sending ? [s objectForKey:@"ephPub"] : remote;
  [[s objectForKey:@"chains"] setObject:NewChain(sending, chainKey) forKey:Hex(name)];
  [s setObject:[out subdataWithRange:NSMakeRange(0, 32)] forKey:@"root"];
  return YES;
}

static NSString *StepRatchet(NSMutableDictionary *s, NSData *remote, int previousCounter) {
  NSMutableDictionary *chains = [s objectForKey:@"chains"];
  if ([chains objectForKey:Hex(remote)]) return nil;
  NSMutableDictionary *prev = [chains objectForKey:Hex([s objectForKey:@"lastRemote"])];
  if (prev) { NSString *e = Fill(prev, previousCounter); if (e) return e; [prev removeObjectForKey:@"key"]; }
  if (!CalcRatchet(s, remote, NO)) return @"ratchet: DH fallito";
  NSMutableDictionary *old = [chains objectForKey:Hex([s objectForKey:@"ephPub"])];
  if (old) { [s setObject:[old objectForKey:@"ctr"] forKey:@"prevCounter"]; [chains removeObjectForKey:Hex([s objectForKey:@"ephPub"])]; }
  uint8_t priv[32], pub[32]; SecRandomCopyBytes(kSecRandomDefault, 32, priv); wa_curve25519_base(pub, priv);
  [s setObject:Raw(priv, 32) forKey:@"ephPriv"]; [s setObject:Raw(pub, 32) forKey:@"ephPub"];
  if (!CalcRatchet(s, remote, YES)) return @"ratchet: DH fallito (invio)";
  [s setObject:remote forKey:@"lastRemote"];
  return nil;
}

// Decrypts a WhisperMessage with `s` (mutated). Returns padded plaintext or nil.
- (NSData *)whisperDecrypt:(NSData *)buf session:(NSMutableDictionary *)s error:(NSString **)err { { WA_LOCKED
  if ([buf length] < 10) { *err = @"WhisperMessage troppo corto"; return nil; }
  const uint8_t *b = [buf bytes];
  if ((b[0] >> 4) < 3 || (b[0] & 15) > 3) { *err = @"versione WhisperMessage non supportata"; return nil; }
  NSData *proto = [buf subdataWithRange:NSMakeRange(1, [buf length] - 9)];
  NSData *mac8 = [buf subdataWithRange:NSMakeRange([buf length] - 8, 8)];
  NSData *eph = SBBytes(proto, 1), *ct = SBBytes(proto, 4); uint64_t ctr = 0, prev = 0; SBUInt(proto, 2, &ctr); SBUInt(proto, 3, &prev);
  if ([eph length] < 32 || ![ct length]) { *err = @"WhisperMessage malformato"; return nil; }
  NSData *remote = Strip(eph);
  NSString *e = StepRatchet(s, remote, (int)prev); if (e) { *err = e; return nil; }
  [s removeObjectForKey:@"pending"];   // peer answered: the pre-key bundle is no longer needed
  NSMutableDictionary *chain = [[s objectForKey:@"chains"] objectForKey:Hex(remote)];
  if (!chain || [[chain objectForKey:@"send"] boolValue]) { *err = @"catena di ricezione assente"; return nil; }
  e = Fill(chain, (int)ctr); if (e) { *err = e; return nil; }
  NSString *ck = [NSString stringWithFormat:@"%d", (int)ctr];
  NSData *mk = [[chain objectForKey:@"mk"] objectForKey:ck];
  if (!mk) { *err = @"chiave già usata o mai generata"; return nil; }
  [[chain objectForKey:@"mk"] removeObjectForKey:ck];
  NSData *keys = HKDF(mk, Zeros(32), "WhisperMessageKeys", 80);
  if (!keys) { *err = @"HKDF fallito"; return nil; }
  uint8_t ver = 0x33;
  NSMutableData *macIn = [NSMutableData dataWithData:[s objectForKey:@"remoteId"]];
  [macIn appendData:With05(_idPub)]; [macIn appendBytes:&ver length:1]; [macIn appendData:proto];
  NSData *full = HMAC([keys subdataWithRange:NSMakeRange(32, 32)], macIn);
  if (!wa_ct_equal([full bytes], [mac8 bytes], 8)) { *err = @"MAC non valido"; return nil; }
  NSMutableData *pt = [NSMutableData dataWithLength:[ct length] + 16]; size_t plen = 0;
  if (wa_aes256cbc_decrypt([keys bytes], (const uint8_t *)[keys bytes] + 64, [ct bytes], [ct length], [pt mutableBytes], [pt length], &plen) != WA_CRYPTO_OK) { *err = @"AES-CBC fallito"; return nil; }
  [pt setLength:plen];
  return pt;
}}

// Port of SessionBuilder.initSession(isInitiator = false).
- (NSMutableDictionary *)makeIncomingSession:(NSData *)theirIdentity base:(NSData *)theirBase preKeyPriv:(NSData *)otPriv regId:(uint32_t)reg { { WA_LOCKED
  NSData *base = Strip(theirBase);
  NSMutableData *secret = [NSMutableData dataWithLength:32]; memset([secret mutableBytes], 0xff, 32);
  NSData *a2 = DH(_spkPriv, theirIdentity), *a1 = DH(_idPriv, base), *a3 = DH(_spkPriv, base), *a4 = otPriv ? DH(otPriv, base) : nil;
  if (!a1 || !a2 || !a3 || (otPriv && !a4)) return nil;
  [secret appendData:a2]; [secret appendData:a1]; [secret appendData:a3]; if (a4) [secret appendData:a4];
  NSData *master = HKDF(secret, Zeros(32), "WhisperText", 64); if (!master) return nil;
  NSMutableDictionary *s = [NSMutableDictionary dictionary];
  [s setObject:[master subdataWithRange:NSMakeRange(0, 32)] forKey:@"root"];
  [s setObject:_spkPriv forKey:@"ephPriv"]; [s setObject:_spkPub forKey:@"ephPub"];
  [s setObject:base forKey:@"lastRemote"]; [s setObject:[NSNumber numberWithInt:0] forKey:@"prevCounter"];
  [s setObject:[NSMutableDictionary dictionary] forKey:@"chains"];
  [s setObject:With05(Strip(theirIdentity)) forKey:@"remoteId"];
  [s setObject:base forKey:@"base"]; [s setObject:[NSNumber numberWithUnsignedInt:reg] forKey:@"regId"];
  return s;
}}

#pragma mark - public

static NSData *Unpad(NSData *d) {
  if (![d length]) return nil;
  uint8_t pad = ((const uint8_t *)[d bytes])[[d length] - 1];
  if (pad == 0 || pad > [d length]) return d;
  return [d subdataWithRange:NSMakeRange(0, [d length] - pad)];
}

- (NSData *)decrypt:(NSData *)data type:(NSString *)type from:(NSString *)addr error:(NSString **)error { { WA_LOCKED
  __autoreleasing NSString *dummy = nil; if (!error) error = &dummy;
  [self load];
  if (!_idPriv) { *error = @"identità non caricata"; return nil; }
  NSMutableArray *record = [NSMutableArray arrayWithArray:[[self sessions] objectForKey:addr]];
  NSData *plain = nil;
  if ([type isEqualToString:@"pkmsg"]) {
    if ([data length] < 2) { *error = @"pkmsg vuoto"; return nil; }
    uint8_t v = ((const uint8_t *)[data bytes])[0];
    if ((v >> 4) < 3 || (v & 15) > 3) { *error = @"versione pkmsg non supportata"; return nil; }
    NSData *pb = [data subdataWithRange:NSMakeRange(1, [data length] - 1)];
    NSData *base = SBBytes(pb, 2), *ident = SBBytes(pb, 3), *msg = SBBytes(pb, 4);
    uint64_t reg = 0, pkId = 0, spkId = 0; SBUInt(pb, 5, &reg); BOOL hasPk = SBUInt(pb, 1, &pkId); SBUInt(pb, 6, &spkId);
    if (!base || !ident || !msg) { *error = @"pkmsg malformato"; return nil; }
    NSData *baseRaw = Strip(base); NSMutableDictionary *found = nil; NSUInteger fi = 0, i;
    for (i = 0; i < [record count]; i++) if ([[[record objectAtIndex:i] objectForKey:@"base"] isEqualToData:baseRaw]) { found = [record objectAtIndex:i]; fi = i; break; }
    NSMutableDictionary *work; BOOL fresh = NO;
    if (found) work = DeepCopy(found);
    else {
      if (spkId != 1) { *error = [NSString stringWithFormat:@"signed prekey %llu sconosciuta", (unsigned long long)spkId]; return nil; }
      NSData *otPriv = nil;
      if (hasPk) { otPriv = [[self prekeys] objectForKey:[NSString stringWithFormat:@"%llu", (unsigned long long)pkId]]; if (!otPriv) { *error = [NSString stringWithFormat:@"prekey %llu mancante (già usata?)", (unsigned long long)pkId]; return nil; } }
      work = [self makeIncomingSession:ident base:base preKeyPriv:otPriv regId:(uint32_t)reg];
      if (!work) { *error = @"X3DH fallito"; return nil; }
      fresh = YES;
    }
    plain = [self whisperDecrypt:msg session:work error:error];
    if (!plain) return nil;
    if (fresh) {
      [record insertObject:work atIndex:0];
      if (hasPk) [[self prekeys] removeObjectForKey:[NSString stringWithFormat:@"%llu", (unsigned long long)pkId]];
    } else { [record removeObjectAtIndex:fi]; [record insertObject:work atIndex:0]; }
  } else {
    if (![record count]) { *error = @"nessuna sessione con questo mittente"; return nil; }
    NSUInteger i; NSString *lastErr = nil;
    for (i = 0; i < [record count]; i++) {
      NSMutableDictionary *work = DeepCopy([record objectAtIndex:i]); NSString *e = nil;
      plain = [self whisperDecrypt:data session:work error:&e];
      if (plain) { [record removeObjectAtIndex:i]; [record insertObject:work atIndex:0]; break; }
      lastErr = e;
    }
    if (!plain) { *error = lastErr ? lastErr : @"nessuna sessione valida"; return nil; }
  }
  while ([record count] > 4) [record removeLastObject];
  [[self sessions] setObject:record forKey:addr];
  [self save];
  return Unpad(plain);
}}

#pragma mark - outgoing

static void PutVar(NSMutableData *d, uint64_t v) { while (v >= 0x80) { uint8_t b = (uint8_t)(v | 0x80); [d appendBytes:&b length:1]; v >>= 7; } uint8_t b = (uint8_t)v; [d appendBytes:&b length:1]; }
static void PutBytes(NSMutableData *d, uint32_t field, NSData *v) { PutVar(d, (field << 3) | 2); PutVar(d, [v length]); [d appendData:v]; }
static void PutUInt(NSMutableData *d, uint32_t field, uint64_t v) { PutVar(d, field << 3); PutVar(d, v); }

// LID <-> phone number lookups are asked all the time from the main thread (every message, every chat). They must never wait for the big store lock
// (held while the whole Signal store is serialised and written to disk) nor scan the whole table: two small dictionaries guarded by their own mutex.
- (void)primeAliases {
  @synchronized (AMu()) { if (sAFwd) return; }
  NSDictionary *a; { WA_LOCKED [self load]; a = [[_root objectForKey:@"alias"] copy]; }
  @synchronized (AMu()) {
    if (sAFwd) return;
    sAFwd = [NSMutableDictionary dictionary]; sARev = [NSMutableDictionary dictionary];
    for (NSString *k in a) { NSString *v = [a objectForKey:k]; [sAFwd setObject:v forKey:k]; [sARev setObject:k forKey:v]; }
  }
}
- (NSString *)userForLid:(NSString *)lid {
  if (![lid length]) return nil;
  [self primeAliases];
  @synchronized (AMu()) { return [sARev objectForKey:lid]; }
}
- (NSString *)lidAliasForUser:(NSString *)u {
  if (![u length]) return nil;
  [self primeAliases];
  @synchronized (AMu()) { return [sAFwd objectForKey:u]; }
}
- (void)setLidAlias:(NSString *)lid forUser:(NSString *)u { { WA_LOCKED
  if (![lid length] || ![u length]) return;
  [self load];
  NSMutableDictionary *a = [_root objectForKey:@"alias"];
  if (!a) { a = [NSMutableDictionary dictionary]; [_root setObject:a forKey:@"alias"]; }
  if ([[a objectForKey:u] isEqualToString:lid]) return;
  [a setObject:lid forKey:u]; [self save];
  [self primeAliases];
  @synchronized (AMu()) { NSString *old = [sAFwd objectForKey:u]; if (old) [sARev removeObjectForKey:old]; [sAFwd setObject:lid forKey:u]; [sARev setObject:u forKey:lid]; }
  dispatch_async(dispatch_get_main_queue(), ^{ [[NSNotificationCenter defaultCenter] postNotificationName:@"WALidLearned" object:nil]; });       // chats created under the LID number can now get their real number / name
}}

- (NSString *)startSessionWith:(NSString *)addr registrationId:(uint32_t)reg identity:(NSData *)identity
                signedPreKeyId:(uint32_t)spkId signedPreKey:(NSData *)spk signature:(NSData *)sig
                      preKeyId:(int)pkId preKey:(NSData *)pk { { WA_LOCKED
  [self load];
  if (!_idPriv) return @"identità non caricata";
  NSData *theirId = Strip(identity), *theirSpk = Strip(spk), *theirPk = pk ? Strip(pk) : nil;
  if ([theirId length] != 32 || [theirSpk length] != 32 || [sig length] != 64) return @"bundle di chiavi malformato";
  NSData *signed33 = With05(theirSpk);
  if (!wa_xed_verify([theirId bytes], [signed33 bytes], [signed33 length], [sig bytes])) return @"firma della signed prekey non valida";
  uint8_t bpriv[32], bpub[32]; SecRandomCopyBytes(kSecRandomDefault, 32, bpriv); wa_curve25519_base(bpub, bpriv);
  NSData *basePriv = Raw(bpriv, 32), *basePub = Raw(bpub, 32);
  NSData *a1 = DH(_idPriv, theirSpk), *a2 = DH(basePriv, theirId), *a3 = DH(basePriv, theirSpk), *a4 = theirPk ? DH(basePriv, theirPk) : nil;
  if (!a1 || !a2 || !a3 || (theirPk && !a4)) return @"X3DH (invio) fallito";
  NSMutableData *secret = [NSMutableData dataWithLength:32]; memset([secret mutableBytes], 0xff, 32);
  [secret appendData:a1]; [secret appendData:a2]; [secret appendData:a3]; if (a4) [secret appendData:a4];
  NSData *master = HKDF(secret, Zeros(32), "WhisperText", 64); if (!master) return @"HKDF fallito";
  uint8_t epriv[32], epub[32]; SecRandomCopyBytes(kSecRandomDefault, 32, epriv); wa_curve25519_base(epub, epriv);
  NSMutableDictionary *s = [NSMutableDictionary dictionary];
  [s setObject:[master subdataWithRange:NSMakeRange(0, 32)] forKey:@"root"];
  [s setObject:Raw(epriv, 32) forKey:@"ephPriv"]; [s setObject:Raw(epub, 32) forKey:@"ephPub"];
  [s setObject:theirSpk forKey:@"lastRemote"]; [s setObject:[NSNumber numberWithInt:0] forKey:@"prevCounter"];
  [s setObject:[NSMutableDictionary dictionary] forKey:@"chains"];
  [s setObject:With05(theirId) forKey:@"remoteId"]; [s setObject:basePub forKey:@"base"];
  [s setObject:[NSNumber numberWithUnsignedInt:reg] forKey:@"regId"];
  NSMutableDictionary *pend = [NSMutableDictionary dictionaryWithObjectsAndKeys:[NSNumber numberWithUnsignedInt:spkId], @"spk", With05(basePub), @"base33", nil];
  if (pk && pkId >= 0) [pend setObject:[NSNumber numberWithInt:pkId] forKey:@"pk"];
  [s setObject:pend forKey:@"pending"];
  if (!CalcRatchet(s, theirSpk, YES)) return @"ratchet iniziale fallito";
  NSMutableArray *record = [NSMutableArray arrayWithArray:[[self sessions] objectForKey:addr]];
  [record insertObject:s atIndex:0];
  while ([record count] > 4) [record removeLastObject];
  [[self sessions] setObject:record forKey:addr];
  [self save];
  return nil;
}}

- (NSData *)encrypt:(NSData *)plain to:(NSString *)addr type:(NSString **)type error:(NSString **)error { { WA_LOCKED
  NSString *dummy = nil; __autoreleasing NSString *d2 = dummy; if (!error) error = &d2;
  [self load];
  NSArray *record = [[self sessions] objectForKey:addr];
  if (![record count]) { *error = @"nessuna sessione"; return nil; }
  NSMutableDictionary *s = DeepCopy([record objectAtIndex:0]);
  NSMutableDictionary *chain = [[s objectForKey:@"chains"] objectForKey:Hex([s objectForKey:@"ephPub"])];
  if (!chain || ![[chain objectForKey:@"send"] boolValue]) { *error = @"catena di invio assente"; return nil; }
  NSString *e = Fill(chain, [[chain objectForKey:@"ctr"] intValue] + 1); if (e) { *error = e; return nil; }
  int counter = [[chain objectForKey:@"ctr"] intValue];
  NSString *ck = [NSString stringWithFormat:@"%d", counter];
  NSData *mk = [[chain objectForKey:@"mk"] objectForKey:ck];
  if (!mk) { *error = @"chiave messaggio mancante"; return nil; }
  [[chain objectForKey:@"mk"] removeObjectForKey:ck];
  NSData *keys = HKDF(mk, Zeros(32), "WhisperMessageKeys", 80); if (!keys) { *error = @"HKDF fallito"; return nil; }
  // WhatsApp padding: 1..16 bytes, each equal to the pad length
  uint8_t pl; SecRandomCopyBytes(kSecRandomDefault, 1, &pl); pl = (pl & 15) + 1;
  NSMutableData *padded = [NSMutableData dataWithData:plain]; { uint8_t i; for (i = 0; i < pl; i++) [padded appendBytes:&pl length:1]; }
  NSMutableData *ct = [NSMutableData dataWithLength:[padded length] + 16]; size_t clen = 0;
  if (wa_aes256cbc_encrypt([keys bytes], (const uint8_t *)[keys bytes] + 64, [padded bytes], [padded length], [ct mutableBytes], [ct length], &clen) != WA_CRYPTO_OK) { *error = @"AES-CBC fallito"; return nil; }
  [ct setLength:clen];
  NSMutableData *proto = [NSMutableData data];
  PutBytes(proto, 1, With05([s objectForKey:@"ephPub"])); PutUInt(proto, 2, (uint64_t)counter);
  PutUInt(proto, 3, (uint64_t)[[s objectForKey:@"prevCounter"] intValue]); PutBytes(proto, 4, ct);
  uint8_t ver = 0x33;
  NSMutableData *macIn = [NSMutableData dataWithData:With05(_idPub)];
  [macIn appendData:[s objectForKey:@"remoteId"]]; [macIn appendBytes:&ver length:1]; [macIn appendData:proto];
  NSData *mac = HMAC([keys subdataWithRange:NSMakeRange(32, 32)], macIn);
  NSMutableData *msg = [NSMutableData dataWithBytes:&ver length:1]; [msg appendData:proto]; [msg appendBytes:[mac bytes] length:8];
  NSData *out = msg; NSString *t = @"msg";
  NSDictionary *pend = [s objectForKey:@"pending"];
  if (pend) {
    NSMutableData *pk = [NSMutableData data];
    if ([pend objectForKey:@"pk"]) PutUInt(pk, 1, (uint64_t)[[pend objectForKey:@"pk"] intValue]);
    PutBytes(pk, 2, [pend objectForKey:@"base33"]); PutBytes(pk, 3, With05(_idPub)); PutBytes(pk, 4, msg);
    PutUInt(pk, 5, _regId); PutUInt(pk, 6, (uint64_t)[[pend objectForKey:@"spk"] intValue]);
    NSMutableData *body = [NSMutableData dataWithBytes:&ver length:1]; [body appendData:pk];
    out = body; t = @"pkmsg";
  }
  NSMutableArray *rec = [NSMutableArray arrayWithArray:record];
  [rec replaceObjectAtIndex:0 withObject:s];
  [[self sessions] setObject:rec forKey:addr];
  [self save];
  if (type) *type = t;
  return out;
}}

#pragma mark - group sender keys

static NSData *SKStep(NSData *ck, uint8_t b) { return HMAC(ck, Raw(&b, 1)); }

- (NSMutableDictionary *)skStore { { WA_LOCKED [self load]; NSMutableDictionary *d = [_root objectForKey:@"sk"]; if (!d) { d = [NSMutableDictionary dictionary]; [_root setObject:d forKey:@"sk"]; } return d; } }

// The same group member can show up under different addresses: "39333:12@s.whatsapp.net" (phone) in the pairwise message that carries
// the sender key, "1234:12@lid" (LID) in the group message itself. Keys are stored under ONE canonical name (phone user if known + device),
// otherwise a group message could never find the key it was just given ("stops receiving group messages, sync does not help").
- (NSString *)skAddr:(NSString *)addr { { WA_LOCKED
  if (![addr length]) return @"";
  NSRange at = [addr rangeOfString:@"@"];
  NSString *left = at.location != NSNotFound ? [addr substringToIndex:at.location] : addr;
  NSString *dom = at.location != NSNotFound ? [addr substringFromIndex:at.location + 1] : @"";
  NSString *user = left, *dev = @"0";
  NSRange co = [left rangeOfString:@":"]; if (co.location != NSNotFound) { user = [left substringToIndex:co.location]; dev = [left substringFromIndex:co.location + 1]; }
  NSRange us = [user rangeOfString:@"_"]; if (us.location != NSNotFound) user = [user substringToIndex:us.location];
  if ([dom hasPrefix:@"lid"]) { NSString *pn = [self userForLid:user]; if ([pn length]) user = pn; }
  return [NSString stringWithFormat:@"%@:%@", user, dev];
}}
// Finds the stored sender key of (group, member): canonical name first, then the old exact name, then any key of that group whose address means the same member.
- (NSString *)skKeyFor:(NSString *)gid addr:(NSString *)addr { { WA_LOCKED
  NSMutableDictionary *store = [self skStore]; NSString *canon = [self skAddr:addr];
  NSString *k1 = [NSString stringWithFormat:@"%@|%@", gid, canon]; if ([store objectForKey:k1]) return k1;
  NSString *k2 = [NSString stringWithFormat:@"%@|%@", gid, addr]; if ([store objectForKey:k2]) return k2;
  NSString *pre = [gid stringByAppendingString:@"|"];
  for (NSString *k in [store allKeys]) {
    if (![k hasPrefix:pre] || [k hasSuffix:@"|ME"]) continue;
    if ([[self skAddr:[k substringFromIndex:[pre length]]] isEqualToString:canon]) return k;
  }
  return nil;
}}

- (BOOL)processSenderKeyDistribution:(NSData *)skdm group:(NSString *)gid sender:(NSString *)addr { { WA_LOCKED
  if ([skdm length] < 10 || !gid || !addr) return NO;
  NSData *proto = [skdm subdataWithRange:NSMakeRange(1, [skdm length] - 1)];
  uint64_t kid = 0, it = 0; NSData *ck = SBBytes(proto, 3), *sg = SBBytes(proto, 4);
  if (!SBUInt(proto, 1, &kid)) kid = 0;
  SBUInt(proto, 2, &it);
  if ([ck length] != 32 || [sg length] < 32) return NO;
  NSMutableDictionary *st = [NSMutableDictionary dictionaryWithObjectsAndKeys:[NSNumber numberWithUnsignedLongLong:kid], @"id", [NSNumber numberWithUnsignedLongLong:it], @"iter", ck, @"ck", Strip(sg), @"sign", [NSMutableDictionary dictionary], @"skipped", nil];
  { NSString *old = [self skKeyFor:gid addr:addr]; NSString *nk = [NSString stringWithFormat:@"%@|%@", gid, [self skAddr:addr]]; if (old && ![old isEqualToString:nk]) [[self skStore] removeObjectForKey:old]; [[self skStore] setObject:st forKey:nk]; }
  [self save];
  return YES;
}}

static NSData *SKDerive(NSData *seed) { return HKDF(seed, Zeros(32), "WhisperGroup", 48); }   // iv[0:16] + cipherKey[16:48]

- (NSData *)groupDecrypt:(NSData *)data group:(NSString *)gid sender:(NSString *)addr error:(NSString **)error { { WA_LOCKED
  __autoreleasing NSString *dummy = nil; if (!error) error = &dummy;
  NSString *key = [self skKeyFor:gid addr:addr];
  NSDictionary *orig = key ? [[self skStore] objectForKey:key] : nil;
  if (!orig) { *error = [NSString stringWithFormat:@"nessuna sender key per questo gruppo/mittente (%@)", [self skAddr:addr]]; return nil; }
  { NSString *nk = [NSString stringWithFormat:@"%@|%@", gid, [self skAddr:addr]]; if (![nk isEqualToString:key]) { [[self skStore] removeObjectForKey:key]; [[self skStore] setObject:orig forKey:nk]; key = nk; } }      // move an old-style key to the canonical name
  if ([data length] < 70) { *error = @"skmsg troppo corto"; return nil; }
  NSData *proto = [data subdataWithRange:NSMakeRange(1, [data length] - 65)];
  NSData *ct = SBBytes(proto, 3); uint64_t kid = 0, it = 0; SBUInt(proto, 1, &kid); SBUInt(proto, 2, &it);
  if (![ct length]) { *error = @"skmsg malformato"; return nil; }
  NSMutableDictionary *st = DeepCopy(orig);
  if ([[st objectForKey:@"id"] unsignedLongLongValue] != kid) { *error = @"sender key con id diverso (serve una nuova distribuzione)"; return nil; }
  NSData *sig = [data subdataWithRange:NSMakeRange([data length] - 64, 64)], *signed_ = [data subdataWithRange:NSMakeRange(0, [data length] - 64)];
  if (!wa_xed_verify([[st objectForKey:@"sign"] bytes], [signed_ bytes], [signed_ length], [sig bytes])) { *error = @"firma skmsg non valida"; return nil; }
  NSMutableDictionary *skipped = [st objectForKey:@"skipped"];
  uint64_t cur = [[st objectForKey:@"iter"] unsignedLongLongValue]; NSData *ck = [st objectForKey:@"ck"], *seed = nil;
  if (it < cur) {
    NSString *k = [NSString stringWithFormat:@"%llu", it]; seed = [skipped objectForKey:k];
    if (!seed) { *error = @"messaggio di gruppo già usato"; return nil; }
    [skipped removeObjectForKey:k];
  } else {
    if (it - cur > 6000) { *error = @"troppi messaggi di gruppo saltati"; return nil; }
    while (cur < it) { [skipped setObject:SKStep(ck, 1) forKey:[NSString stringWithFormat:@"%llu", cur]]; ck = SKStep(ck, 2); cur++; }
    seed = SKStep(ck, 1); ck = SKStep(ck, 2); cur++;
    [st setObject:ck forKey:@"ck"]; [st setObject:[NSNumber numberWithUnsignedLongLong:cur] forKey:@"iter"];
    while ([skipped count] > 200) [skipped removeObjectForKey:[[skipped allKeys] objectAtIndex:0]];
  }
  NSData *kd = SKDerive(seed); if (!kd) { *error = @"HKDF fallito"; return nil; }
  NSMutableData *pt = [NSMutableData dataWithLength:[ct length] + 16]; size_t plen = 0;
  if (wa_aes256cbc_decrypt((const uint8_t *)[kd bytes] + 16, [kd bytes], [ct bytes], [ct length], [pt mutableBytes], [pt length], &plen) != WA_CRYPTO_OK) { *error = @"AES-CBC gruppo fallito"; return nil; }
  [pt setLength:plen];
  [[self skStore] setObject:st forKey:key]; [self save];
  return Unpad(pt);
}}

- (NSMutableDictionary *)ownSK:(NSString *)gid create:(BOOL)create { { WA_LOCKED
  NSString *key = [NSString stringWithFormat:@"%@|ME", gid];
  NSMutableDictionary *st = [[self skStore] objectForKey:key];
  if (!st && create) {
    uint8_t ck[32], sp[32], spub[32], r[4]; SecRandomCopyBytes(kSecRandomDefault, 32, ck); SecRandomCopyBytes(kSecRandomDefault, 32, sp); SecRandomCopyBytes(kSecRandomDefault, 4, r);
    wa_curve25519_base(spub, sp);
    uint32_t kid = ((r[0] << 24) | (r[1] << 16) | (r[2] << 8) | r[3]) & 0x7fffffff;
    st = [NSMutableDictionary dictionaryWithObjectsAndKeys:[NSNumber numberWithUnsignedInt:kid], @"id", [NSNumber numberWithInt:0], @"iter", Raw(ck, 32), @"ck", Raw(sp, 32), @"signPriv", Raw(spub, 32), @"sign", [NSMutableArray array], @"sentTo", nil];
    [[self skStore] setObject:st forKey:key]; [self save];
  }
  return st;
}}

- (NSData *)distributionForGroup:(NSString *)gid { { WA_LOCKED
  NSMutableDictionary *st = [self ownSK:gid create:YES];
  NSMutableData *p = [NSMutableData data]; uint8_t ver = 0x33;
  PutUInt(p, 1, [[st objectForKey:@"id"] unsignedLongLongValue]); PutUInt(p, 2, [[st objectForKey:@"iter"] unsignedLongLongValue]);
  PutBytes(p, 3, [st objectForKey:@"ck"]); PutBytes(p, 4, With05([st objectForKey:@"sign"]));
  NSMutableData *o = [NSMutableData dataWithBytes:&ver length:1]; [o appendData:p]; return o;
}}

- (NSData *)groupEncrypt:(NSData *)plain group:(NSString *)gid error:(NSString **)error { { WA_LOCKED
  __autoreleasing NSString *dummy = nil; if (!error) error = &dummy;
  NSMutableDictionary *st = [self ownSK:gid create:YES];
  uint64_t it = [[st objectForKey:@"iter"] unsignedLongLongValue]; NSData *ck = [st objectForKey:@"ck"];
  NSData *kd = SKDerive(SKStep(ck, 1)); if (!kd) { *error = @"HKDF fallito"; return nil; }
  uint8_t pl; SecRandomCopyBytes(kSecRandomDefault, 1, &pl); pl = (pl & 15) + 1;
  NSMutableData *padded = [NSMutableData dataWithData:plain]; { uint8_t i; for (i = 0; i < pl; i++) [padded appendBytes:&pl length:1]; }
  NSMutableData *ct = [NSMutableData dataWithLength:[padded length] + 16]; size_t clen = 0;
  if (wa_aes256cbc_encrypt((const uint8_t *)[kd bytes] + 16, [kd bytes], [padded bytes], [padded length], [ct mutableBytes], [ct length], &clen) != WA_CRYPTO_OK) { *error = @"AES-CBC gruppo fallito"; return nil; }
  [ct setLength:clen];
  NSMutableData *proto = [NSMutableData data];
  PutUInt(proto, 1, [[st objectForKey:@"id"] unsignedLongLongValue]); PutUInt(proto, 2, it); PutBytes(proto, 3, ct);
  uint8_t ver = 0x33; NSMutableData *msg = [NSMutableData dataWithBytes:&ver length:1]; [msg appendData:proto];
  uint8_t rnd[64], sig[64]; SecRandomCopyBytes(kSecRandomDefault, 64, rnd);
  wa_xed_sign(sig, [[st objectForKey:@"signPriv"] bytes], [msg bytes], [msg length], rnd);
  [msg appendBytes:sig length:64];
  [st setObject:SKStep(ck, 2) forKey:@"ck"]; [st setObject:[NSNumber numberWithUnsignedLongLong:it + 1] forKey:@"iter"];
  [self save];
  return msg;
}}

- (void)forgetSession:(NSString *)addr { { WA_LOCKED [self load]; if (addr) { [[self sessions] removeObjectForKey:addr]; [self save]; } } }
- (void)group:(NSString *)gid unmarkKeySentTo:(NSString *)j { { WA_LOCKED NSMutableDictionary *st = [self ownSK:gid create:NO]; [[st objectForKey:@"sentTo"] removeObject:j]; [self save]; } }
- (BOOL)group:(NSString *)gid alreadySentKeyTo:(NSString *)j { { WA_LOCKED return [[[self ownSK:gid create:NO] objectForKey:@"sentTo"] containsObject:j]; } }
- (void)group:(NSString *)gid markKeySentTo:(NSArray *)js { { WA_LOCKED
  NSMutableDictionary *st = [self ownSK:gid create:YES]; NSMutableArray *a = [st objectForKey:@"sentTo"];
  for (NSString *j in js) if (![a containsObject:j]) [a addObject:j];
  [self save];
}}

@end
