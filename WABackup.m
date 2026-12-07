#import "WABackup.h"
#import "WAKeychain.h"
#import "WAModels.h"
#import "WAPairing.h"
#import "WASignal.h"
#import "WAUI.h"

static NSString *const kBackupMagic = @"WALegacyBackup";
static WABackup *sPicker;                       // keeps the document picker's delegate alive
static __weak UIViewController *sHost;

@interface WABackup () <UIDocumentPickerDelegate>
@end

@implementation WABackup

+ (NSString *)docs { return [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) objectAtIndex:0]; }

// Everything in Documents (media included: a full backup) except the emoji pictures, the logs and temporary files.
+ (NSArray *)collectFiles {
  NSString *docs = [self docs];
  NSArray *skipDirs = [NSArray arrayWithObjects:@"Emoji", @"Inbox", @"tmp", @"Link Previews", @".restore-pending", nil];
  NSMutableArray *out = [NSMutableArray array];
  NSDirectoryEnumerator *en = [[NSFileManager defaultManager] enumeratorAtPath:docs];
  NSString *rel;
  while ((rel = [en nextObject])) {
    NSString *top = [[rel pathComponents] firstObject];
    if ([skipDirs containsObject:top]) { if ([[en fileAttributes] objectForKey:NSFileType] == NSFileTypeDirectory) [en skipDescendants]; continue; }
    if ([[en fileAttributes] objectForKey:NSFileType] != NSFileTypeRegular) continue;
    NSString *ext = [[rel pathExtension] lowercaseString];
    if ([ext isEqualToString:@"log"] || [ext isEqualToString:@"walegacy"]) continue;
    [out addObject:rel];
  }
  return out;
}

// File format: "WALEGACYBK2\n", then entries of [name length u32][name][data length u64][data], written and read
// piece by piece so that gigabytes of media never sit in memory. The first entry "__meta.plist" holds settings and keys.
static BOOL WAWriteAll(NSFileHandle *h, NSData *d) { @try { [h writeData:d]; return YES; } @catch (NSException *e) { return NO; } }
static BOOL WAWriteEntry(NSFileHandle *h, NSString *name, NSData *data, NSString *srcPath) {
  NSData *nm = [name dataUsingEncoding:NSUTF8StringEncoding];
  uint32_t nl = CFSwapInt32HostToLittle((uint32_t)[nm length]);
  unsigned long long len = data ? [data length] : [[[[NSFileManager defaultManager] attributesOfItemAtPath:srcPath error:NULL] objectForKey:NSFileSize] unsignedLongLongValue];
  uint64_t dl = CFSwapInt64HostToLittle(len);
  if (!WAWriteAll(h, [NSData dataWithBytes:&nl length:4]) || !WAWriteAll(h, nm) || !WAWriteAll(h, [NSData dataWithBytes:&dl length:8])) return NO;
  if (data) return WAWriteAll(h, data);
  NSFileHandle *in = [NSFileHandle fileHandleForReadingAtPath:srcPath]; if (!in) return NO;
  unsigned long long done = 0;
  while (done < len) {
    @autoreleasepool {
      NSData *chunk = [in readDataOfLength:(NSUInteger)MIN(1024ULL * 1024ULL, len - done)];
      if (![chunk length]) break;
      if (!WAWriteAll(h, chunk)) { [in closeFile]; return NO; }
      done += [chunk length];
    }
  }
  [in closeFile];
  while (done < len) { @autoreleasepool { NSUInteger z = (NSUInteger)MIN(1024ULL * 1024ULL, len - done); if (!WAWriteAll(h, [NSMutableData dataWithLength:z])) return NO; done += z; } }   // file shrank meanwhile: keep the layout
  return YES;
}

