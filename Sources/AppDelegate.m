#import "AppDelegate.h"
#import "WASignal.h"
#import "WABackup.h"
#import "MediaViewControllers.h"
#import "WAUI.h"
#import "ListViewControllers.h"
#import "SettingsViewControllers.h"
#import "ChatViewController.h"
#import "ExtraViewControllers.h"
#import "QRPairingViewController.h"
#import "WAReachability.h"
#import "WAPairing.h"
#import "WAKeepAlive.h"
#import <AVFoundation/AVFoundation.h>

// Writes the last uncaught exception to Documents/last_crash.txt so a crash can be diagnosed from the device.
void WAStartLog(const char *text);

static void WAHandleException(NSException *e) {
  WAStartLog([[NSString stringWithFormat:@"EXCEPTION %@: %@\n%@", [e name], [e reason], [[e callStackSymbols] componentsJoinedByString:@"\n"]] UTF8String]);
  NSString *dir = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) objectAtIndex:0];
  NSMutableString *frames = [NSMutableString string]; int fc = 0;
  for (NSString *ln in [e callStackSymbols]) if ([ln rangeOfString:@"WALegacy"].location != NSNotFound && fc++ < 8) [frames appendFormat:@"%@\n", [ln length] > 70 ? [ln substringFromIndex:[ln length] - 70] : ln];
  NSString *txt = [NSString stringWithFormat:@"%@: %@\n%@\n", [e name], [e reason], frames];
  [txt writeToFile:[dir stringByAppendingPathComponent:@"last_crash.txt"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
}

#include <execinfo.h>
#include <signal.h>
#include <fcntl.h>
#include <unistd.h>
static char sCrashPath[1024];
static void WAHandleSignal(int sig) {
  int fd = open(sCrashPath, O_WRONLY | O_CREAT | O_APPEND, 0644);
  if (fd >= 0) {
    char hdr[64]; int n = snprintf(hdr, sizeof hdr, "SIGNAL %d\n", sig); write(fd, hdr, n);
    void *bt[40]; int cnt = backtrace(bt, 40); backtrace_symbols_fd(bt, cnt, fd); close(fd);
  }
  signal(sig, SIG_DFL); raise(sig);
}

// iPad master/detail container (replaces UISplitViewController): chat list on the left, chat on the right; the list can slide away to show the chat full screen.
@implementation WASplitContainer
- (id)initWithMaster:(UIViewController *)m detail:(UIViewController *)d { self = [super init]; if (self) { _master = m; _detail = d; } return self; }
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = [UIColor blackColor]; self.view.clipsToBounds = YES;
  [self addChildViewController:_master]; [self.view addSubview:_master.view]; [_master didMoveToParentViewController:self];
  [self addChildViewController:_detail]; [self.view addSubview:_detail.view]; [_detail didMoveToParentViewController:self];
  _master.view.autoresizingMask = UIViewAutoresizingNone; _detail.view.autoresizingMask = UIViewAutoresizingNone;
  [self layoutPanes];
}
- (void)layoutPanes {
  CGRect b = self.view.bounds; CGFloat mw = 320;
  if (_full) { _master.view.frame = CGRectMake(-mw, 0, mw, b.size.height); _detail.view.frame = b; }
  else { _master.view.frame = CGRectMake(0, 0, mw, b.size.height); _detail.view.frame = CGRectMake(mw + 1, 0, b.size.width - mw - 1, b.size.height); }
}
- (void)viewWillLayoutSubviews { [super viewWillLayoutSubviews]; [self layoutPanes]; }
- (void)setFull:(BOOL)f animated:(BOOL)anim {
  _full = f;
  if (!anim) { [self layoutPanes]; return; }
  [UIView animateWithDuration:0.35 delay:0 options:UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionBeginFromCurrentState animations:^{ [self layoutPanes]; } completion:nil];
}
- (BOOL)shouldAutorotate { return YES; }
- (NSUInteger)supportedInterfaceOrientations { return UIInterfaceOrientationMaskAll; }
- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)o { return YES; }
@end

