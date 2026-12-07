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

// Everything in Documents except what can be fetched again (media, emoji pictures, downloads) and the logs.
+ (NSDictionary *)collectFiles {
  NSString *docs = [self docs];
  NSArray *skipDirs = [NSArray arrayWithObjects:@"Media", @"Emoji", @"WALegacy Downloads", @"Inbox", @"tmp", nil];
  NSMutableDictionary *out = [NSMutableDictionary dictionary];
  NSDirectoryEnumerator *en = [[NSFileManager defaultManager] enumeratorAtPath:docs];
  NSString *rel;
  while ((rel = [en nextObject])) {
    NSString *top = [[rel pathComponents] firstObject];
    if ([skipDirs containsObject:top]) { if ([[en fileAttributes] objectForKey:NSFileType] == NSFileTypeDirectory) [en skipDescendants]; continue; }
    if ([[en fileAttributes] objectForKey:NSFileType] != NSFileTypeRegular) continue;
    NSString *ext = [[rel pathExtension] lowercaseString];
    if ([ext isEqualToString:@"log"] || [ext isEqualToString:@"walegacy"] || [ext isEqualToString:@"mp4"] || [ext isEqualToString:@"mov"] || [ext isEqualToString:@"wav"]) continue;
    if ([[[en fileAttributes] objectForKey:NSFileSize] unsignedLongLongValue] > 8 * 1024 * 1024) continue;
    NSData *d = [NSData dataWithContentsOfFile:[docs stringByAppendingPathComponent:rel]];
    if (d) [out setObject:d forKey:rel];
  }
  return out;
}