+ (void)exportFrom:(UIViewController *)vc {
  UIAlertController *a = [UIAlertController alertControllerWithTitle:WAT(@"Export backup")
    message:WAT(@"The backup holds your chats and your WhatsApp login. Anyone who has this file can read your messages: keep it only where you alone have access (e.g. Files on this iPhone or your iCloud Drive).")
    preferredStyle:UIAlertControllerStyleAlert];
  [a addAction:[UIAlertAction actionWithTitle:WAT(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
  [a addAction:[UIAlertAction actionWithTitle:WAT(@"Export") style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [self doExportFrom:vc]; }]];
  [vc presentViewController:a animated:YES completion:nil];
}

+ (UIAlertController *)busy:(NSString *)t on:(UIViewController *)vc {
  UIAlertController *w = [UIAlertController alertControllerWithTitle:t message:@"\n" preferredStyle:UIAlertControllerStyleAlert];
  [vc presentViewController:w animated:YES completion:nil];
  return w;
}
+ (void)doExportFrom:(UIViewController *)vc {
  [[WAStore shared] saveNow];
  [WASignal flushKeychainCopy];
  UIAlertController *w = [self busy:WAT(@"Preparing backup\u2026") on:vc];
  dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
    NSArray *files = [self collectFiles];
    NSMutableDictionary *meta = [NSMutableDictionary dictionary];
    [meta setObject:kBackupMagic forKey:@"magic"]; [meta setObject:[NSNumber numberWithInt:2] forKey:@"version"]; [meta setObject:[NSDate date] forKey:@"date"];
    [meta setObject:[NSNumber numberWithUnsignedInteger:[files count]] forKey:@"count"];
    NSDictionary *defs = [[NSUserDefaults standardUserDefaults] persistentDomainForName:[[NSBundle mainBundle] bundleIdentifier]];
    if (defs && [NSPropertyListSerialization propertyList:defs isValidForFormat:NSPropertyListBinaryFormat_v1_0]) [meta setObject:defs forKey:@"defaults"];
    NSData *creds = [WAKeychain dataForAccount:@"creds" service:@"WALegacy.md" error:NULL];
    NSData *store = [WAKeychain dataForAccount:@"signal" service:@"WALegacy.store" error:NULL];
    if (creds) [meta setObject:creds forKey:@"creds"];
    if (store) [meta setObject:store forKey:@"store"];
    NSData *mp = [NSPropertyListSerialization dataWithPropertyList:meta format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    NSDateFormatter *f = [[NSDateFormatter alloc] init]; f.dateFormat = @"yyyy-MM-dd HH.mm";
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"WALegacy Backup %@.walegacy", [f stringFromDate:[NSDate date]]]];
    [[NSFileManager defaultManager] createFileAtPath:path contents:nil attributes:nil];
    NSFileHandle *h = [NSFileHandle fileHandleForWritingAtPath:path];
    BOOL ok = h && mp && WAWriteAll(h, [@"WALEGACYBK2\n" dataUsingEncoding:NSUTF8StringEncoding]) && WAWriteEntry(h, @"__meta.plist", mp, nil);
    NSString *docs = [self docs];
    for (NSString *rel in files) { if (!ok) break; ok = WAWriteEntry(h, rel, nil, [docs stringByAppendingPathComponent:rel]); }
    [h closeFile];
    unsigned long long size = [[[[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL] objectForKey:NSFileSize] unsignedLongLongValue];
    dispatch_async(dispatch_get_main_queue(), ^{
      [w dismissViewControllerAnimated:YES completion:^{
        if (!ok) { [[NSFileManager defaultManager] removeItemAtPath:path error:NULL]; [WAUI alert:WAT(@"The backup could not be written (is there enough free space?).")]; return; }
        (void)size;
        // the share sheet: Save to Files, iCloud Drive, AirDrop...
        UIActivityViewController *av = [[UIActivityViewController alloc] initWithActivityItems:[NSArray arrayWithObject:[NSURL fileURLWithPath:path]] applicationActivities:nil];
        av.completionWithItemsHandler = ^(UIActivityType t, BOOL done, NSArray *items, NSError *err) { [[NSFileManager defaultManager] removeItemAtPath:path error:NULL]; };
        if (av.popoverPresentationController) { av.popoverPresentationController.sourceView = vc.view; av.popoverPresentationController.sourceRect = CGRectMake(vc.view.bounds.size.width / 2, vc.view.bounds.size.height / 2, 1, 1); }
        [vc presentViewController:av animated:YES completion:nil];
      }];
    });
  });
}