// ---- update check ----------------------------------------------------------------------------------------------
// Keep kWAAppBuild equal to the "build #NN" marker in WAPairing.m. docs/version.json on the project site announces the newest build.
static const int kWAAppBuild = 106;
static NSString *const kWAUpdateJSON = @"https://andygeeked.github.io/WALegacy/version.json";
static NSString *sWAUpdateURL;
void WACheckForUpdate(BOOL force) {
  NSUserDefaults *u = [NSUserDefaults standardUserDefaults]; NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
  if (!force && now - [u doubleForKey:@"wa_updchk"] < 6 * 3600) return;
  [u setDouble:now forKey:@"wa_updchk"];
  dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
    NSString *us = [NSString stringWithFormat:@"%@?t=%d", kWAUpdateJSON, (int)now];
    NSMutableURLRequest *rq = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:us] cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:12];
    NSData *d = [NSURLConnection sendSynchronousRequest:rq returningResponse:nil error:nil];
    if (![d length]) return;
    id j = [NSJSONSerialization JSONObjectWithData:d options:0 error:nil];
    if (![j isKindOfClass:[NSDictionary class]]) return;
    int rev = [[j objectForKey:@"waRev"] intValue]; if (rev > 0) WASetRevision(rev);
    int b = [[j objectForKey:@"build"] intValue];
    NSString *ver = [[j objectForKey:@"version"] description], *url = [[j objectForKey:@"url"] description];
    if (![url hasPrefix:@"http"]) url = nil;
    (void)ver; (void)b;
    if (NO) {                                                                          // no update prompts any more: only the WhatsApp Web revision is taken over
      [u setInteger:b forKey:@"wa_updseen"];
      dispatch_async(dispatch_get_main_queue(), ^{
        sWAUpdateURL = url;
        NSString *msg = [NSString stringWithFormat:WAT(@"\u00c8 disponibile una nuova versione di WALegacy (%@, build %d). Aggiornala per continuare a usare WhatsApp senza problemi."), [ver length] ? ver : @"", b];
        UIAlertView *av = [[UIAlertView alloc] initWithTitle:WAT(@"Aggiornamento disponibile") message:msg delegate:(id)[UIApplication sharedApplication].delegate cancelButtonTitle:WAT(@"Pi\u00f9 tardi") otherButtonTitles:([url length] ? WAT(@"Aggiorna") : nil), nil];
        av.tag = 9302; [av show];
      });
    }
  });
}

// Keeps the floating tab capsule in place whenever UIKit lays the tab bar out again.
// The system tab bar stays (it hides when a chat is pushed, sets the lists' bottom inset) but draws nothing:
// WhatsApp's floating capsule is our own view on top of it.
@interface WATabBarController : UITabBarController
@property (strong, nonatomic) NSArray *waTitles, *waIcons;
@end
@implementation WATabBarController { WAFloatTabBar *_bar; }
- (void)viewDidLayoutSubviews {
  [super viewDidLayoutSubviews];
  if (!_bar && [self.waTitles count]) _bar = [[WAFloatTabBar alloc] initWithController:self titles:self.waTitles icons:self.waIcons];
  if (!_bar) return;
  if (_bar.superview != self.tabBar) { [self.tabBar addSubview:_bar]; [self updateAvatar]; [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(updateAvatar) name:WAStoreChanged object:nil]; }
  [_bar layoutInTabBar];
  { UINavigationController *nv = (UINavigationController *)self.selectedViewController;     // safety: tabs visible again on any list screen
    if ([nv isKindOfClass:[UINavigationController class]] && !nv.topViewController.hidesBottomBarWhenPushed && !nv.transitionCoordinator && _bar.alpha < 1) _bar.alpha = 1; }
}
// The "You" tab shows your own picture (or your initials).
- (void)updateAvatar {
  UIImage *img = [WASettings profilePhoto];
  if (!img) img = [WAStore personPhotoForPhone:[WASettings string:@"wa_myphone" def:@""]];
  NSString *nm = [WASettings string:@"wa_myname" def:@"?"];
  [_bar setAvatar:img ? [WAUI scaled:img max:90] : [WAUI avatarForName:nm size:27]];
}
- (void)setSelectedIndex:(NSUInteger)i { [super setSelectedIndex:i]; [_bar refresh]; }
- (void)setSelectedViewController:(UIViewController *)v { [super setSelectedViewController:v]; [_bar refresh]; }
@end

@implementation AppDelegate {
  WANetKind _lastNet;
  UIAlertView *_netAlert;
}

