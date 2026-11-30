// Tokenmaxxing — tells you, for each AI subscription, whether to push or slow down:
// it compares the quota used with the share of the period already gone until the reset.
//
// Layout:
//   main          → --json on stdout, or NSApplication bootstrap (menu bar only)
//   TMAppDelegate → menu bar item, timers, popover and settings menu
//   TMReaders     → readers for Grok, Kimi (TUI /usage), Ollama (local API), Claude (subscription limits)
//   TMModel       → verdict, plan advice, history
//   TMViews       → cards and panel
//   TMLocale      → English base strings, Italian in Resources/it.lproj
//
// Build: see build.sh

#import <Cocoa/Cocoa.h>
#import "TMAppDelegate.h"
#import "TMModel.h"
#import "TMLocale.h"
#include <stdio.h>
#include <string.h>

// NSApplication.delegate is weak: keep the delegate alive for the app's whole life.
static TMAppDelegate *gDelegate;

static const NSJSONWritingOptions kTMJSONOut = NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys;

static int tmEmitJSON(id obj) {
    NSData *data = [NSJSONSerialization isValidJSONObject:obj]
        ? [NSJSONSerialization dataWithJSONObject:obj options:kTMJSONOut error:nil] : nil;
    if (!data) return 1;
    // A closed or full stdout is a failure: the caller got no report.
    if (fwrite(data.bytes, 1, data.length, stdout) != data.length) return 1;
    if (fputc('\n', stdout) == EOF || fflush(stdout) != 0 || ferror(stdout)) return 1;
    return 0;
}

// Read the snapshot the running app wrote. No NSApplication, no readers, no keychain.
static int tmPrintStatusJSON(void) {
    TMSetLanguage(@"en");
    NSString *path = [[TMPlanAdvisor supportDirectory] stringByAppendingPathComponent:@"status.json"];
    NSData *raw = [NSData dataWithContentsOfFile:path];
    id snap = raw ? [NSJSONSerialization JSONObjectWithData:raw options:0 error:nil] : nil;
    NSArray *ps = [snap isKindOfClass:NSDictionary.class] ? [TMStatus providersFromSnapshot:snap] : nil;
    if (!ps) {
        tmEmitJSON(@{@"error": raw ? @"status.json is not a valid snapshot" : @"status.json not found"});
        return 1;
    }
    NSDictionary *report = [TMStatus reportFromSnapshot:snap now:[NSDate date]];
    return tmEmitJSON(report) == 0 ? 0 : 1;
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        for (int i = 1; i < argc; i++) {
            if (argv[i] && strcmp(argv[i], "--json") == 0) return tmPrintStatusJSON();
        }
        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        gDelegate = [TMAppDelegate new];
        app.delegate = gDelegate;
        [app run];
    }
    return 0;
}