+ (void)importFrom:(UIViewController *)vc {
  sPicker = [[WABackup alloc] init]; sHost = vc;
  UIDocumentPickerViewController *p = [[UIDocumentPickerViewController alloc] initWithDocumentTypes:[NSArray arrayWithObjects:@"public.data", @"public.item", nil] inMode:UIDocumentPickerModeImport];
  p.delegate = sPicker;
  [vc presentViewController:p animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)c didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls { [WABackup restoreFromURL:[urls firstObject]]; sPicker = nil; }
- (void)documentPicker:(UIDocumentPickerViewController *)c didPickDocumentAtURL:(NSURL *)url { [WABackup restoreFromURL:url]; sPicker = nil; }
- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)c { sPicker = nil; }

+ (void)restoreFromURL:(NSURL *)url {
  if (!url) return;
  // copy it in first (it may sit in iCloud Drive), then read it piece by piece
  BOOL scoped = [url startAccessingSecurityScopedResource];
  NSString *local = [NSTemporaryDirectory() stringByAppendingPathComponent:@"restore.walegacy"];
  [[NSFileManager defaultManager] removeItemAtPath:local error:NULL];
  BOOL copied = [[NSFileManager defaultManager] copyItemAtURL:url toURL:[NSURL fileURLWithPath:local] error:NULL];
  if (scoped) [url stopAccessingSecurityScopedResource];
  if (!copied) { [WAUI alert:WAT(@"This is not a WALegacy backup.")]; return; }
  NSFileHandle *h = [NSFileHandle fileHandleForReadingAtPath:local];
  NSData *head = [h readDataOfLength:12];
  NSDictionary *b = nil;
  if ([head isEqualToData:[@"WALEGACYBK2\n" dataUsingEncoding:NSUTF8StringEncoding]]) {
    NSData *nl = [h readDataOfLength:4]; uint32_t n = 0; if ([nl length] == 4) { memcpy(&n, [nl bytes], 4); n = CFSwapInt32LittleToHost(n); }
    NSString *nm = n < 4096 ? [[NSString alloc] initWithData:[h readDataOfLength:n] encoding:NSUTF8StringEncoding] : nil;
    NSData *ll = [h readDataOfLength:8]; uint64_t len = 0; if ([ll length] == 8) { memcpy(&len, [ll bytes], 8); len = CFSwapInt64LittleToHost(len); }
    if ([nm isEqualToString:@"__meta.plist"] && len < 64 * 1024 * 1024) b = [NSPropertyListSerialization propertyListWithData:[h readDataOfLength:(NSUInteger)len] options:NSPropertyListImmutable format:NULL error:NULL];
  } else {
    [h seekToFileOffset:0];
    b = [NSPropertyListSerialization propertyListWithData:[h readDataToEndOfFile] options:NSPropertyListImmutable format:NULL error:NULL];   // older backups (chats only)
  }
  [h closeFile];
  if (![b isKindOfClass:[NSDictionary class]] || ![[b objectForKey:@"magic"] isEqual:kBackupMagic]) { [[NSFileManager defaultManager] removeItemAtPath:local error:NULL]; [WAUI alert:WAT(@"This is not a WALegacy backup.")]; return; }
  NSDateFormatter *f = [[NSDateFormatter alloc] init]; f.dateStyle = NSDateFormatterMediumStyle; f.timeStyle = NSDateFormatterShortStyle;
  NSString *when = [[b objectForKey:@"date"] isKindOfClass:[NSDate class]] ? [f stringFromDate:[b objectForKey:@"date"]] : @"?";
  NSUInteger cnt = [[b objectForKey:@"files"] isKindOfClass:[NSDictionary class]] ? [[b objectForKey:@"files"] count] : [[b objectForKey:@"count"] unsignedIntegerValue];
  UIAlertController *a = [UIAlertController alertControllerWithTitle:WAT(@"Restore backup")
    message:[NSString stringWithFormat:WAT(@"Backup from %@ (%lu files). It replaces the chats and the login on this iPhone. The app closes afterwards: open it again."), when, (unsigned long)cnt]
    preferredStyle:UIAlertControllerStyleAlert];
  [a addAction:[UIAlertAction actionWithTitle:WAT(@"Cancel") style:UIAlertActionStyleCancel handler:^(UIAlertAction *x) { [[NSFileManager defaultManager] removeItemAtPath:local error:NULL]; }]];
  [a addAction:[UIAlertAction actionWithTitle:WAT(@"Restore") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) { [self apply:b fromFile:local]; }]];
  UIViewController *hv = sHost ? sHost : [UIApplication sharedApplication].keyWindow.rootViewController;
  while (hv.presentedViewController) hv = hv.presentedViewController;
  [hv presentViewController:a animated:YES completion:nil];
}