// Wi-Fi lost / restored / switched to cellular: tell the user (dismissing any older network alert first).
- (void)netChanged:(NSNotification *)n {
  WANetKind now = [WAReachability shared].kind, was = _lastNet;
  if (now == was) return;
  _lastNet = now;
  NSString *title = nil, *msg = nil;
  if (now == WANetNone) {
    title = WAT(@"Sei offline");
    msg = (was == WANetWiFi) ? WAT(@"Connessione Wi-Fi persa. I messaggi verranno inviati appena torni online.") : WAT(@"Connessione persa. I messaggi verranno inviati appena torni online.");
  } else if (was == WANetNone) {
    title = WAT(@"Sei di nuovo online");
    msg = (now == WANetWiFi) ? WAT(@"Connessione Wi-Fi ripristinata.") : WAT(@"Connessione ripristinata tramite dati cellulare.");
  } else {
    title = WAT(@"Rete cambiata");
    msg = (now == WANetWiFi) ? WAT(@"Ora usi il Wi-Fi.") : WAT(@"Wi-Fi non disponibile: ora usi i dati cellulare.");
  }
  (void)title; (void)msg;
  if (now != WANetNone) [[WAPairing live] resyncNow];          // network back or changed: reconnect quietly (no pop-up any more), the server then delivers what we missed
}

