#import <UIKit/UIKit.h>
#import "AppDelegate.h"
#include <execinfo.h>
#include <signal.h>
#include <fcntl.h>
#include <unistd.h>
#include <string.h>
#include <stdio.h>

// Startup log: Documents/startup.log (visible in the Files app under "On My iPhone > WALegacy" and in iTunes/Finder file
// sharing). Every launch writes where it got to; a crash writes its signal and backtrace (addresses + image offsets), an
// Objective-C exception its name, reason and stack. It is how a crash at start is found without Analytics.
static char sStartLogPath[1024];

void WAStartLog(const char *text) {
  if (!sStartLogPath[0]) return;
  int fd = open(sStartLogPath, O_WRONLY | O_CREAT | O_APPEND, 0644);
  if (fd < 0) return;
  write(fd, text, strlen(text));
  write(fd, "\n", 1);
  close(fd);
}

static void WAStartSignal(int sig) {
  int fd = open(sStartLogPath, O_WRONLY | O_CREAT | O_APPEND, 0644);
  if (fd >= 0) {
    char head[64];
    int n = snprintf(head, sizeof head, "CRASH signal %d\n", sig);
    write(fd, head, n);
    void *frames[64];
    int count = backtrace(frames, 64);
    backtrace_symbols_fd(frames, count, fd);
    close(fd);
  }
  signal(sig, SIG_DFL);
  raise(sig);
}

static void WAStartException(NSException *e) {
  NSString *text = [NSString stringWithFormat:@"EXCEPTION %@: %@\n%@", [e name], [e reason], [[e callStackSymbols] componentsJoinedByString:@"\n"]];
  WAStartLog([text UTF8String]);
}

__attribute__((constructor)) static void WAStartLogInit(void) {
  @autoreleasepool {
    NSString *docs = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents"];
    [[NSFileManager defaultManager] createDirectoryAtPath:docs withIntermediateDirectories:YES attributes:nil error:NULL];
    NSString *path = [docs stringByAppendingPathComponent:@"startup.log"];
    // keep the log small: a new one when it passed 64 KB
    NSDictionary *attributes = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL];
    if ([attributes fileSize] > 65536) [[NSFileManager defaultManager] removeItemAtPath:path error:NULL];
    strlcpy(sStartLogPath, [path fileSystemRepresentation], sizeof sStartLogPath);
    int sigs[6] = {SIGSEGV, SIGBUS, SIGABRT, SIGILL, SIGFPE, SIGTRAP};
    for (int i = 0; i < 6; i++) signal(sigs[i], WAStartSignal);
    NSSetUncaughtExceptionHandler(&WAStartException);
    NSString *head = [NSString stringWithFormat:@"---- launch %@ - iOS %@ - home %@", [NSDate date], [[UIDevice currentDevice] systemVersion], NSHomeDirectory()];
    WAStartLog([head UTF8String]);
  }
}

int main(int argc, char *argv[]) {
  @autoreleasepool {
    WAStartLog("main");
    return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class]));
  }
}