// Writes every file of a v2 backup into Documents, a chunk at a time.
+ (NSUInteger)unpack:(NSString *)file into:(NSString *)docs {
  NSFileManager *fm = [NSFileManager defaultManager]; NSUInteger ok = 0;
  NSFileHandle *h = [NSFileHandle fileHandleForReadingAtPath:file]; [h readDataOfLength:12];
  while (1) {
    @autoreleasepool {
      NSData *nl = [h readDataOfLength:4]; if ([nl length] < 4) break;
      uint32_t n; memcpy(&n, [nl bytes], 4); n = CFSwapInt32LittleToHost(n); if (n == 0 || n > 4096) break;
      NSString *rel = [[NSString alloc] initWithData:[h readDataOfLength:n] encoding:NSUTF8StringEncoding];
      NSData *ll = [h readDataOfLength:8]; if ([ll length] < 8) break;
      uint64_t len; memcpy(&len, [ll bytes], 8); len = CFSwapInt64LittleToHost(len);
      BOOL safe = [rel length] && ![rel isEqualToString:@"__meta.plist"] && [rel rangeOfString:@".."].location == NSNotFound && ![rel hasPrefix:@"/"];   // only inside Documents
      NSFileHandle *out = nil; NSString *p = nil;
      if (safe) { p = [docs stringByAppendingPathComponent:rel]; [fm createDirectoryAtPath:[p stringByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil error:NULL];
        [fm createFileAtPath:p contents:nil attributes:nil]; out = [NSFileHandle fileHandleForWritingAtPath:p]; }
      unsigned long long done = 0;
      while (done < len) { @autoreleasepool { NSData *c = [h readDataOfLength:(NSUInteger)MIN(1024ULL * 1024ULL, len - done)]; if (![c length]) break; if (out) WAWriteAll(out, c); done += [c length]; } }
      [out closeFile];
      if (out && done == len) ok++;
      if (done < len) break;
    }
  }
  [h closeFile];
  return ok;
}

// Restoring is done in two steps so that nothing running now (a pending save of the chats, the encryption store)
// can write over it: the files go into a staging folder, the app closes, and on the next start they are moved
// into place before anything else is loaded.
+ (NSString *)stagingDir { return [[self docs] stringByAppendingPathComponent:@".restore-pending"]; }
+ (void)apply:(NSDictionary *)b fromFile:(NSString *)file {
  [WAPairing setLive:nil];
  NSFileManager *fm = [NSFileManager defaultManager]; NSString *stage = [self stagingDir];
  [fm removeItemAtPath:stage error:NULL]; [fm createDirectoryAtPath:stage withIntermediateDirectories:YES attributes:nil error:NULL];
  NSDictionary *files = [[b objectForKey:@"files"] isKindOfClass:[NSDictionary class]] ? [b objectForKey:@"files"] : nil; NSUInteger ok = 0;
  if (!files) ok = [self unpack:file into:stage];
  [fm removeItemAtPath:file error:NULL];
  for (NSString *rel in files) {
    if ([rel rangeOfString:@".."].location != NSNotFound || [rel hasPrefix:@"/"]) continue;      // only inside Documents
    NSData *fd = [files objectForKey:rel]; if (![fd isKindOfClass:[NSData class]]) continue;
    NSString *p = [stage stringByAppendingPathComponent:rel];
    [fm createDirectoryAtPath:[p stringByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil error:NULL];
    if ([fd writeToFile:p atomically:YES]) ok++;
  }
  NSMutableDictionary *meta = [NSMutableDictionary dictionary];
  for (NSString *k in [NSArray arrayWithObjects:@"defaults", @"creds", @"store", nil]) if ([b objectForKey:k]) [meta setObject:[b objectForKey:k] forKey:k];
  [meta writeToFile:[stage stringByAppendingPathComponent:@"__meta.plist"] atomically:YES];
  UIAlertController *a = [UIAlertController alertControllerWithTitle:WAT(@"Backup restored") message:[NSString stringWithFormat:WAT(@"%lu files ready. The app closes now: open it again and your chats are back."), (unsigned long)ok] preferredStyle:UIAlertControllerStyleAlert];
  [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { exit(0); }]];
  UIViewController *h = [UIApplication sharedApplication].keyWindow.rootViewController;
  while (h.presentedViewController) h = h.presentedViewController;
  [h presentViewController:a animated:YES completion:nil];
}

+ (void)finishPendingRestore {
  NSFileManager *fm = [NSFileManager defaultManager]; NSString *stage = [self stagingDir], *docs = [self docs];
  BOOL dir = NO; if (![fm fileExistsAtPath:stage isDirectory:&dir] || !dir) return;
  NSDictionary *meta = [NSDictionary dictionaryWithContentsOfFile:[stage stringByAppendingPathComponent:@"__meta.plist"]];
  // the old state goes away first, so nothing of it mixes with the backup
  for (NSString *f in [fm contentsOfDirectoryAtPath:docs error:NULL]) {
    if ([f isEqualToString:@".restore-pending"] || [f isEqualToString:@"Emoji"] || [[f pathExtension] isEqualToString:@"log"]) continue;
    if ([f hasPrefix:@"walegacy_"] || [f hasSuffix:@".plist"] || [f hasSuffix:@".bak"]) [fm removeItemAtPath:[docs stringByAppendingPathComponent:f] error:NULL];
  }
  NSDirectoryEnumerator *en = [fm enumeratorAtPath:stage]; NSString *rel; NSUInteger n = 0;
  while ((rel = [en nextObject])) {
    if ([rel isEqualToString:@"__meta.plist"] || [[en fileAttributes] objectForKey:NSFileType] != NSFileTypeRegular) continue;
    NSString *dst = [docs stringByAppendingPathComponent:rel];
    [fm createDirectoryAtPath:[dst stringByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil error:NULL];
    [fm removeItemAtPath:dst error:NULL];
    if ([fm moveItemAtPath:[stage stringByAppendingPathComponent:rel] toPath:dst error:NULL]) n++;
  }
  NSDictionary *defs = [meta objectForKey:@"defaults"];
  if ([defs isKindOfClass:[NSDictionary class]]) { [[NSUserDefaults standardUserDefaults] setPersistentDomain:defs forName:[[NSBundle mainBundle] bundleIdentifier]]; [[NSUserDefaults standardUserDefaults] synchronize]; }
  NSData *creds = [meta objectForKey:@"creds"], *store = [meta objectForKey:@"store"];
  if ([creds isKindOfClass:[NSData class]]) [WAKeychain setData:creds account:@"creds" service:@"WALegacy.md" error:NULL];
  if ([store isKindOfClass:[NSData class]]) [WAKeychain setData:store account:@"signal" service:@"WALegacy.store" error:NULL];
  [fm removeItemAtPath:stage error:NULL];
  NSLog(@"WALegacy: backup restored, %lu files", (unsigned long)n);
}
@end