- (BOOL)application:(UIApplication *)a didFinishLaunchingWithOptions:(NSDictionary *)o {
  WATidyDocuments();                                                                 // loose rx_/status_/tx_/vid_/vn_/wp_ files into their folders, before the chats load
  [WAPairing appBecameActive:(a.applicationState != UIApplicationStateBackground)];   // started in the background by iOS: log in as "unavailable"
  WAStartLog("didFinishLaunching: start");
  [WABackup finishPendingRestore];                                                // a backup chosen last time goes in before chats and keys load
  // A reinstall keeps the login in the Keychain but loses the encryption sessions and the chats with the app's files:
  // such a login can neither read new messages nor get the history again. It is dropped, so linking anew (QR) brings both.
  {
    NSString *docs = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) objectAtIndex:0];
    BOOL noSignal = ![[NSFileManager defaultManager] fileExistsAtPath:[docs stringByAppendingPathComponent:@"walegacy_signal.plist"]];
    BOOL noChats = ![[NSFileManager defaultManager] fileExistsAtPath:[docs stringByAppendingPathComponent:@"walegacy_chats.plist"]];
    if (noSignal && noChats && [WAPairing hasStoredLogin] && ![WASignal hasKeychainCopy]) { WAStartLog("reinstall: old login dropped, link again"); [WAPairing clearStoredLogin]; }
  }
  NSSetUncaughtExceptionHandler(&WAHandleException);
  {
    NSString *dir = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) objectAtIndex:0];
    NSString *cp = [dir stringByAppendingPathComponent:@"last_crash.txt"];
    strlcpy(sCrashPath, [cp fileSystemRepresentation], sizeof sCrashPath);
    int sigs[5] = {SIGSEGV, SIGBUS, SIGABRT, SIGILL, SIGFPE}, si; for (si = 0; si < 5; si++) signal(sigs[si], WAHandleSignal);
    NSString *prev = [NSString stringWithContentsOfFile:cp encoding:NSUTF8StringEncoding error:NULL];
    if ([prev length]) {                                              // show the previous crash so it can be reported
      [[NSFileManager defaultManager] removeItemAtPath:cp error:NULL];
      [[NSUserDefaults standardUserDefaults] setObject:prev forKey:@"wa_lastcrash"]; [[NSUserDefaults standardUserDefaults] synchronize];
      dispatch_async(dispatch_get_main_queue(), ^{
        UIAlertView *av = [[UIAlertView alloc] initWithTitle:WAT(@"L\u2019app si \u00e8 chiusa inaspettatamente") message:WAT(@"Vuoi copiare il report del crash negli appunti? Poi puoi incollarlo e mandarmelo.") delegate:(id)self cancelButtonTitle:WAT(@"No, grazie") otherButtonTitles:WAT(@"Copia negli appunti"), nil];
        av.tag = 9191; [av show];
      });
    }
  }
  WAStartLog("didFinishLaunching: audio session");
  [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryPlayback error:nil];
  if ([a respondsToSelector:@selector(registerUserNotificationSettings:)]) {          // iOS 8+: notifications (messages, calls) need this permission
    UIUserNotificationSettings *uns = [UIUserNotificationSettings settingsForTypes:(UIUserNotificationTypeAlert | UIUserNotificationTypeBadge | UIUserNotificationTypeSound) categories:nil];
    [a registerUserNotificationSettings:uns];
  }
  WAStartLog("didFinishLaunching: classic look");
  WAInstallClassicLook();
  UIColor *tint = [WAUI navTint];
  [[UINavigationBar appearance] setTintColor:tint];
  [[UIToolbar appearance] setTintColor:tint];
  [[UISearchBar appearance] setTintColor:tint];

  WAStartLog("didFinishLaunching: window");
  self.window = [[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];

  UINavigationController *(^mk)(UIViewController *, NSString *, NSString *) = ^UINavigationController *(UIViewController *vc, NSString *t, NSString *icon) {
    UINavigationController *n = [[UINavigationController alloc] initWithRootViewController:vc];
    n.tabBarItem = [[UITabBarItem alloc] initWithTitle:nil image:nil tag:0];       // invisible: the floating bar draws the tabs
    if (@available(iOS 11.0, *)) {                                                 // every tab: the big title, like Messages
      n.navigationBar.prefersLargeTitles = YES;
      vc.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeAlways;
      if (!vc.title) vc.title = t;
      vc.navigationItem.titleView = nil;                                           // the big title shows the title itself
    }
    return n;
  };
  // 4 tabs as in WhatsApp: Updates, Calls, Chats, Settings (search sits beside them); the app opens on Chats.
  self.tabs = [[WATabBarController alloc] init];
  ((WATabBarController *)self.tabs).waTitles = [NSArray arrayWithObjects:WAT(@"Updates"), WAT(@"Calls"), WAT(@"Chats"), WAT(@"You"), nil];
  ((WATabBarController *)self.tabs).waIcons = [NSArray arrayWithObjects:@"tab_updates", @"tab_calls", @"tab_chats", @"@avatar", nil];
  self.tabs.viewControllers = [NSArray arrayWithObjects:
    mk([[StatusStoriesViewController alloc] init], WAT(@"Updates"), @"tab_updates"),
    mk([[CallsViewController alloc] init], WAT(@"Calls"), @"tab_calls"),
    mk([[ChatsViewController alloc] init], WAT(@"Chats"), @"tab_chats"),
    mk([[SettingsViewController alloc] init], WAT(@"You"), @"tab_settings"), nil];   // "You": profile card + settings
  self.tabs.selectedIndex = 2;
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(tabSearch) name:@"WATabSearch" object:nil];

  WAStartLog("didFinishLaunching: tabs made");
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(incomingCall:) name:@"WAIncomingCall" object:nil];
  [[WAReachability shared] start];
  WAStartLog("didFinishLaunching: reachability");
  [WAContacts load:^(NSArray *c) { [[WAStore shared] refreshNames]; }];                 // address-book names for number chats
  WAStartLog("didFinishLaunching: contacts asked");
  [WAPairing logLoginState];
  if ([WAPairing hasStoredLogin] && ![WAPairing live]) { WAPairing *lp = [[WAPairing alloc] init]; [WAPairing setLive:lp]; [lp start]; }
  _lastNet = [WAReachability shared].kind;
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(netChanged:) name:WAReachabilityChanged object:nil];
  UIViewController *root = self.tabs;
  if (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) {
    UIViewController *empty = [[UIViewController alloc] init];
    empty.view.backgroundColor = [WAUI chatWallpaper];
    self.detailNav = [[UINavigationController alloc] initWithRootViewController:empty];
    self.split = [[WASplitContainer alloc] initWithMaster:self.tabs detail:self.detailNav];
    root = self.split;
  }
  WAStartLog("didFinishLaunching: root");
  self.window.rootViewController = root;
  [self.window makeKeyAndVisible];
  WAStartLog("didFinishLaunching: visible");

  // Started in the background by the WALegacy Background Service: never start a new pairing there (the keychain may not be readable yet).
  if (a.applicationState != UIApplicationStateBackground) [self presentPairingIfNeeded];
  WAStartLog("didFinishLaunching: done");
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ WAMoveMediaIntoChatFolders(); });   // once: old Received/Sent folders into one folder per chat
  return YES;
}
- (void)presentPairingIfNeeded {
  if ([WAConnection shared].paired) return;
  UIViewController *root = self.window.rootViewController;
  if (!root || root.presentedViewController) return;
  QRPairingViewController *p = [[QRPairingViewController alloc] init];
  p.modalPresentationStyle = UIModalPresentationFullScreen;
  [root presentViewController:p animated:NO completion:nil];
}

