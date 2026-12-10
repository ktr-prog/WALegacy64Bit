// walegacyd - run by launchd every 60 s (and at boot). If WALegacy is not running it is started in the background
// (no UI), so its VoIP connection to WhatsApp is open again and notifications keep arriving even after the app was
// swiped away from the multitasking bar or the phone was rebooted.
// Pause it with:   touch /var/mobile/walegacy.off      Resume:  rm /var/mobile/walegacy.off
#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <sys/types.h>
#include <sys/sysctl.h>
#include <sys/stat.h>

#define APP_ID   "com.andylabs.walegacy"
#define PROC     "WALegacy"
#define LOGFILE  "/var/mobile/walegacyd.log"

static void logf_(const char *msg) {
  struct stat st; if (stat(LOGFILE, &st) == 0 && st.st_size > 20000) unlink(LOGFILE);     // keep the log tiny
  FILE *f = fopen(LOGFILE, "a"); if (!f) return;
  time_t t = time(NULL); char ts[32]; strftime(ts, sizeof ts, "%m-%d %H:%M:%S", localtime(&t));
  fprintf(f, "%s %s\n", ts, msg); fclose(f);
}

static int app_running(void) {
  int mib[4] = {CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0};
  size_t sz = 0;
  if (sysctl(mib, 3, NULL, &sz, NULL, 0) < 0 || sz == 0) return -1;
  struct kinfo_proc *p = (struct kinfo_proc *)malloc(sz + 4096);
  if (!p) return -1;
  sz += 4096;
  if (sysctl(mib, 3, p, &sz, NULL, 0) < 0) { free(p); return -1; }
  int n = (int)(sz / sizeof(struct kinfo_proc)), found = 0, i;
  for (i = 0; i < n; i++) if (strncmp(p[i].kp_proc.p_comm, PROC, MAXCOMLEN) == 0) { found = 1; break; }
  free(p);
  return found;
}

static int seconds_since_boot(void) {
  struct timeval bt; size_t sz = sizeof bt; int mib[2] = {CTL_KERN, KERN_BOOTTIME};
  if (sysctl(mib, 2, &bt, &sz, NULL, 0) < 0) return 9999;
  return (int)(time(NULL) - bt.tv_sec);
}

int main(int argc, char **argv) {
  if (access("/var/mobile/walegacy.off", F_OK) == 0) return 0;           // paused by the user
  if (seconds_since_boot() < 90) return 0;                                // SpringBoard is not ready yet: retry next minute
  int r = app_running();
  if (r != 0) return 0;                                                   // running (or unknown): nothing to do
  void *h = dlopen("/System/Library/PrivateFrameworks/SpringBoardServices.framework/SpringBoardServices", RTLD_NOW);
  if (!h) { logf_("cannot load SpringBoardServices"); return 0; }
  int (*launch)(CFStringRef, Boolean) = (int (*)(CFStringRef, Boolean))dlsym(h, "SBSLaunchApplicationWithIdentifier");
  if (!launch) { logf_("SBSLaunchApplicationWithIdentifier missing"); return 0; }
  CFStringRef ident = CFStringCreateWithCString(NULL, APP_ID, kCFStringEncodingUTF8);
  int rc = launch(ident, 1);                                              // suspended = launch in the background, no UI
  CFRelease(ident);
  char m[80]; snprintf(m, sizeof m, "WALegacy was not running: launched in background (rc=%d)", rc); logf_(m);
  return 0;
}