+ (void)exportFrom:(UIViewController *)vc {
  UIAlertController *a = [UIAlertController alertControllerWithTitle:WAT(@"Export backup")
    message:WAT(@"The backup holds your chats and your WhatsApp login. Anyone who has this file can read your messages: keep it only where you alone have access (e.g. Files on this iPhone or your iCloud Drive).")
    preferredStyle:UIAlertControllerStyleAlert];
  [a addAction:[UIAlertAction actionWithTitle:WAT(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
  [a addAction:[UIAlertAction actionWithTitle:WAT(@"Export") style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [self doExportFrom:vc]; }]];
  [vc presentViewController:a animated:YES completion:nil];
}

+ (void)doExportFrom:(UIViewController *)vc {
  [[WAStore shared] saveNow];
  [WASignal flushKeychainCopy];
  dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
    NSMutableDictionary *b = [NSMutableDictionary dictionary];
    [b setObject:kBackupMagic forKey:@"magic"]; [b setObject:[NSNumber numberWithInt:1] forKey:@"version"]; [b setObject:[NSDate date] forKey:@"date"];
    [b setObject:[self collectFiles] forKey:@"files"];
    NSDictionary *defs = [[NSUserDefaults standardUserDefaults] persistentDomainForName:[[NSBundle mainBundle] bundleIdentifier]];
    if (defs && [NSPropertyListSerialization propertyList:defs isValidForFormat:NSPropertyListBinaryFormat_v1_0]) [b setObject:defs forKey:@"defaults"];
    NSData *creds = [WAKeychain dataForAccount:@"creds" service:@"WALegacy.md" error:NULL];
    NSData *store = [WAKeychain dataForAccount:@"signal" service:@"WALegacy.store" error:NULL];
    if (creds) [b setObject:creds forKey:@"creds"];
    if (store) [b setObject:store forKey:@"store"];
    NSError *e = nil;
    NSData *pl = [NSPropertyListSerialization dataWithPropertyList:b format:NSPropertyListBinaryFormat_v1_0 options:0 error:&e];
    NSDateFormatter *f = [[NSDateFormatter alloc] init]; f.dateFormat = @"yyyy-MM-dd HH.mm";
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"WALegacy Backup %@.walegacy", [f stringFromDate:[NSDate date]]]];
    BOOL ok = pl && [pl writeToFile:path options:NSDataWritingAtomic error:&e];
    dispatch_async(dispatch_get_main_queue(), ^{
      if (!ok) { [WAUI alert:[NSString stringWithFormat:@"%@ (%@)", WAT(@"The backup could not be written."), [e localizedDescription]]]; return; }
      // the share sheet: Save to Files, Notes, AirDrop, Mail...
      UIActivityViewController *av = [[UIActivityViewController alloc] initWithActivityItems:[NSArray arrayWithObject:[NSURL fileURLWithPath:path]] applicationActivities:nil];
      av.completionWithItemsHandler = ^(UIActivityType t, BOOL done, NSArray *items, NSError *err) { [[NSFileManager defaultManager] removeItemAtPath:path error:NULL]; };
      if (av.popoverPresentationController) { av.popoverPresentationController.sourceView = vc.view; av.popoverPresentationController.sourceRect = CGRectMake(vc.view.bounds.size.width / 2, vc.view.bounds.size.height / 2, 1, 1); }
      [vc presentViewController:av animated:YES completion:nil];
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
  BOOL scoped = [url startAccessingSecurityScopedResource];
  NSData *d = [NSData dataWithContentsOfURL:url];
  if (scoped) [url stopAccessingSecurityScopedResource];
  NSDictionary *b = d ? [NSPropertyListSerialization propertyListWithData:d options:NSPropertyListImmutable format:NULL error:NULL] : nil;
  if (![b isKindOfClass:[NSDictionary class]] || ![[b objectForKey:@"magic"] isEqual:kBackupMagic] || ![[b objectForKey:@"files"] isKindOfClass:[NSDictionary class]]) {
    [WAUI alert:WAT(@"This is not a WALegacy backup.")]; return;
  }
  NSDateFormatter *f = [[NSDateFormatter alloc] init]; f.dateStyle = NSDateFormatterMediumStyle; f.timeStyle = NSDateFormatterShortStyle;
  NSString *when = [[b objectForKey:@"date"] isKindOfClass:[NSDate class]] ? [f stringFromDate:[b objectForKey:@"date"]] : @"?";
  UIAlertController *a = [UIAlertController alertControllerWithTitle:WAT(@"Restore backup")
    message:[NSString stringWithFormat:WAT(@"Backup from %@ (%lu files). It replaces the chats and the login on this iPhone. The app closes afterwards: open it again."), when, (unsigned long)[[b objectForKey:@"files"] count]]
    preferredStyle:UIAlertControllerStyleAlert];
  [a addAction:[UIAlertAction actionWithTitle:WAT(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
  [a addAction:[UIAlertAction actionWithTitle:WAT(@"Restore") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) { [self apply:b]; }]];
  UIViewController *h = sHost ? sHost : [UIApplication sharedApplication].keyWindow.rootViewController;
  while (h.presentedViewController) h = h.presentedViewController;
  [h presentViewController:a animated:YES completion:nil];
}

+ (void)apply:(NSDictionary *)b {
  [WAPairing setLive:nil];                                                          // nothing may write the old state over the restored one
  NSString *docs = [self docs]; NSFileManager *fm = [NSFileManager defaultManager];
  NSDictionary *files = [b objectForKey:@"files"]; NSUInteger ok = 0;
  for (NSString *rel in files) {
    if ([rel rangeOfString:@".."].location != NSNotFound || [rel hasPrefix:@"/"]) continue;      // only inside Documents
    NSData *fd = [files objectForKey:rel]; if (![fd isKindOfClass:[NSData class]]) continue;
    NSString *p = [docs stringByAppendingPathComponent:rel];
    [fm createDirectoryAtPath:[p stringByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil error:NULL];
    if ([fd writeToFile:p atomically:YES]) ok++;
  }
  NSDictionary *defs = [b objectForKey:@"defaults"];
  if ([defs isKindOfClass:[NSDictionary class]]) { [[NSUserDefaults standardUserDefaults] setPersistentDomain:defs forName:[[NSBundle mainBundle] bundleIdentifier]]; [[NSUserDefaults standardUserDefaults] synchronize]; }
  NSData *creds = [b objectForKey:@"creds"], *store = [b objectForKey:@"store"];
  if ([creds isKindOfClass:[NSData class]]) [WAKeychain setData:creds account:@"creds" service:@"WALegacy.md" error:NULL];
  if ([store isKindOfClass:[NSData class]]) [WAKeychain setData:store account:@"signal" service:@"WALegacy.store" error:NULL];
  UIAlertController *a = [UIAlertController alertControllerWithTitle:WAT(@"Backup restored") message:[NSString stringWithFormat:WAT(@"%lu files restored. The app closes now: open it again."), (unsigned long)ok] preferredStyle:UIAlertControllerStyleAlert];
  [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { exit(0); }]];
  UIViewController *h = [UIApplication sharedApplication].keyWindow.rootViewController;
  while (h.presentedViewController) h = h.presentedViewController;
  [h presentViewController:a animated:YES completion:nil];
}
@end