- (void)applicationWillResignActive:(UIApplication *)app { [[WAStore shared] saveNow]; }
- (void)applicationDidEnterBackground:(UIApplication *)app {
  [[WAStore shared] saveNow];
  [WASignal flushKeychainCopy];
  // Keep the connection alive: (1) silent audio keeps the app running for hours (Settings > Chats > "Resta attiva in background");
  // (2) in any case ask iOS to wake the app every 10 minutes (VoIP keep-alive), so it reconnects and fetches what is waiting.
  [[WAStore shared] trimMemory];
  [WAPairing appBecameActive:NO];                                                    // tell WhatsApp we are not looking any more (like closing the tab)
  [WAKeepAlive start];
  __block UIBackgroundTaskIdentifier bg = [app beginBackgroundTaskWithExpirationHandler:^{ [app endBackgroundTask:bg]; bg = UIBackgroundTaskInvalid; }];
  [self armKeepAlive];
}
- (void)armKeepAlive {
  UIApplication *app = [UIApplication sharedApplication];
  [app setKeepAliveTimeout:600 handler:^{
    __block UIBackgroundTaskIdentifier t = [app beginBackgroundTaskWithExpirationHandler:^{ [[WAStore shared] saveNow]; [app endBackgroundTask:t]; t = UIBackgroundTaskInvalid; }];
    [WAPairing appendLog:@"background: woken by iOS, checking for messages"];
    [[WAPairing live] kick];
    [self armKeepAlive];                                                   // the handler must be installed again each time on newer iOS
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(40 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [[WAStore shared] saveNow]; if (t != UIBackgroundTaskInvalid) { [app endBackgroundTask:t]; t = UIBackgroundTaskInvalid; } });
  }];
}
- (void)applicationWillTerminate:(UIApplication *)app { [[WAStore shared] saveNow]; }
- (void)applicationDidReceiveMemoryWarning:(UIApplication *)app {
  WAStartLog("memory warning");                                                   // in startup.log too: if iOS kills the app for memory, this is the last trace
  [WAPairing appendLog:@"memory warning: saving the chats"]; [[WAStore shared] saveNow]; [[WAStore shared] trimMemory];
  [[NSURLCache sharedURLCache] removeAllCachedResponses];
}

- (void)toggleFullScreenChat {
  if (!self.split) return;
  self.fullChat = !self.fullChat;
  [(WASplitContainer *)self.split setFull:self.fullChat animated:YES];
}

- (void)showEmptyDetail {
  if (!self.split) return;
  UIViewController *empty = [[UIViewController alloc] init];
  empty.view.backgroundColor = [WAUI chatWallpaper];
  [self.detailNav setViewControllers:[NSArray arrayWithObject:empty] animated:NO];
}

- (NSUInteger)chatsTabIndex {
  NSUInteger i = 0;
  for (UINavigationController *n in self.tabs.viewControllers) {
    if ([n isKindOfClass:[UINavigationController class]] && [[n.viewControllers firstObject] isKindOfClass:[ChatsViewController class]]) return i;
    i++;
  }
  return 0;
}
// The round search button: go to the Chats list and search there.
- (void)tabSearch {
  NSUInteger ci = [self chatsTabIndex];
  if (ci >= [self.tabs.viewControllers count]) return;
  UINavigationController *n = [self.tabs.viewControllers objectAtIndex:ci];
  self.tabs.selectedIndex = ci;
  if ([n isKindOfClass:[UINavigationController class]]) [n popToRootViewControllerAnimated:NO];
  dispatch_async(dispatch_get_main_queue(), ^{ [[NSNotificationCenter defaultCenter] postNotificationName:@"WAFocusChatSearch" object:nil]; });
}

// Opens a chat on top of the current screen (so Back returns to where you were, e.g. the group info).
- (void)pushChat:(WAChat *)chat {
  if (!chat) return;
  if (self.split) { [self openChat:chat]; return; }
  UINavigationController *n = [self.tabs.viewControllers count] ? [self.tabs.viewControllers objectAtIndex:[self chatsTabIndex]] : nil;
  if (self.tabs.selectedViewController && [self.tabs.selectedViewController isKindOfClass:[UINavigationController class]]) n = (UINavigationController *)self.tabs.selectedViewController;   // on top of where we are
  if (![n isKindOfClass:[UINavigationController class]]) { [self openChat:chat]; return; }
  [n pushViewController:[[ChatViewController alloc] initWithChat:chat] animated:YES];
}

- (void)openChat:(WAChat *)chat {
  if (!chat) return;
  ChatViewController *vc = [[ChatViewController alloc] initWithChat:chat];
  if (self.split) {
    [self.detailNav setViewControllers:[NSArray arrayWithObject:vc] animated:NO];
    return;
  }
  if ([self.tabs.viewControllers count] == 0) return;
  NSUInteger ci = [self chatsTabIndex];
  self.tabs.selectedIndex = ci;                                  // chats always open from the Chats tab
  UINavigationController *n = [self.tabs.viewControllers objectAtIndex:ci];
  if (![n isKindOfClass:[UINavigationController class]] || [n.viewControllers count] == 0) return;
  [n dismissViewControllerAnimated:NO completion:nil];
  // Never stack two chats: keep [Chats list, this chat].
  [n setViewControllers:[NSArray arrayWithObjects:[n.viewControllers objectAtIndex:0], vc, nil] animated:YES];
}

- (void)alertView:(UIAlertView *)av clickedButtonAtIndex:(NSInteger)i {
  if (av.tag == 9302 && i != av.cancelButtonIndex && [sWAUpdateURL length]) [[UIApplication sharedApplication] openURL:[NSURL URLWithString:sWAUpdateURL]];
  if (av.tag == 9191 && i != av.cancelButtonIndex) {
    NSString *c = [[NSUserDefaults standardUserDefaults] objectForKey:@"wa_lastcrash"];
    if ([c length]) [UIPasteboard generalPasteboard].string = [NSString stringWithFormat:@"WALegacy crash report\n%@", c];
  }
}

- (void)applicationDidBecomeActive:(UIApplication *)app {
  [WAPairing appBecameActive:YES];                                                   // "online" only while the app is on screen
  WACheckForUpdate(NO);
  app.applicationIconBadgeNumber = 0; [[WAPairing live] kick]; [self presentPairingIfNeeded];
  [[NSNotificationCenter defaultCenter] postNotificationName:WAStoreChanged object:nil];         // show what arrived in the background right away
}
- (void)applicationWillEnterForeground:(UIApplication *)app { [WAKeepAlive stop]; [[WAPairing live] kick]; }

- (void)application:(UIApplication *)app didReceiveLocalNotification:(UILocalNotification *)n {
  NSString *cid = [n.userInfo objectForKey:@"chatId"];
  WAChat *c = cid ? [[WAStore shared] chatWithId:cid] : nil;
  if (c && app.applicationState != UIApplicationStateActive) [self openChat:c];
}

- (void)application:(UIApplication *)app didRegisterForRemoteNotificationsWithDeviceToken:(NSData *)token {
  [WASettings setString:[token description] key:@"apnsToken"];
  NSLog(@"APNs device token: %@", token);   // hand this to your push provider
}
- (void)application:(UIApplication *)app didFailToRegisterForRemoteNotificationsWithError:(NSError *)err {
  NSLog(@"APNs registration failed: %@", err);
}

- (void)incomingCall:(NSNotification *)n {
  UIViewController *top = self.window.rootViewController;
  while (top.presentedViewController) {
    if ([top.presentedViewController isKindOfClass:[CallViewController class]]) return;   // already on a call
    top = top.presentedViewController;
  }
  NSDictionary *u = [n userInfo];
  if ([UIApplication sharedApplication].applicationState != UIApplicationStateActive) {          // app in the background: ring with a notification
    NSString *kind = [([[u objectForKey:@"video"] boolValue] ? WAT(@"Video call") : WAT(@"Audio call")) lowercaseString];
    UILocalNotification *ln = [[UILocalNotification alloc] init];
    ln.alertBody = [NSString stringWithFormat:@"%@: %@", [u objectForKey:@"name"], [NSString stringWithFormat:WAT(@"Incoming %@"), kind]];
    ln.soundName = @"aero_notify.wav";
    [[UIApplication sharedApplication] presentLocalNotificationNow:ln];
  }
  CallViewController *cv = [[CallViewController alloc] initWithName:[u objectForKey:@"name"] video:[[u objectForKey:@"video"] boolValue] incoming:YES];
  cv.callId = [u objectForKey:@"callId"]; cv.callCreator = [u objectForKey:@"creator"];
  [top presentViewController:cv animated:YES completion:nil];
}
@end
