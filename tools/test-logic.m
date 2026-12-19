// Command-line check of the verdict math and the parsers.
// Usage (from the repo folder): tools/bin/test-logic [--it] [grok.txt kimi.txt]  (TUI text, already stripped)
//                               tools/bin/test-logic [--it] --live              (reads the four sources)
#import "../TMModel.h"
#import "../TMReaders.h"
#import "../TMLocale.h"
#import "../TMViews.h"
#include <errno.h>
#include <signal.h>
#include <unistd.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <util.h>

static NSString *tmFreshSupport(NSString *name) {
    NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:
        [NSString stringWithFormat:@"tm-logic-%d-%@", (int)NSProcessInfo.processInfo.processIdentifier, name]];
    [NSFileManager.defaultManager removeItemAtPath:dir error:nil];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    TMSetSupportDirectoryOverride(dir);
    return dir;
}

static NSString *tmMonthFile(NSDate *date) {
    NSCalendar *cal = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
    cal.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    NSDateComponents *c = [cal components:NSCalendarUnitYear | NSCalendarUnitMonth fromDate:date];
    return [NSString stringWithFormat:@"samples-%04ld-%02ld.csv", (long)c.year, (long)c.month];
}

// 15th of the current UTC month, so a few days either side stay in a file prune will keep.
static long long tmMidMonth(void) {
    NSCalendar *cal = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
    cal.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    NSDateComponents *c = [cal components:NSCalendarUnitYear | NSCalendarUnitMonth fromDate:[NSDate date]];
    c.day = 15; c.hour = 12; c.minute = 0; c.second = 0;
    return llround([cal dateFromComponents:c].timeIntervalSince1970);
}

static BOOL tmSameKeys(id obj, NSArray<NSString *> *keys) {
    if (![obj isKindOfClass:NSDictionary.class]) return NO;
    return [[NSSet setWithArray:((NSDictionary *)obj).allKeys] isEqualToSet:[NSSet setWithArray:keys]];
}

static NSString *tmExe(NSString *dir, NSString *name, NSString *body) {
    NSString *path = [dir stringByAppendingPathComponent:name];
    if (![body writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil]) return nil;
    return chmod(path.fileSystemRepresentation, 0755) == 0 ? path : nil;
}

static TMProvider *tmProv(NSString *key, double used, NSDate *reset, NSTimeInterval period, NSDate *at, NSString *error) {
    TMProvider *p = [TMProvider new];
    p.key = key;
    p.error = error;
    p.fetchedAt = at;
    if (reset) p.windows = @[[TMWindow label:@"Week" used:used reset:reset period:period primary:YES]];
    return p;
}

static void show(TMProvider *p) {
    printf("== %s  plan=%s\n", p.name.UTF8String, (p.plan ?: @"?").UTF8String);
    if (p.error) printf("   ERROR: %s\n", p.error.UTF8String);
    for (TMWindow *w in p.windows) {
        TMVerdict *v = [TMVerdict verdictFor:w now:[NSDate date] tolerance:10];
        printf("   %-9s used %s  expected %s (band %s–%s)  reset %s  → %s %s\n      %s\n      %s\n",
               TML(w.label).UTF8String, TMPct(w.used).UTF8String, TMPct(v.expected).UTF8String,
               TMPct(v.lo).UTF8String, TMPct(v.hi).UTF8String, TMWhen(w.resetAt, [NSDate date]).UTF8String,
               TMStateName(v.state).UTF8String, v.strong ? "[STRONG]" : "",
               (v.headline ?: @"").UTF8String, (v.detail ?: @"").UTF8String);
        if (w.primary) {
            double e = [TMHistory estimateForProvider:p verdict:v];
            NSString *a = [TMPlanAdvisor adviceForKey:p.key plan:p.plan estimate:e];
            if (a) printf("      plan: %s\n", a.UTF8String);
        }
    }
    if (p.note) printf("   %s\n", p.note.UTF8String);
}

// Declared in TMViews.m. The open card draws this; the checks read it back.
NSDictionary *TMDetailTileCopy(TMWindow *w, TMVerdict *v, BOOL known, BOOL passed,
                               TMState st, NSDate *now, CGFloat W);

static CGFloat tmLineW(NSString *s) {
    NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new];
    ps.lineBreakMode = NSLineBreakByTruncatingTail;
    NSFont *font = [NSFont monospacedDigitSystemFontOfSize:10.5 weight:NSFontWeightRegular];
    return [s sizeWithAttributes:@{ NSFontAttributeName: font, NSParagraphStyleAttributeName: ps }].width;
}

// The runs-out value is 17pt semibold, the same face the tile draws.
static CGFloat tmValueW(NSString *s) {
    NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new];
    ps.lineBreakMode = NSLineBreakByTruncatingTail;
    NSFont *font = [NSFont monospacedDigitSystemFontOfSize:17 weight:NSFontWeightSemibold];
    return [s sizeWithAttributes:@{ NSFontAttributeName: font, NSParagraphStyleAttributeName: ps }].width;
}

// Panel margin 16, tile gap 6, inset 8. Content width is TM_PANEL_W - 32.
static CGFloat tmInner(NSInteger n) {
    return (TM_PANEL_W - 32.0 - (n - 1) * 6.0) / (CGFloat)n - 16.0;
}

static BOOL tmCount(NSString *detail, NSString *count) {
    return [detail isEqualToString:count] || [detail hasSuffix:[@" \u00B7 " stringByAppendingString:count]];
}

static NSDictionary *tmTiles(double used, NSDate *reset, NSTimeInterval period, NSDate *now, TMVerdict **out) {
    TMWindow *w = [TMWindow label:@"Week" used:used reset:reset period:period primary:YES];
    TMVerdict *v = [TMVerdict verdictFor:w now:now tolerance:10];
    if (out) *out = v;
    BOOL passed = reset && [reset timeIntervalSinceDate:now] <= 0;
    return TMDetailTileCopy(w, v, v.state != TMStateUnknown, passed, v.state, now, TM_PANEL_W - 32.0);
}

static int tmCheckDetailTiles(void) {
    [NSApplication sharedApplication];
    NSDateComponents *c = [NSDateComponents new];
    c.year = 2030; c.month = 1; c.day = 7; c.hour = 10; c.minute = 0; c.second = 0;
    NSDate *now = [NSCalendar.currentCalendar dateFromComponents:c];
    NSTimeInterval period = 7 * 86400.0;
    NSDate *reset = [now dateByAddingTimeInterval:4 * 86400.0];
    TMVerdict *base = nil, *uv = nil, *bv = nil, *ov = nil, *lv = nil, *ev = nil, *rv = nil;
    tmTiles(0, reset, period, now, &base);
    double exp = base.expected;
    BOOL it = TMItalian();
    NSDictionary *under = tmTiles(exp - 23, reset, period, now, &uv);
    NSDictionary *band = tmTiles(exp, reset, period, now, &bv);
    NSDictionary *over = tmTiles(exp + 12, reset, period, now, &ov);
    NSDictionary *limit = tmTiles(100, reset, period, now, &lv);
    NSDictionary *early = tmTiles(0, [now dateByAddingTimeInterval:period], period, now, &ev);
    NSDictionary *rst = tmTiles(40, [now dateByAddingTimeInterval:-60], period, now, &rv);
    BOOL map = uv.state == TMStateUnder && [under[@"used"] isEqualToString:(it ? @"23 in meno" : @"23 less")]
        && bv.state == TMStateOk && [band[@"used"] isEqualToString:(it ? @"in linea" : @"on target")]
        && ov.state == TMStateOver && ov.exhaustAt
        && [over[@"used"] isEqualToString:(it ? @"12 in più" : @"12 more")]
        && [over[@"endLabel"] isEqualToString:(it ? @"finisce" : @"runs out")]
        && lv.state == TMStateOver && [limit[@"endDetail"] isEqualToString:(it ? @"limite raggiunto" : @"limit reached")]
        && isnan(ev.projected) && [early[@"endDetail"] isEqualToString:(it ? @"troppo presto" : @"too early")]
        && rv.state == TMStateUnknown && [rst[@"endDetail"] isEqualToString:(it ? @"in reset" : @"resetting")]
        && uv.waste >= 1 && [under[@"endTone"] isEqualToString:@"orange"]
        && [under[@"endDetail"] isEqualToString:[NSString stringWithFormat:TML(@"waste %@"), TMPct(uv.waste)]];
    NSString *dayD = tmTiles(20, [now dateByAddingTimeInterval:3 * 86400.0 + 23 * 3600.0 + 41 * 60.0 + 5], period, now, nil)[@"resetDetail"];
    BOOL day = tmCount(dayD, it ? @"3g 23h 41m 05s" : @"3d 23h 41m 05s") && [dayD containsString:@" \u00B7 "]
        && [dayD containsString:(it ? @"gen" : @"Jan")] && ![dayD containsString:(it ? @"gennaio" : @"January")]
        && tmLineW(dayD) <= tmInner(2);
    NSString *hourD = tmTiles(20, [now dateByAddingTimeInterval:23 * 3600.0 + 41 * 60.0 + 5], period, now, nil)[@"resetDetail"];
    NSString *minD = tmTiles(20, [now dateByAddingTimeInterval:41 * 60.0 + 5], period, now, nil)[@"resetDetail"];
    // 12-hour en_US does not fit this tile; 24-hour does. The drawn line follows the measured width.
    NSString *h12 = @"7\u00A0January\u00A010:41\u202FAM \u00B7 41m 05s";
    NSString *h24 = it ? @"7\u00A0gennaio\u00A010:41 \u00B7 41m 05s" : @"7\u00A0January\u00A010:41 \u00B7 41m 05s";
    NSDateFormatter *ck = [NSDateFormatter new];
    ck.locale = TMLocale();
    ck.timeZone = NSTimeZone.localTimeZone;
    [ck setLocalizedDateFormatFromTemplate:@"jmm"];
    ck.timeZone = NSTimeZone.localTimeZone;
    NSDate *minAt = [now dateByAddingTimeInterval:41 * 60.0 + 5];
    BOOL h12now = [[ck stringFromDate:minAt] rangeOfCharacterFromSet:NSCharacterSet.letterCharacterSet].location != NSNotFound;
    NSString *cand = h12now ? h12 : h24;
    BOOL clocks = tmLineW(h12) > tmInner(2) && tmLineW(h24) <= tmInner(2);
    BOOL spans = tmCount(hourD, @"23h 41m 05s") && clocks && tmLineW(minD) <= tmInner(2)
        && [minD isEqualToString:(tmLineW(cand) <= tmInner(2) ? cand : @"41m 05s")];
    c.day = 9; c.hour = 23; c.minute = 59;
    NSString *dropD = tmTiles(20, [NSCalendar.currentCalendar dateFromComponents:c], period, now, nil)[@"resetDetail"];
    NSString *dropFull = it ? @"9\u00A0gennaio\u00A023:59 \u00B7 2g 13h 59m 00s" : @"9\u00A0January\u00A023:59 \u00B7 2d 13h 59m 00s";
    BOOL drop = [dropD isEqualToString:(it ? @"2g 13h 59m 00s" : @"2d 13h 59m 00s")] && tmLineW(dropFull) > tmInner(2) && tmLineW(dropD) <= tmInner(2);
    NSString *lang = TMLanguageCode();
    BOOL fit = YES;
    for (NSString *code in @[@"en", @"it"]) {
        TMSetLanguage(code);
        BOOL i = [code isEqualToString:@"it"];
        for (NSString *s in @[[NSString stringWithFormat:TML(@"range %ld\u2013%ld"), 100, 100],
                              [NSString stringWithFormat:TML(@"%ld less"), 100],
                              [NSString stringWithFormat:TML(@"waste %@"), @"100%"],
                              TML(@"limit reached")])
            fit = fit && tmLineW(s) <= tmInner(3);
        fit = fit && tmLineW(TML(@"to last until reset")) <= tmInner(2)
            && tmLineW(i ? @"11\u00A0set \u00B7 3g 23h 41m 05s" : @"11\u00A0Sep \u00B7 3d 23h 41m 05s") <= tmInner(2);
    }
    TMSetLanguage(lang);
    // 40% used, reset in 3.5 days of 7: target 50, band 40–60, projection 80, waste 20, still on pace.
    TMVerdict *edgeV = nil, *runV = nil, *farV = nil;
    NSDictionary *edge = tmTiles(40, [now dateByAddingTimeInterval:3.5 * 86400.0], period, now, &edgeV);
    NSDictionary *run = tmTiles(70, [now dateByAddingTimeInterval:3.5 * 86400.0], period, now, &runV);
    NSDictionary *far = tmTiles(50, [now dateByAddingTimeInterval:20 * 86400.0], 30 * 86400.0, now, &farV);
    NSString *runVal = run[@"endValue"], *runDet = run[@"endDetail"];
    NSString *farVal = far[@"endValue"], *farDet = far[@"endDetail"];
    BOOL edgeOk = edgeV.state == TMStateOk && fabs(edgeV.expected - 50) < 0.05
        && fabs(edgeV.projected - 80) < 0.05 && fabs(edgeV.waste - 20) < 0.05
        && [edge[@"endValue"] isEqualToString:TMPct(80)]
        && [edge[@"endDetail"] isEqualToString:[NSString stringWithFormat:TML(@"waste %@"), TMPct(20)]]
        && [edge[@"endTone"] isEqualToString:@"orange"]
        && [band[@"endDetail"] isEqualToString:TML(@"full use")] && [band[@"endTone"] isEqualToString:@"green"];
    // 70% with the same window runs out in 1.5 days (Tue 22:00 / 10:00 PM). Value is the weekday.
    BOOL runOk = runV.state == TMStateOver && runV.exhaustAt
        && [run[@"endLabel"] isEqualToString:(it ? @"finisce" : @"runs out")]
        && [runVal isEqualToString:(it ? @"mar" : @"Tue")]
        && tmValueW(runVal) <= tmInner(3) && tmLineW(runDet) <= tmInner(3)
        && ([runDet containsString:@"22:00"] || [runDet containsString:@"10:00"]);
    BOOL farOk = farV.state == TMStateOver && [far[@"endLabel"] isEqualToString:(it ? @"finisce" : @"runs out")]
        && tmValueW(farVal) <= tmInner(3) && tmLineW(farDet) <= tmInner(3)
        && [farVal containsString:(it ? @"gen" : @"Jan")] && [farVal rangeOfString:@":"].location == NSNotFound
        && [farDet rangeOfString:@":"].location != NSNotFound;
    TMWindow *zw = [TMWindow label:@"Week" used:100 reset:reset period:period primary:YES];
    TMVerdict *zv = [TMVerdict new]; zv.expected = 99.6;
    NSDictionary *cap = TMDetailTileCopy(zw, zv, YES, NO, TMStateOver, now, TM_PANEL_W - 32.0);
    zw.used = 40.4; zv.expected = 40;
    NSString *u0 = TMDetailTileCopy(zw, zv, YES, NO, TMStateUnder, now, TM_PANEL_W - 32.0)[@"used"];
    zw.used = 50; zv.expected = 50.4;
    NSString *o0 = TMDetailTileCopy(zw, zv, YES, NO, TMStateOver, now, TM_PANEL_W - 32.0)[@"used"];
    BOOL zero = [cap[@"used"] isEqualToString:@""] && [cap[@"endDetail"] isEqualToString:TML(@"limit reached")]
        && [u0 isEqualToString:TML(@"on target")] && [o0 isEqualToString:TML(@"on target")];
    BOOL ok = map && day && spans && drop && fit && edgeOk && runOk && farOk && zero;
    if (!ok) printf("FAIL detail tiles map=%d day=%d spans=%d drop=%d fit=%d edge=%d run=%d far=%d zero=%d day='%s' hour='%s' min='%s' drop='%s' run='%s'/'%s' far='%s'/'%s'\n",
                    map, day, spans, drop, fit, edgeOk, runOk, farOk, zero, dayD.UTF8String ?: "", hourD.UTF8String ?: "",
                    minD.UTF8String ?: "", dropD.UTF8String ?: "", runVal.UTF8String ?: "", runDet.UTF8String ?: "",
                    farVal.UTF8String ?: "", farDet.UTF8String ?: "");
    else printf("OK detail tiles\n");
    return ok ? 0 : 1;
}


int main(int argc, char **argv) {
    @autoreleasepool {
        TMSetResourceDirectory([NSFileManager.defaultManager.currentDirectoryPath stringByAppendingPathComponent:@"Resources"]);
        TMSetLanguage(@"en");
        // Launch flag for a 12-hour en_US clock. Foundation already applied it; it is not a TUI file.
        if (argc > 2 && !strcmp(argv[1], "-AppleLocale")) { argv += 2; argc -= 2; }
        // Child of the multi-process append test: write `n` samples into `dir`, then exit.
        if (argc == 5 && !strcmp(argv[1], "--append-child")) {
            TMSetSupportDirectoryOverride(@(argv[2]));
            int n = atoi(argv[3]);
            double base = atof(argv[4]);
            NSDate *reset = [NSDate dateWithTimeIntervalSince1970:base + 2 * 86400];
            for (int i = 0; i < n; i++)
                [TMSamples recordProvider:tmProv(@"grok", 50, reset, 5 * 86400.0,
                                                 [NSDate dateWithTimeIntervalSince1970:base + i], nil)];
            return 0;
        }
        if (argc > 1 && !strcmp(argv[1], "--it")) { TMSetLanguage(@"it"); argv++; argc--; }
        if (argc > 1 && !strcmp(argv[1], "--live")) {
            show([TMReaders readOllama]); show([TMReaders readClaudeTUI]);   // TUI only: the keychain would show a dialog for this unsigned tool
            show([TMReaders readKimi]); show([TMReaders readGrok]);
            return 0;
        }
        NSDate *now = [NSDate date];
        // Regression: near the limit the Grok status line ("left: 7%") comes before the panel ("93%" used).
        {
            NSString *t = @"Weekly limit left:\n7%\n \u00b7\nPress Ctrl+B\nWeekly limit (SuperGrok Heavy)\n\u2588\u2588\u2591\n93%\nResets: March 3, 09:15\n";
            TMProvider *g = [TMReaders parseGrok:t now:now];
            double u = g.primaryWindow.used;
            printf("grok status-line regression: used=%.0f%% %s\n", u, u == 93 ? "OK" : "FAIL");
            if (u != 93) return 1;
            TMProvider *g2 = [TMReaders parseGrok:@"Weekly limit left:\n12%\n" now:now];
            printf("grok left-only fallback: used=%.0f%% %s\n", g2.primaryWindow.used, g2.primaryWindow.used == 88 ? "OK" : "FAIL");
            if (g2.primaryWindow.used != 88) return 1;
        }
        // `grok usage --json` (Grok 2.x): weekly window, plan, reset; anything else fails the read.
        {
            // Relative to now: a fixed resetsAt becomes a past reset and fails a correct parser.
            NSISO8601DateFormatter *iso = [NSISO8601DateFormatter new];
            iso.formatOptions = NSISO8601DateFormatWithInternetDateTime;
            iso.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
            NSString *resetsAt = [iso stringFromDate:[now dateByAddingTimeInterval:7 * 86400.0]];
            NSDictionary *j = @{ @"status": @"ok", @"plan": @"Ultra", @"period": @"weekly", @"usedPercent": @81.5,
                                 @"resetsAt": resetsAt, @"payAsYouGo": @{ @"mode": @"unlimited" } };
            TMProvider *g = [TMReaders parseGrokUsageJSON:j now:now];
            BOOL ok = g.windows.count == 1 && g.primaryWindow.used == 81.5 && [g.plan isEqual:@"Ultra"]
                   && g.primaryWindow.resetAt && !g.error;
            printf("grok usage json: used=%.1f%% plan=%s %s\n", g.primaryWindow.used, g.plan.UTF8String ?: "-", ok ? "OK" : "FAIL");
            if (!ok) return 1;
            NSMutableDictionary *over = [j mutableCopy]; over[@"usedPercent"] = @100.4;
            TMProvider *gOver = [TMReaders parseGrokUsageJSON:over now:now];
            BOOL overOk = gOver.windows.count == 1 && gOver.primaryWindow.used == 100.4 && !gOver.error;
            printf("grok usage json above 100: used=%.1f%% %s\n", gOver.primaryWindow.used, overOk ? "OK" : "FAIL");
            if (!overOk) return 1;
            BOOL (^reject)(NSDictionary *) = ^BOOL(NSDictionary *d) {
                TMProvider *p = [TMReaders parseGrokUsageJSON:d now:now]; return p.error && !p.windows.count; };
            NSMutableDictionary *bad = [j mutableCopy]; bad[@"status"] = @"error";
            NSMutableDictionary *odd = [j mutableCopy]; odd[@"period"] = @"hourly";
            NSMutableDictionary *miss = [j mutableCopy]; [miss removeObjectForKey:@"period"];
            NSMutableDictionary *nullp = [j mutableCopy]; nullp[@"period"] = NSNull.null;
            NSMutableDictionary *past = [j mutableCopy]; past[@"resetsAt"] = @"2020-01-01T00:00:00Z";
            NSMutableDictionary *huge = [j mutableCopy]; huge[@"usedPercent"] = @1000.1;
            BOOL rej = reject(bad) && reject(odd) && reject(miss) && reject(nullp) && reject(past) && reject(huge);
            printf("grok usage json rejects non-ok, missing period, past reset, above 1000: %s\n", rej ? "OK" : "FAIL");
            if (!rej) return 1;
        }
        {
            NSString *dir = tmFreshSupport(@"fakegrok");
            NSString *sh = tmExe(dir, @"grok",
                @"#!/bin/bash\nd=$(dirname \"$0\")\n"
                @"if [ \"$1\" = usage ]; then [ -f \"$d/login-stdout\" ] && { echo 'Choose a sign-in method'; exit 1; }\n"
                @"  [ -f \"$d/daemon\" ] && { echo \"Grok's background service can't report usage yet\" >&2; exit 1; }\n"
                @"  echo \"Error: \\`grok usage\\` can't show your plan's usage here yet. Run /usage inside grok instead.\" >&2; exit 1\n"
                @"fi\n"
                @"if [ -f \"$d/login-tui\" ]; then echo 'Choose a sign-in method'; echo 'Weekly limit (Ultra)'; echo '50%'; echo 'Resets: March 3, 09:15'\n"
                @"  IFS= read -r -t 20 _; [ $? = 0 ] && echo typed > \"$d/typed\"; exit 0; fi\n"
                @"if [ -f \"$d/team\" ]; then echo 'Usage limits are managed by your team.'; echo 'Session usage: no model calls yet in this session.'; exit 0; fi\n"
                @"echo 'Weekly limit (Ultra)'; echo '50%'; echo 'Resets: March 3, 09:15'\n");
            NSString *slow = tmExe(dir, @"slow.sh",
                @"#!/bin/bash\ntrap 'exit 0' TERM\n"
                @"(trap \"\" TERM; sleep 60) &\nchild=$!\n"
                @"pgid=$(/usr/bin/python3 -c 'import os; print(os.getpgid(0))')\n"
                @"printf '%s %s %s\\n' \"$$\" \"$pgid\" \"$child\" > \"$1\"\nwait\n");
            if (!sh || !slow) { printf("FAIL fake grok\n"); return 1; }
            int pfd = -1; pid_t probe = forkpty(&pfd, NULL, NULL, NULL); BOOL ptyOK = probe >= 0;
            if (probe == 0) _exit(0);
            if (probe > 0) { kill(-probe, SIGKILL); kill(probe, SIGKILL); if (pfd >= 0) close(pfd); int s = 0; waitpid(probe, &s, 0); }
            NSFileManager *fm = NSFileManager.defaultManager;
            [NSUserDefaults.standardUserDefaults setObject:sh forKey:@"grokPath"];
            TMProvider *fb = [TMReaders readGrok];
            BOOL fbParsed = !fb.error && fb.windows.count == 1 && fb.primaryWindow.used == 50;
            // Any non-JSON answer falls back to the TUI, not only the shell-route phrase.
            [@"" writeToFile:[dir stringByAppendingPathComponent:@"daemon"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
            TMProvider *dm = [TMReaders readGrok];
            [NSFileManager.defaultManager removeItemAtPath:[dir stringByAppendingPathComponent:@"daemon"] error:nil];
            if (ptyOK) fbParsed = fbParsed && !dm.error && dm.windows.count == 1 && dm.primaryWindow.used == 50;
            BOOL fbOk = fbParsed || (!ptyOK && !fb.windows.count && [fb.error isEqualToString:TML(@"Cannot read /usage from the Grok TUI")]);
            NSString *signIn = TML(@"Grok is not signed in: run `grok login` in Terminal");
            [@"" writeToFile:[dir stringByAppendingPathComponent:@"login-stdout"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
            TMProvider *lg = [TMReaders readGrok];
            BOOL lgOk = !lg.windows.count && [lg.error isEqualToString:signIn];
            [fm removeItemAtPath:[dir stringByAppendingPathComponent:@"login-stdout"] error:nil];
            BOOL tuiOk = !ptyOK;
            if (ptyOK) {
                [@"" writeToFile:[dir stringByAppendingPathComponent:@"login-tui"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
                TMProvider *tui = [TMReaders readGrok];
                tuiOk = !tui.windows.count && [tui.error isEqualToString:signIn] && ![fm fileExistsAtPath:[dir stringByAppendingPathComponent:@"typed"]];
            }
            [fm removeItemAtPath:[dir stringByAppendingPathComponent:@"login-tui"] error:nil];
            TMProvider *panel = [TMReaders parseGrok:@"Usage limits are managed by your team.\nSession usage: no model calls yet in this session.\n" now:now];
            [@"" writeToFile:[dir stringByAppendingPathComponent:@"team"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
            TMProvider *team = [TMReaders readGrok];
            BOOL teamOk = panel.error && !panel.windows.count && !panel.primaryWindow
                       && [team.error isEqualToString:TML(@"Cannot read /usage from the Grok TUI")]
                       && !team.windows.count && !team.primaryWindow;
            [NSUserDefaults.standardUserDefaults removeObjectForKey:@"grokPath"];
            NSString *pgPath = [dir stringByAppendingPathComponent:@"pg"]; NSString *out = nil; int st = 0;
            BOOL finished = [TMReaders runTool:slow args:@[pgPath] timeout:2 output:&out status:&st];
            long pid = 0, pgid = 0, child = 0; FILE *pf = fopen(pgPath.fileSystemRepresentation, "r");
            if (pf) { fscanf(pf, "%ld %ld %ld", &pid, &pgid, &child); fclose(pf); }
            errno = 0; int kc = pgid > 1 ? kill((pid_t)-pgid, 0) : -2; int ke = errno;
            errno = 0; int cc = child > 1 ? kill((pid_t)child, 0) : -2;
            BOOL groupDead = !finished && kc == -1 && ke == ESRCH && cc == -1 && errno == ESRCH && pid > 1 && pid == pgid && pgid != (long)getpgrp();
            if (child > 1) kill((pid_t)child, SIGKILL); if (pid > 1 && pid != getpid()) kill((pid_t)pid, SIGKILL);
            BOOL ok = fbOk && lgOk && tuiOk && teamOk && groupDead;
            printf("%s grok fallback/login/group: parsed=%d login=%d tui=%d team=%d group=%d pty=%d\n",
                   ok ? "OK" : "FAIL", fbParsed, lgOk, tuiOk, teamOk, groupDead, ptyOK);
            if (!ok) return 1;
        }
        // `#!/usr/bin/env faketool-interp` with the interpreter beside the tool, on launchd's PATH.
        {
            NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:
                [NSString stringWithFormat:@"tm-envpath-%d", (int)getpid()]];
            NSFileManager *fm = NSFileManager.defaultManager;
            [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
            NSString *tool = tmExe(dir, @"faketool", @"#!/usr/bin/env faketool-interp\n");
            NSString *interp = tmExe(dir, @"faketool-interp", @"#!/bin/sh\nprintf 'envpath-ok\\n'\n");
            char *keep = strdup(getenv("PATH") ?: "");
            setenv("PATH", "/usr/bin:/bin", 1);
            NSString *out = nil; int st = -1;
            BOOL ran = tool && interp && [TMReaders runTool:tool args:@[] timeout:5 output:&out status:&st];
            setenv("PATH", keep, 1); free(keep);
            BOOL ok = ran && st == 0 && [out isEqualToString:@"envpath-ok\n"];
            printf("%s shebang interpreter beside the tool (minimal PATH): status=%d\n", ok ? "OK" : "FAIL", st);
            [fm removeItemAtPath:dir error:nil];
            if (!ok) return 1;
        }
        // Claude Code /usage panel, as stripped from the TUI.
        {
            NSString *t = @"Settings Status Config Usage Stats\nCurrent week (all models)\n\u2588\u2588\u258c\n42% used\nResets Mar 3 at 9am (America/New_York)\n";
            // A fixed "now" (mid-November): near Mar 3 the two zones could pick different years.
            NSDate *nov = [NSDate dateWithTimeIntervalSince1970:1794700800];
            TMProvider *c = [TMReaders parseClaudeTUI:t now:nov];
            // Same panel in Tokyo (UTC+9): 9am there is 00:00 UTC, 14 h before New York's. A parser that
            // ignored the bracketed zone would give the same instant for both, whatever the Mac's zone.
            TMProvider *tk = [TMReaders parseClaudeTUI:[t stringByReplacingOccurrencesOfString:@"America/New_York" withString:@"Asia/Tokyo"] now:nov];
            BOOL zoneOk = fabs([c.primaryWindow.resetAt timeIntervalSinceDate:tk.primaryWindow.resetAt] - 14 * 3600) < 1;
            // 9am in New York on Mar 3 (EST, UTC-5) is 14:00 UTC: the time zone in brackets is applied.
            NSCalendar *utc = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
            utc.timeZone = [NSTimeZone timeZoneWithAbbreviation:@"UTC"];
            NSDateComponents *rc = c.primaryWindow.resetAt ? [utc components:NSCalendarUnitMonth | NSCalendarUnitDay | NSCalendarUnitHour fromDate:c.primaryWindow.resetAt] : nil;
            BOOL ok = c.primaryWindow.used == 42 && rc && rc.month == 3 && rc.day == 3 && rc.hour == 14 && zoneOk && !c.error;
            printf("claude tui parse: used=%.0f%% reset=%s %s\n", c.primaryWindow.used, c.primaryWindow.resetAt.description.UTF8String, ok ? "OK" : "FAIL");
            if (!ok) return 1;
            // Same panel drawn from Claude Code's saved value after a failed refresh: not a reading.
            NSString *stale = [t stringByAppendingString:@"Showing last-known usage as of 2m ago (could not refresh)\n"];
            TMProvider *s = [TMReaders parseClaudeTUI:stale now:now];
            BOOL sok = s.error != nil && s.windows.count == 0;
            printf("claude tui stale value rejected: %s\n", sok ? "OK" : "FAIL");
            if (!sok) return 1;
            // "Could not refresh usage data" alone: the first value came from fresh headers, keep it.
            TMProvider *u = [TMReaders parseClaudeTUI:[t stringByAppendingString:@"Could not refresh usage data\n"] now:now];
            BOOL uok = !u.error && u.primaryWindow.used == 42;
            printf("claude tui 'Could not refresh' (fresh headers) kept: %s\n", uok ? "OK" : "FAIL");
            if (!uok) return 1;
            TMProvider *f = [TMReaders parseClaudeTUI:[t stringByAppendingString:@"Failed to load usage data\n"] now:now];
            printf("claude tui failed load rejected: %s\n", f.error && !f.windows.count ? "OK" : "FAIL");
            if (!f.error || f.windows.count) return 1;
        }
        // Plan from ~/.claude.json oauthAccount. /usage no longer prints it; no token in these fields.
        {
            NSString *max = [TMReaders claudePlanFromConfig:@{ @"oauthAccount": @{ @"organizationType": @"claude_max", @"organizationRateLimitTier": @"default_claude_max_20x" } }];
            NSString *pro = [TMReaders claudePlanFromConfig:@{ @"oauthAccount": @{ @"organizationType": @"claude_pro" } }];
            NSString *miss = [TMReaders claudePlanFromConfig:@{}];
            NSString *bad = [TMReaders claudePlanFromConfig:@{ @"oauthAccount": @{ @"organizationType": @"team" } }];
            BOOL ok = [max isEqualToString:@"Max 20x"] && [pro isEqualToString:@"Pro"] && miss == nil && bad == nil;
            printf("claude plan from config: max=%s pro=%s %s\n", (max ?: @"(nil)").UTF8String, (pro ?: @"(nil)").UTF8String, ok ? "OK" : "FAIL");
            if (!ok) return 1;
        }
        if (argc > 2) {
            show([TMReaders parseGrok:[NSString stringWithContentsOfFile:@(argv[1]) encoding:NSUTF8StringEncoding error:nil] now:now]);
            show([TMReaders parseKimi:[NSString stringWithContentsOfFile:@(argv[2]) encoding:NSUTF8StringEncoding error:nil] now:now]);
        }

        NSDate *fixed = [NSDate dateWithTimeIntervalSince1970:1700000000];
        // Grok 24% with the reset in 3 hours: under the band, and strong (last hours, lots left).
        {
            TMWindow *w = [TMWindow label:@"Week" used:24 reset:[fixed dateByAddingTimeInterval:3 * 3600] period:7 * 86400 primary:YES];
            TMVerdict *v = [TMVerdict verdictFor:w now:fixed tolerance:10];
            double expected = (1.0 - (3 * 3600.0) / (7 * 86400.0)) * 100.0;
            BOOL ok = v.state == TMStateUnder && v.strong
                && fabs(v.expected - expected) < 0.01
                && fabs(v.lo - (expected - 10)) < 0.01
                && fabs(v.hi - 100) < 0.01
                && fabs(v.projected - 24 * 100 / expected) < 0.01;   // projection = used / elapsed share
            printf("%s grok 24%% reset in 3h: %s strong expected %.1f\n", ok ? "OK" : "FAIL", TMStateName(v.state).UTF8String, v.expected);
            if (!ok) return 1;
        }
        // Kimi 35% with 52% of the month gone: under the band, not strong.
        {
            NSTimeInterval per = 30 * 86400;
            TMWindow *w = [TMWindow label:@"Month" used:35 reset:[fixed dateByAddingTimeInterval:per * 0.48] period:per primary:YES];
            TMVerdict *v = [TMVerdict verdictFor:w now:fixed tolerance:10];
            BOOL ok = v.state == TMStateUnder && !v.strong && fabs(v.expected - 52) < 0.01
                && fabs(v.lo - 42) < 0.01 && fabs(v.hi - 62) < 0.01
                && fabs(v.projected - 35 / 0.52) < 0.01 && fabs(v.waste - (100 - 35 / 0.52)) < 0.01;
            printf("%s kimi 35%% at 52%% of the month: %s expected %.1f\n", ok ? "OK" : "FAIL", TMStateName(v.state).UTF8String, v.expected);
            if (!ok) return 1;
        }
        // Claude 70% with 3 of 7 days gone: over the band.
        {
            TMWindow *w = [TMWindow label:@"Week" used:70 reset:[fixed dateByAddingTimeInterval:4 * 86400] period:7 * 86400 primary:YES];
            TMVerdict *v = [TMVerdict verdictFor:w now:fixed tolerance:10];
            double expected = (3.0 / 7.0) * 100.0;
            BOOL ok = v.state == TMStateOver && !v.strong && fabs(v.expected - expected) < 0.01
                && fabs(v.lo - (expected - 10)) < 0.01 && fabs(v.hi - (expected + 10)) < 0.01
                && fabs(v.projected - 70 * 7.0 / 3.0) < 0.01 && v.exhaustAt != nil;
            printf("%s claude 70%% at 3/7: %s expected %.1f\n", ok ? "OK" : "FAIL", TMStateName(v.state).UTF8String, v.expected);
            if (!ok) return 1;
        }
        // A reset already in the past is not a current verdict.
        {
            TMWindow *w = [TMWindow label:@"Week" used:40 reset:[fixed dateByAddingTimeInterval:-60] period:7 * 86400 primary:YES];
            TMVerdict *v = [TMVerdict verdictFor:w now:fixed tolerance:10];
            BOOL ok = v.state == TMStateUnknown && !v.strong && isnan(v.projected) && v.exhaustAt == nil
                && [v.headline isEqualToString:TML(@"Reset passed · waiting for the next read")];
            printf("%s reset passed: %s strong=%d\n", ok ? "OK" : "FAIL", (v.headline ?: @"").UTF8String, v.strong);
            if (!ok) return 1;
        }
        // "resets in soon" is text, but not a duration: the window stays and the reset stays nil.
        {
            TMProvider *k = [TMReaders parseKimi:@"Monthly limit\n35% used\nresets in soon\n" now:fixed];
            TMWindow *w = k.primaryWindow;
            TMVerdict *v = w ? [TMVerdict verdictFor:w now:fixed tolerance:10] : nil;
            BOOL ok = w && !k.error && w.resetAt == nil && fabs(w.used - 35) < 0.01
                && v.state == TMStateUnknown
                && [v.headline isEqualToString:TML(@"Reset time unknown")];
            printf("%s kimi resets in soon: reset=%s\n", ok ? "OK" : "FAIL", w.resetAt ? "set" : "nil");
            if (!ok) return 1;
            TMProvider *k2 = [TMReaders parseKimi:@"Monthly limit\n10% used\nresets in 2d\n" now:fixed];
            NSTimeInterval got = [k2.primaryWindow.resetAt timeIntervalSinceDate:fixed];
            BOOL ok2 = k2.primaryWindow.resetAt && fabs(got - 2 * 86400) < 1;
            printf("%s kimi resets in 2d: %.0f s\n", ok2 ? "OK" : "FAIL", got);
            if (!ok2) return 1;
        }
        // A reset stays in its own section. Without one, the month verdict stays unknown.
        {
            NSString *leak = @"Monthly limit\n35% used\nWeekly limit\n20% used\nresets in 2d\n";
            TMProvider *k = [TMReaders parseKimi:leak now:fixed];
            TMWindow *month = nil, *week = nil;
            for (TMWindow *w in k.windows) {
                if ([w.label isEqualToString:@"Month"]) month = w;
                if ([w.label isEqualToString:@"Week"]) week = w;
            }
            TMVerdict *mv = month ? [TMVerdict verdictFor:month now:fixed tolerance:10] : nil;
            NSTimeInterval weekLeft = (week && week.resetAt) ? [week.resetAt timeIntervalSinceDate:fixed] : -1;
            BOOL leakOk = month && week && !k.error && month.resetAt == nil && mv
                && fabs(month.used - 35) < 0.01 && fabs(week.used - 20) < 0.01
                && fabs(weekLeft - 2 * 86400) < 1
                && [mv.headline isEqualToString:TML(@"Reset time unknown")];
            NSString *own = @"Monthly limit\n40% used\nresets in 12d\nWeekly limit\n15% used\nresets in 3d\n5h limit\n9% used\nresets in 30m\n";
            TMProvider *k2 = [TMReaders parseKimi:own now:fixed];
            double mLeft = -1, wLeft = -1, hLeft = -1;
            for (TMWindow *win in k2.windows) {
                double left = win.resetAt ? [win.resetAt timeIntervalSinceDate:fixed] : -1;
                if ([win.label isEqualToString:@"Month"]) mLeft = left;
                if ([win.label isEqualToString:@"Week"]) wLeft = left;
                if ([win.label isEqualToString:@"5 hours"]) hLeft = left;
            }
            BOOL ownOk = fabs(mLeft - 12 * 86400) < 1 && fabs(wLeft - 3 * 86400) < 1 && fabs(hLeft - 1800) < 1;
            printf("%s kimi reset stays in its section\n", leakOk && ownOk ? "OK" : "FAIL");
            if (!leakOk || !ownOk) return 1;
        }
        // "1.5h" is 90 minutes. A trailing word is not part of the duration.
        {
            TMProvider *k = [TMReaders parseKimi:@"Monthly limit\n10% used\nresets in 1.5h\n" now:fixed];
            NSTimeInterval got = [k.primaryWindow.resetAt timeIntervalSinceDate:fixed];
            NSTimeInterval junk = [TMReaders parseDuration:@"1.5h leftover"];
            NSTimeInterval full = [TMReaders parseDuration:@"13d 18h 19m"];
            BOOL ok = k.primaryWindow.resetAt && fabs(got - 1.5 * 3600) < 1 && junk == 0
                && fabs(full - (13 * 86400.0 + 18 * 3600 + 19 * 60)) < 1;
            printf("%s kimi decimal duration: %.0f s\n", ok ? "OK" : "FAIL", got);
            if (!ok) return 1;
        }
        // 36 h left is per day; under 24 h is per hour. Same cut as the pill.
        {
            NSDate *r36 = [fixed dateByAddingTimeInterval:36 * 3600];
            TMWindow *w36 = [TMWindow label:@"Week" used:20 reset:r36 period:7 * 86400 primary:YES];
            TMVerdict *v36 = [TMVerdict verdictFor:w36 now:fixed tolerance:10];
            NSString *day = [NSString stringWithFormat:TML(@"Use ~%@/day %@"), TMPct(v36.perDay), TMUntil(r36, fixed)];
            NSDate *r23 = [fixed dateByAddingTimeInterval:23 * 3600];
            TMWindow *w23 = [TMWindow label:@"Week" used:10 reset:r23 period:7 * 86400 primary:YES];
            TMVerdict *v23 = [TMVerdict verdictFor:w23 now:fixed tolerance:10];
            NSString *hour = [NSString stringWithFormat:TML(@"Use ~%@/hour %@"), TMPct(v23.perHour), TMUntil(r23, fixed)];
            BOOL ok = [v36.headline isEqualToString:day] && [v23.headline isEqualToString:hour];
            printf("%s pace unit at 36h / 23h: %s | %s\n", ok ? "OK" : "FAIL",
                   (v36.headline ?: @"").UTF8String, (v23.headline ?: @"").UTF8String);
            if (!ok) return 1;
        }
        // Missing or null percents add no window and do not crash.
        {
            TMProvider *miss = [TMReaders parseOllamaBalance:@{@"included": @{@"weekly": @{}}} plan:@"pro"];
            TMProvider *null = [TMReaders parseOllamaBalance:@{@"included": @{@"weekly": @{@"remaining_percent": NSNull.null}}} plan:nil];
            BOOL ok = miss.error && !miss.windows.count && null.error && !null.windows.count
                && [miss.error isEqualToString:TML(@"No limits in the Ollama response")]
                && [null.error isEqualToString:miss.error];
            printf("%s ollama missing/null remaining_percent\n", ok ? "OK" : "FAIL");
            if (!ok) return 1;
            TMProvider *kept = [TMReaders parseOllamaBalance:@{@"included": @{@"weekly": @{@"remaining_percent": @40}}} plan:@"pro"];
            BOOL ok2 = !kept.error && kept.windows.count == 1 && fabs(kept.primaryWindow.used - 60) < 0.001;
            printf("%s ollama remaining 40 → used 60\n", ok2 ? "OK" : "FAIL");
            if (!ok2) return 1;
            TMProvider *cNull = [TMReaders parseClaudeUsage:@{@"seven_day": @{@"utilization": NSNull.null}} plan:@"Max 5x"];
            TMProvider *cMiss = [TMReaders parseClaudeUsage:@{@"seven_day": @{}} plan:@"Max 5x"];
            BOOL ok3 = cNull.error && !cNull.windows.count && cMiss.error && !cMiss.windows.count
                && [cNull.error isEqualToString:TML(@"Unrecognized Claude limits response")];
            printf("%s claude null/missing utilization\n", ok3 ? "OK" : "FAIL");
            if (!ok3) return 1;
            TMProvider *cOk = [TMReaders parseClaudeUsage:@{@"seven_day": @{@"utilization": @12.5}} plan:@"Max"];
            BOOL ok4 = !cOk.error && fabs(cOk.primaryWindow.used - 12.5) < 0.001;
            printf("%s claude utilization 12.5\n", ok4 ? "OK" : "FAIL");
            if (!ok4) return 1;
        }
        // plans.json: a ladder of strings, and a provider entry that is not an object.
        {
            NSArray *strings = [TMPlanAdvisor validLadder:@[@"Max 5x"]];
            NSArray *entry = [TMPlanAdvisor validLadder:@"x"];
            NSArray *okLadder = [TMPlanAdvisor validLadder:@[@{@"name": @"Max 5x", @"price": @100, @"capacity": @5}]];
            BOOL ok = strings == nil && entry == nil && okLadder.count == 1
                && [okLadder[0][@"name"] isEqualToString:@"Max 5x"];
            printf("%s plans.json invalid ladder\n", ok ? "OK" : "FAIL");
            if (!ok) return 1;
        }
        // A sample six days before the reset is not that period's final; 30 minutes before is.
        {
            double reset = 1700000000, week = 7 * 86400.0;
            BOOL far = [TMHistory sampleAt:reset - 6 * 86400 closesPeriodEndingAt:reset period:week];
            BOOL near = [TMHistory sampleAt:reset - 30 * 60 closesPeriodEndingAt:reset period:week];
            BOOL ok = !far && near;
            printf("%s history close window: 6d=%d 30min=%d\n", ok ? "OK" : "FAIL", far, near);
            if (!ok) return 1;
        }
        // A provider with an error is stale even when fetchedAt is current.
        {
            TMProvider *p = [TMProvider new];
            p.error = @"read failed";
            p.fetchedAt = fixed;
            TMProvider *fresh = [TMProvider new];
            fresh.fetchedAt = fixed;
            TMProvider *old = [TMProvider new];
            old.fetchedAt = [fixed dateByAddingTimeInterval:-(2 * 3600 + 1)];
            BOOL ok = [p isStaleAt:fixed] && ![fresh isStaleAt:fixed] && [old isStaleAt:fixed];
            printf("%s stale when error is set\n", ok ? "OK" : "FAIL");
            if (!ok) return 1;
        }
        // Samples: a temporary support folder, never the user's.
        {
            long long mid = tmMidMonth();
            NSDate *reset = [NSDate dateWithTimeIntervalSince1970:mid + 2 * 86400];
            NSTimeInterval period = 5 * 86400.0;
            NSDate *early = [NSDate dateWithTimeIntervalSince1970:mid - 86400];
            NSDate *late = [NSDate dateWithTimeIntervalSince1970:mid + 86400];
            tmFreshSupport(@"round");
            [TMHistory recordProvider:tmProv(@"grok", 21.5, reset, period, late, nil)];
            [TMHistory recordProvider:tmProv(@"grok", 4.25, reset, period, early, nil)];
            NSArray<TMSample *> *ss = [TMSamples samplesForKey:@"grok" reset:reset period:period];
            BOOL ok = ss.count == 2
                && fabs(ss[0].at - early.timeIntervalSince1970) < 0.01 && fabs(ss[0].used - 4.25) < 0.001
                && fabs(ss[1].at - late.timeIntervalSince1970) < 0.01 && fabs(ss[1].used - 21.5) < 0.001;
            printf("%s samples round-trip: %lu\n", ok ? "OK" : "FAIL", (unsigned long)ss.count);
            if (!ok) return 1;
        }
        {
            long long mid = tmMidMonth();
            NSDate *reset = [NSDate dateWithTimeIntervalSince1970:mid + 2 * 86400];
            NSTimeInterval period = 5 * 86400.0;
            NSDate *at = [NSDate dateWithTimeIntervalSince1970:mid];
            tmFreshSupport(@"reject");
            [TMSamples recordProvider:tmProv(@"grok", 10, reset, period, at, @"read failed")];
            [TMHistory recordProvider:tmProv(@"grok", 11, reset, period, at, @"read failed")];
            [TMSamples recordProvider:tmProv(@"grok", 12, reset, 0, at, nil)];
            [TMSamples recordProvider:tmProv(@"grok", 13, nil, period, at, nil)];
            [TMSamples recordProvider:tmProv(@"Grok", 14, reset, period, at, nil)];
            [TMSamples recordProvider:tmProv(@"grok!", 15, reset, period, at, nil)];
            NSUInteger n = [TMSamples samplesForKey:@"grok" reset:reset period:period].count
                + [TMSamples samplesForKey:@"grok!" reset:reset period:period].count
                + [TMSamples samplesForKey:@"Grok" reset:reset period:period].count;
            printf("%s samples rejected (error, period, key): %lu\n", n == 0 ? "OK" : "FAIL", (unsigned long)n);
            if (n != 0) return 1;
        }
        {
            long long mid = tmMidMonth();
            NSDate *reset = [NSDate dateWithTimeIntervalSince1970:mid + 120];
            NSDate *at = [NSDate dateWithTimeIntervalSince1970:mid], *late = [NSDate dateWithTimeIntervalSince1970:mid + 180];
            NSTimeInterval period = 7 * 86400.0;
            NSString *dir = tmFreshSupport(@"past-reset");
            [TMHistory recordProvider:tmProv(@"grok", 82, reset, period, at, nil)];
            [TMHistory recordProvider:tmProv(@"grok", 1, reset, period, reset, nil)];
            [TMHistory recordProvider:tmProv(@"grok", 0, reset, period, late, nil)];
            [TMSamples recordProvider:tmProv(@"grok", 0, reset, period, late, nil)];
            NSString *csv = [NSString stringWithContentsOfFile:[dir stringByAppendingPathComponent:tmMonthFile(at)] encoding:NSUTF8StringEncoding error:nil] ?: @"";
            NSUInteger rows = 0; for (NSString *row in [csv componentsSeparatedByString:@"\n"]) if (row.length) rows++;
            [TMHistory recordProvider:tmProv(@"grok", 5, [reset dateByAddingTimeInterval:period], period, [late dateByAddingTimeInterval:60], nil)];
            NSArray<NSNumber *> *f = [TMHistory finalsForKey:@"grok"];
            BOOL ok = rows == 1 && f.count == 1 && fabs(f[0].doubleValue - 82) < 0.001;
            printf("%s past reset keeps the closing sample: rows=%lu\n", ok ? "OK" : "FAIL", (unsigned long)rows);
            if (!ok) return 1;
        }
        {
            TMSample *good = [TMSamples parseLine:@"1700000000,grok,12.50,1700604800,604800" key:@"grok"];
            BOOL bad = [TMSamples parseLine:@"nope" key:@"grok"]
                || [TMSamples parseLine:@"1,grok,10,2" key:@"grok"]
                || [TMSamples parseLine:@"1,grok,10,2,3,extra" key:@"grok"]
                || [TMSamples parseLine:@"1700000000,kimi,12.5,1700604800,604800" key:@"grok"]
                || [TMSamples parseLine:@"1700000000,grok,NaN,1700604800,604800" key:@"grok"]
                || [TMSamples parseLine:@"1700000000,grok,abc,1700604800,604800" key:@"grok"]
                || [TMSamples parseLine:@"1700000000,grok,100.01,1700604800,604800" key:@"grok"]
                || [TMSamples parseLine:@"1700000000,grok,-1,1700604800,604800" key:@"grok"];
            BOOL ok = good && fabs(good.at - 1700000000) < 0.01 && fabs(good.used - 12.5) < 0.001 && !bad;
            printf("%s parseLine rejects malformed rows\n", ok ? "OK" : "FAIL");
            if (!ok) return 1;
        }
        {
            long long mid = tmMidMonth();
            long long R = mid + 2 * 86400, P = 5 * 86400, start = R - P;
            NSString *dir = tmFreshSupport(@"window");
            NSString *body = [NSString stringWithFormat:
                @"%lld,grok,10,%lld,%lld\n%lld,grok,91,%lld,%lld\n%lld,grok,77,%lld,%lld\n%lld,grok,96,%lld,%lld\n",
                mid, R, P, start - 3600, R, P, R + 3600, R, P,
                // Inside the window by time, but it reported the previous period's reset (drifted reset).
                start + 1800, start + 3600, P];
            // Same service and reset, another window length (Kimi falling back from month to week).
            body = [body stringByAppendingFormat:@"%lld,grok,55,%lld,%lld\n", mid + 60, R, P * 4];
            [body writeToFile:[dir stringByAppendingPathComponent:tmMonthFile([NSDate dateWithTimeIntervalSince1970:mid])]
                   atomically:YES encoding:NSUTF8StringEncoding error:nil];
            [[NSString stringWithFormat:@"%lld,grok,33,%lld,%lld\n", mid, R, P]
                writeToFile:[dir stringByAppendingPathComponent:@"samples-2020-01.csv"]
                 atomically:YES encoding:NSUTF8StringEncoding error:nil];
            NSArray<TMSample *> *ss = [TMSamples samplesForKey:@"grok"
                                                        reset:[NSDate dateWithTimeIntervalSince1970:R]
                                                       period:P];
            BOOL ok = ss.count == 1 && fabs(ss[0].used - 10) < 0.001;
            printf("%s samples outside the window: %lu\n", ok ? "OK" : "FAIL", (unsigned long)ss.count);
            if (!ok) return 1;
        }
        {
            // A damaged row (not UTF-8) hides only itself, not the rest of the month.
            long long mid = tmMidMonth();
            long long R = mid + 2 * 86400, P = 5 * 86400;
            NSString *dir = tmFreshSupport(@"utf8");
            NSMutableData *d = [NSMutableData data];
            [d appendData:[[NSString stringWithFormat:@"%lld,grok,10,%lld,%lld\n", mid, R, P] dataUsingEncoding:NSUTF8StringEncoding]];
            const char junk[] = {(char)0xFF, (char)0xFE, ',', 'g', '\n'};
            [d appendBytes:junk length:sizeof junk];
            [d appendData:[[NSString stringWithFormat:@"%lld,grok,20,%lld,%lld\n", mid + 60, R, P] dataUsingEncoding:NSUTF8StringEncoding]];
            [d writeToFile:[dir stringByAppendingPathComponent:tmMonthFile([NSDate dateWithTimeIntervalSince1970:mid])] atomically:YES];
            NSArray<TMSample *> *ss = [TMSamples samplesForKey:@"grok" reset:[NSDate dateWithTimeIntervalSince1970:R] period:P];
            BOOL ok = ss.count == 2 && fabs(ss[1].used - 20) < 0.001;
            printf("%s a non-UTF-8 row hides only itself: %lu\n", ok ? "OK" : "FAIL", (unsigned long)ss.count);
            if (!ok) return 1;
        }
        {
            // A row cut short by an earlier failed write does not swallow the next sample.
            long long mid = tmMidMonth();
            long long R = mid + 2 * 86400, P = 5 * 86400;
            NSString *dir = tmFreshSupport(@"cut");
            NSDate *at = [NSDate dateWithTimeIntervalSince1970:mid];
            [[NSString stringWithFormat:@"%lld,gr", mid - 60]
                writeToFile:[dir stringByAppendingPathComponent:tmMonthFile(at)] atomically:YES encoding:NSUTF8StringEncoding error:nil];
            [TMSamples recordProvider:tmProv(@"grok", 30, [NSDate dateWithTimeIntervalSince1970:R], P, at, nil)];
            NSArray<TMSample *> *ss = [TMSamples samplesForKey:@"grok" reset:[NSDate dateWithTimeIntervalSince1970:R] period:P];
            BOOL ok = ss.count == 1 && fabs(ss[0].used - 30) < 0.001;
            printf("%s a cut-short row does not swallow the next sample: %lu\n", ok ? "OK" : "FAIL", (unsigned long)ss.count);
            if (!ok) return 1;
        }
        {
            // Two app instances at once: 8 processes x 200 rows, none lost or overwritten.
            long long mid = tmMidMonth();
            NSString *dir = tmFreshSupport(@"procs");
            NSString *me = NSProcessInfo.processInfo.arguments.firstObject;
            NSMutableArray<NSTask *> *tasks = [NSMutableArray array];
            for (int k = 0; k < 8; k++) {
                NSTask *task = [NSTask new];
                task.executableURL = [NSURL fileURLWithPath:me];
                task.arguments = @[@"--append-child", dir, @"200", [NSString stringWithFormat:@"%lld", mid]];
                if (![task launchAndReturnError:nil]) { printf("FAIL cannot start append child\n"); return 1; }
                [tasks addObject:task];
            }
            for (NSTask *task in tasks) [task waitUntilExit];
            NSString *text = [NSString stringWithContentsOfFile:[dir stringByAppendingPathComponent:tmMonthFile([NSDate dateWithTimeIntervalSince1970:mid])]
                                                       encoding:NSUTF8StringEncoding error:nil];
            NSUInteger rows = 0, good = 0;
            for (NSString *row in [text componentsSeparatedByString:@"\n"]) {
                if (!row.length) continue;
                rows++;
                if ([TMSamples parseLine:row key:@"grok"]) good++;
            }
            BOOL ok = rows == 1600 && good == 1600;
            printf("%s concurrent appends from 8 processes: %lu rows, %lu valid\n", ok ? "OK" : "FAIL",
                   (unsigned long)rows, (unsigned long)good);
            if (!ok) return 1;
        }
        {
            long long mid = tmMidMonth();
            long long R = mid + 2 * 86400, P = 5 * 86400, start = R - P;
            NSString *dir = tmFreshSupport(@"cap");
            NSMutableString *csv = [NSMutableString string];
            for (int i = 0; i < 500; i++) {
                long long at = start + (R - start) * i / 499;
                [csv appendFormat:@"%lld,grok,%.2f,%lld,%lld\n", at, 100.0 * i / 499.0, R, P];
            }
            [csv writeToFile:[dir stringByAppendingPathComponent:tmMonthFile([NSDate dateWithTimeIntervalSince1970:mid])]
                  atomically:YES encoding:NSUTF8StringEncoding error:nil];
            NSArray<TMSample *> *ss = [TMSamples samplesForKey:@"grok"
                                                        reset:[NSDate dateWithTimeIntervalSince1970:R]
                                                       period:P];
            BOOL ok = ss.count == 400
                && fabs(ss.firstObject.at - start) < 1 && fabs(ss.firstObject.used - 0) < 0.001
                && fabs(ss.lastObject.at - R) < 1 && fabs(ss.lastObject.used - 100) < 0.001;
            printf("%s samples capped at 400: %lu\n", ok ? "OK" : "FAIL", (unsigned long)ss.count);
            if (!ok) return 1;
        }
        {
            NSString *dir = tmFreshSupport(@"prune");
            NSCalendar *cal = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
            cal.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
            NSDate *now = [NSDate date];
            NSDateComponents *cur = [cal components:NSCalendarUnitYear | NSCalendarUnitMonth fromDate:now];
            cur.day = 1; cur.hour = 0; cur.minute = 0; cur.second = 0;
            NSDate *curMonth = [cal dateFromComponents:cur];
            NSDate *keepMonth = [cal dateByAddingUnit:NSCalendarUnitMonth value:-2 toDate:curMonth options:0];
            NSDate *dropMonth = [cal dateByAddingUnit:NSCalendarUnitMonth value:-3 toDate:curMonth options:0];
            NSString *keepName = tmMonthFile(keepMonth), *dropName = tmMonthFile(dropMonth);
            [@"old\n" writeToFile:[dir stringByAppendingPathComponent:dropName] atomically:YES encoding:NSUTF8StringEncoding error:nil];
            [@"mid\n" writeToFile:[dir stringByAppendingPathComponent:keepName] atomically:YES encoding:NSUTF8StringEncoding error:nil];
            [@"keep\n" writeToFile:[dir stringByAppendingPathComponent:@"samples-notes.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
            [@"x\n" writeToFile:[dir stringByAppendingPathComponent:@"other.csv"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
            NSString *keepPath = [dir stringByAppendingPathComponent:keepName];
            NSString *hist = [dir stringByAppendingPathComponent:@"history.json"];
            NSData *histBody = [@"{}\n" dataUsingEncoding:NSUTF8StringEncoding];
            [histBody writeToFile:hist atomically:YES];
            NSFileManager *fm = NSFileManager.defaultManager;
            [fm setAttributes:@{NSFilePosixPermissions: @0644} ofItemAtPath:keepPath error:nil];
            [fm setAttributes:@{NSFilePosixPermissions: @0644} ofItemAtPath:hist error:nil];
            (void)[TMPlanAdvisor supportDirectory];
            BOOL histTight = ([[fm attributesOfItemAtPath:hist error:nil][NSFilePosixPermissions] unsignedShortValue] & 0777) == 0600
                && [[NSData dataWithContentsOfFile:hist] isEqualToData:histBody];
            NSDate *reset = [now dateByAddingTimeInterval:2 * 86400];
            [TMHistory recordProvider:tmProv(@"grok", 12, reset, 7 * 86400.0, now, nil)];
            BOOL ok = ![fm fileExistsAtPath:[dir stringByAppendingPathComponent:dropName]]
                && [[NSString stringWithContentsOfFile:keepPath encoding:NSUTF8StringEncoding error:nil] isEqualToString:@"mid\n"]
                && ([[fm attributesOfItemAtPath:keepPath error:nil][NSFilePosixPermissions] unsignedShortValue] & 0777) == 0600 && histTight
                && [fm fileExistsAtPath:[dir stringByAppendingPathComponent:@"samples-notes.txt"]]
                && [fm fileExistsAtPath:[dir stringByAppendingPathComponent:@"other.csv"]]
                && [fm fileExistsAtPath:[dir stringByAppendingPathComponent:tmMonthFile(now)]]
                && [TMSamples samplesForKey:@"grok" reset:reset period:7 * 86400.0].count == 1;
            printf("%s samples prune keeps two months: %s\n", ok ? "OK" : "FAIL", dropName.UTF8String);
            if (!ok) return 1;
        }
        // Alerts: once per kind per period. No notification center.
        {
            NSDate *now = [NSDate dateWithTimeIntervalSince1970:1700000000];
            NSTimeInterval period = 7 * 86400.0;
            NSDate *reset = [now dateByAddingTimeInterval:4 * 86400];
            TMProvider *p = tmProv(@"claude", 70, reset, period, now, nil);
            TMVerdict *over = [TMVerdict verdictFor:p.primaryWindow now:now tolerance:10];
            NSDictionary *rec = nil;
            NSArray *first = [TMAlerts alertsForProvider:p verdict:over now:now record:nil newRecord:&rec];
            NSDictionary *again = nil;
            NSArray *second = [TMAlerts alertsForProvider:p verdict:over now:now record:rec newRecord:&again];
            BOOL ok = over.state == TMStateOver && !over.strong
                && [first isEqualToArray:@[@"over"]] && second.count == 0
                && [rec[@"over"] boolValue] && ![rec[@"strong"] boolValue]
                && [again[@"over"] boolValue]
                && fabs([rec[@"reset"] doubleValue] - reset.timeIntervalSince1970) < 0.5
                && fabs([rec[@"period"] doubleValue] - period) < 0.5;
            printf("%s alert over, once\n", ok ? "OK" : "FAIL");
            if (!ok) return 1;

            TMProvider *pOk = tmProv(@"claude", 43, reset, period, now, nil);
            TMVerdict *okv = [TMVerdict verdictFor:pOk.primaryWindow now:now tolerance:10];
            NSDictionary *quiet = nil;
            NSArray *none = [TMAlerts alertsForProvider:pOk verdict:okv now:now record:nil newRecord:&quiet];
            NSDictionary *mid = nil;
            NSArray *left = [TMAlerts alertsForProvider:pOk verdict:okv now:now record:rec newRecord:&mid];
            NSDictionary *back = nil;
            NSArray *re = [TMAlerts alertsForProvider:p verdict:over now:now record:mid newRecord:&back];
            BOOL round = okv.state == TMStateOk && !okv.strong && none.count == 0 && quiet == nil
                && left.count == 0 && [mid[@"over"] boolValue] && re.count == 0;
            printf("%s alert over, then ok, then over: no second notice\n", round ? "OK" : "FAIL");
            if (!round) return 1;

            NSDate *shift = [reset dateByAddingTimeInterval:3600];
            TMProvider *pShift = tmProv(@"claude", 70, shift, period, now, nil);
            TMVerdict *overS = [TMVerdict verdictFor:pShift.primaryWindow now:now tolerance:10];
            NSDictionary *held = nil;
            NSArray *drift = [TMAlerts alertsForProvider:pShift verdict:overS now:now record:rec newRecord:&held];
            BOOL same = overS.state == TMStateOver && drift.count == 0 && [held[@"over"] boolValue];
            printf("%s alert same period when the reset moves by 1h\n", same ? "OK" : "FAIL");
            if (!same) return 1;

            NSDate *next = [reset dateByAddingTimeInterval:period];
            TMProvider *pNext = tmProv(@"claude", 70, next, period, now, nil);
            TMVerdict *overN = [TMVerdict verdictFor:pNext.primaryWindow now:now tolerance:10];
            NSDictionary *fresh = nil;
            NSArray *more = [TMAlerts alertsForProvider:pNext verdict:overN now:now record:rec newRecord:&fresh];
            BOOL anew = overN.state == TMStateOver && [more isEqualToArray:@[@"over"]]
                && [fresh[@"over"] boolValue]
                && fabs([fresh[@"reset"] doubleValue] - next.timeIntervalSince1970) < 0.5;
            printf("%s alert new period notifies over again\n", anew ? "OK" : "FAIL");
            if (!anew) return 1;
        }
        {
            NSDate *now = [NSDate dateWithTimeIntervalSince1970:1700000000];
            NSTimeInterval period = 7 * 86400.0;
            NSDate *reset = [now dateByAddingTimeInterval:3 * 3600];
            TMProvider *p = tmProv(@"grok", 24, reset, period, now, nil);
            TMVerdict *v = [TMVerdict verdictFor:p.primaryWindow now:now tolerance:10];
            NSDictionary *rec = nil;
            NSArray *first = [TMAlerts alertsForProvider:p verdict:v now:now record:nil newRecord:&rec];
            NSDictionary *again = nil;
            NSArray *second = [TMAlerts alertsForProvider:p verdict:v now:now record:rec newRecord:&again];
            BOOL ok = v.strong && v.state == TMStateUnder
                && [first isEqualToArray:@[@"strong"]] && second.count == 0
                && [rec[@"strong"] boolValue] && ![rec[@"over"] boolValue]
                && [again[@"strong"] boolValue];
            printf("%s alert strong, once\n", ok ? "OK" : "FAIL");
            if (!ok) return 1;

            // Over already sent this period, then the pace drops into strong: the other flag stays.
            TMProvider *hot = tmProv(@"grok", 100, reset, period, now, nil);
            TMVerdict *ov = [TMVerdict verdictFor:hot.primaryWindow now:now tolerance:10];
            NSDictionary *both = nil;
            NSArray *sentOver = [TMAlerts alertsForProvider:hot verdict:ov now:now record:nil newRecord:&both];
            NSDictionary *kept = nil;
            NSArray *sentStrong = [TMAlerts alertsForProvider:p verdict:v now:now record:both newRecord:&kept];
            BOOL pair = ov.state == TMStateOver && !ov.strong
                && [sentOver isEqualToArray:@[@"over"]] && [sentStrong isEqualToArray:@[@"strong"]]
                && [kept[@"over"] boolValue] && [kept[@"strong"] boolValue];
            printf("%s alert over and strong are separate flags\n", pair ? "OK" : "FAIL");
            if (!pair) return 1;
        }
        {
            NSDate *now = [NSDate dateWithTimeIntervalSince1970:1700000000];
            NSTimeInterval period = 7 * 86400.0;
            NSDate *reset = [now dateByAddingTimeInterval:4 * 86400];
            TMVerdict *over = [TMVerdict new];
            over.state = TMStateOver;
            NSDictionary *prior = @{ @"reset": @(reset.timeIntervalSince1970), @"period": @(period),
                                     @"over": @NO, @"strong": @NO };
            TMProvider *bad = tmProv(@"claude", 70, reset, period, now, @"read failed");
            NSDictionary *out1 = nil;
            NSArray *e1 = [TMAlerts alertsForProvider:bad verdict:over now:now record:prior newRecord:&out1];
            TMProvider *old = tmProv(@"claude", 70, reset, period, [now dateByAddingTimeInterval:-(2 * 3600 + 1)], nil);
            NSDictionary *out2 = nil;
            NSArray *e2 = [TMAlerts alertsForProvider:old verdict:over now:now record:prior newRecord:&out2];
            BOOL ok = [bad isStaleAt:now] && [old isStaleAt:now]
                && e1.count == 0 && [out1 isEqualToDictionary:prior]
                && e2.count == 0 && [out2 isEqualToDictionary:prior];
            printf("%s alert stale sends nothing\n", ok ? "OK" : "FAIL");
            if (!ok) return 1;

            TMProvider *nr = [TMProvider new];
            nr.key = @"claude"; nr.fetchedAt = now;
            nr.windows = @[[TMWindow label:@"Week" used:70 reset:nil period:period primary:YES]];
            NSDictionary *out3 = nil;
            NSArray *e3 = [TMAlerts alertsForProvider:nr verdict:over now:now record:prior newRecord:&out3];
            TMProvider *empty = tmProv(@"claude", 70, nil, period, now, nil);
            NSDictionary *out4 = nil;
            NSArray *e4 = [TMAlerts alertsForProvider:empty verdict:over now:now record:prior newRecord:&out4];
            BOOL bare = nr.primaryWindow.resetAt == nil && empty.primaryWindow == nil
                && e3.count == 0 && [out3 isEqualToDictionary:prior]
                && e4.count == 0 && [out4 isEqualToDictionary:prior];
            printf("%s alert without a reset or a window sends nothing\n", bare ? "OK" : "FAIL");
            if (!bare) return 1;
        }
        // A hand-edited record with values of another type counts as nothing sent, without throwing.
        {
            NSDate *now = [NSDate dateWithTimeIntervalSince1970:1700000000];
            NSDate *reset = [now dateByAddingTimeInterval:4 * 86400];
            TMProvider *p = tmProv(@"claude", 70, reset, 7 * 86400.0, now, nil);
            TMVerdict *v = [TMVerdict verdictFor:p.primaryWindow now:now tolerance:10];
            NSDictionary *junk = @{ @"reset": @(reset.timeIntervalSince1970), @"period": @(7 * 86400.0),
                                    @"over": @[@1], @"strong": @{} };
            NSDictionary *out = nil;
            NSArray *k = [TMAlerts alertsForProvider:p verdict:v now:now record:junk newRecord:&out];
            BOOL ok = [k isEqualToArray:@[@"over"]] && [out[@"over"] isKindOfClass:NSNumber.class];
            printf("%s alert record of the wrong type does not throw\n", ok ? "OK" : "FAIL");
            if (!ok) return 1;
        }
        // Alerts persist through the defaults: a restart in the same period sends nothing again.
        {
            NSString *suite = [NSString stringWithFormat:@"tm-logic-alerts-%d", (int)NSProcessInfo.processInfo.processIdentifier];
            NSUserDefaults *d1 = [[NSUserDefaults alloc] initWithSuiteName:suite];
            [d1 removePersistentDomainForName:suite];
            NSDate *now = [NSDate date];
            TMProvider *p = tmProv(@"claude", 70, [now dateByAddingTimeInterval:4 * 86400], 7 * 86400.0, now, nil);
            TMProvider *q = tmProv(@"kimi", 43, [now dateByAddingTimeInterval:4 * 86400], 7 * 86400.0, now, nil);
            NSDictionary *a = [TMAlerts alertsForProviders:@[p, q] tolerance:10 now:now defaults:d1];
            [d1 synchronize];
            NSUserDefaults *d2 = [[NSUserDefaults alloc] initWithSuiteName:suite];
            NSDictionary *b = [TMAlerts alertsForProviders:@[p, q] tolerance:10 now:now defaults:d2];
            NSDictionary *stored = [d2 dictionaryForKey:@"alerts.sent"];
            BOOL ok = [a isEqualToDictionary:@{@"claude": @[@"over"]}] && b.count == 0
                && [stored[@"claude|Week"][@"over"] boolValue] && stored[@"claude"] == nil
                && stored[@"kimi"] == nil && stored[@"kimi|Week"] == nil;
            [d2 removePersistentDomainForName:suite];
            printf("%s alert record persists across a restart\n", ok ? "OK" : "FAIL");
            if (!ok) return 1;
        }
        // Month's record stays when the primary becomes Week, and is still there on the way back.
        // A legacy plain key is adopted once for the current primary, then the other window is its own.
        {
            NSString *suite = [NSString stringWithFormat:@"tm-logic-alerts-win-%d", (int)NSProcessInfo.processInfo.processIdentifier];
            NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:suite];
            [d removePersistentDomainForName:suite];
            NSDate *now = [NSDate dateWithTimeIntervalSince1970:1700000000];
            NSTimeInterval monthP = 30 * 86400.0, weekP = 7 * 86400.0;
            NSDate *monthReset = [now dateByAddingTimeInterval:20 * 86400];
            NSDate *weekReset = [now dateByAddingTimeInterval:4 * 86400];
            TMProvider *(^mk)(NSString *, double, NSDate *, NSTimeInterval) = ^(NSString *label, double used, NSDate *reset, NSTimeInterval period) {
                TMProvider *p = [TMProvider new];
                p.key = @"kimi";
                p.fetchedAt = now;
                p.windows = @[[TMWindow label:label used:used reset:reset period:period primary:YES]];
                return p;
            };
            TMProvider *month = mk(@"Month", 90, monthReset, monthP);
            TMProvider *week = mk(@"Week", 70, weekReset, weekP);
            TMVerdict *mv = [TMVerdict verdictFor:month.primaryWindow now:now tolerance:10];
            TMVerdict *wv = [TMVerdict verdictFor:week.primaryWindow now:now tolerance:10];
            NSDictionary *other = @{ @"reset": @(weekReset.timeIntervalSince1970), @"period": @(weekP),
                                     @"over": @YES, @"strong": @NO };
            [d setObject:@{ @"grok|Week": other } forKey:@"alerts.sent"];
            [d synchronize];
            NSDictionary *a = [TMAlerts alertsForProviders:@[month] tolerance:10 now:now defaults:d];
            NSDictionary *sent = [d dictionaryForKey:@"alerts.sent"];
            BOOL fired = mv.state == TMStateOver && wv.state == TMStateOver
                && [a[@"kimi"] isEqualToArray:@[@"over"]]
                && [sent[@"kimi|Month"][@"over"] boolValue] && sent[@"kimi"] == nil
                && [sent[@"grok|Week"][@"over"] boolValue];
            NSDictionary *b = [TMAlerts alertsForProviders:@[week] tolerance:10 now:now defaults:d];
            sent = [d dictionaryForKey:@"alerts.sent"];
            BOOL switched = [b[@"kimi"] isEqualToArray:@[@"over"]]
                && [sent[@"kimi|Week"][@"over"] boolValue]
                && [sent[@"kimi|Month"][@"over"] boolValue]
                && [sent[@"grok|Week"][@"over"] boolValue];
            NSDictionary *c = [TMAlerts alertsForProviders:@[month] tolerance:10 now:now defaults:d];
            sent = [d dictionaryForKey:@"alerts.sent"];
            BOOL back = c.count == 0 && [sent[@"kimi|Month"][@"over"] boolValue]
                && [sent[@"kimi|Week"][@"over"] boolValue] && sent[@"kimi"] == nil;

            NSString *suiteL = [suite stringByAppendingString:@"-legacy"];
            NSUserDefaults *dL = [[NSUserDefaults alloc] initWithSuiteName:suiteL];
            [dL removePersistentDomainForName:suiteL];
            NSDictionary *legacy = @{ @"reset": @(monthReset.timeIntervalSince1970), @"period": @(monthP),
                                      @"over": @YES, @"strong": @NO };
            [dL setObject:@{ @"kimi": legacy, @"grok|Week": other } forKey:@"alerts.sent"];
            [dL synchronize];
            NSDictionary *m1 = [TMAlerts alertsForProviders:@[month] tolerance:10 now:now defaults:dL];
            NSDictionary *after = [dL dictionaryForKey:@"alerts.sent"];
            BOOL adopted = m1.count == 0 && after[@"kimi"] == nil
                && [after[@"kimi|Month"][@"over"] boolValue]
                && [after[@"grok|Week"][@"over"] boolValue];
            NSDictionary *m2 = [TMAlerts alertsForProviders:@[week] tolerance:10 now:now defaults:dL];
            after = [dL dictionaryForKey:@"alerts.sent"];
            BOOL own = [m2[@"kimi"] isEqualToArray:@[@"over"]]
                && [after[@"kimi|Month"][@"over"] boolValue]
                && [after[@"kimi|Week"][@"over"] boolValue]
                && after[@"kimi"] == nil;
            NSDictionary *m3 = [TMAlerts alertsForProviders:@[month] tolerance:10 now:now defaults:dL];
            after = [dL dictionaryForKey:@"alerts.sent"];
            BOOL still = m3.count == 0 && [after[@"kimi|Month"][@"over"] boolValue];
            // Legacy Month record, first read after the update shows Week: Week does not take it,
            // Month still finds it later (no second "over" for the same Month period).
            NSString *suiteW = [suite stringByAppendingString:@"-legacy-week"];
            NSUserDefaults *dW = [[NSUserDefaults alloc] initWithSuiteName:suiteW];
            [dW removePersistentDomainForName:suiteW];
            [dW setObject:@{ @"kimi": legacy } forKey:@"alerts.sent"];
            [dW synchronize];
            NSDictionary *w1 = [TMAlerts alertsForProviders:@[week] tolerance:10 now:now defaults:dW];
            NSDictionary *aw = [dW dictionaryForKey:@"alerts.sent"];
            BOOL weekOwn = [w1[@"kimi"] isEqualToArray:@[@"over"]] && [aw[@"kimi|Week"][@"over"] boolValue]
                && [aw[@"kimi"][@"over"] boolValue];
            NSDictionary *w2 = [TMAlerts alertsForProviders:@[month] tolerance:10 now:now defaults:dW];
            aw = [dW dictionaryForKey:@"alerts.sent"];
            BOOL monthLater = w2.count == 0 && [aw[@"kimi|Month"][@"over"] boolValue] && aw[@"kimi"] == nil;
            [dW removePersistentDomainForName:suiteW];
            [d removePersistentDomainForName:suite];
            [dL removePersistentDomainForName:suiteL];
            BOOL ok = fired && switched && back && adopted && own && still && weekOwn && monthLater;
            printf("%s alert record per window\n", ok ? "OK" : "FAIL");
            if (!ok) return 1;
        }
        {
            NSString *dir = tmFreshSupport(@"lock");
            [NSFileManager.defaultManager createDirectoryAtPath:[dir stringByAppendingPathComponent:@"alerts.lock"]
                                     withIntermediateDirectories:NO attributes:nil error:nil];
            NSString *suite = [NSString stringWithFormat:@"tm-logic-lock-%d", (int)NSProcessInfo.processInfo.processIdentifier];
            NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:suite];
            [d removePersistentDomainForName:suite];
            NSDate *now = [NSDate date];
            TMProvider *p = tmProv(@"claude", 70, [now dateByAddingTimeInterval:4 * 86400], 7 * 86400.0, now, nil);
            NSDictionary *a = [TMAlerts alertsForProviders:@[p] tolerance:10 now:now defaults:d];
            NSDictionary *stored = [d dictionaryForKey:@"alerts.sent"];
            BOOL produced = [a isEqualToDictionary:@{@"claude": @[@"over"]}]
                && [stored[@"claude|Week"][@"over"] boolValue];
            [d removePersistentDomainForName:suite];
            printf("%s alert lock unavailable still decides\n", produced ? "OK" : "FAIL");
            if (!produced) return 1;
        }
        {
            NSString *suite = [NSString stringWithFormat:@"tm-logic-notes-%d", (int)NSProcessInfo.processInfo.processIdentifier];
            NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:suite];
            [d removePersistentDomainForName:suite];
            [d setBool:NO forKey:@"notifications"];
            NSDate *now = [NSDate date];
            TMProvider *p = tmProv(@"claude", 70, [now dateByAddingTimeInterval:4 * 86400], 7 * 86400.0, now, nil);
            NSDictionary *a = [TMAlerts alertsForProviders:@[p] tolerance:10 now:now defaults:d];
            BOOL off = a.count == 0 && [d dictionaryForKey:@"alerts.sent"] == nil;
            [d removePersistentDomainForName:suite];
            printf("%s alert switch off records nothing\n", off ? "OK" : "FAIL");
            if (!off) return 1;
        }
        {
            BOOL it = TMItalian();
            NSString *push = [NSString stringWithFormat:TML(@"%@ · push hard"), @"Grok"];
            NSString *over = [NSString stringWithFormat:TML(@"%@ · Overmaxing"), @"Grok"];
            BOOL ok = [TML(@"Notifications") isEqualToString:(it ? @"Notifiche" : @"Notifications")]
                && [over isEqualToString:@"Grok · Overmaxing"]
                && [push isEqualToString:(it ? @"Grok · spingi forte" : @"Grok · push hard")];
            printf("%s alert strings\n", ok ? "OK" : "FAIL");
            if (!ok) return 1;
        }
        // status.json: raw windows round-trip; `note` stays out of the file.
        {
            NSDate *now = [NSDate dateWithTimeIntervalSince1970:1700000000];
            TMProvider *p = [TMProvider new];
            p.key = @"grok";
            p.name = @"Grok";
            p.plan = @"SuperGrok";
            p.note = @"kimi/code split";
            p.warning = @"Renew the login";
            p.fetchedAt = now;
            p.windows = @[
                [TMWindow label:@"Week" used:56 reset:[NSDate dateWithTimeIntervalSince1970:1700604800] period:604800 primary:YES],
                [TMWindow label:@"5 hours" used:12.5 reset:[NSDate dateWithTimeIntervalSince1970:1700018000] period:18000 primary:NO],
            ];
            NSDictionary *snap = [TMStatus snapshotForProviders:@[p] tolerance:10 now:now];
            NSData *data = [NSJSONSerialization dataWithJSONObject:snap options:0 error:nil];
            NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
            NSDictionary *back = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
            NSArray *ps = [TMStatus providersFromSnapshot:back];
            TMProvider *q = ps.firstObject;
            TMWindow *a = q.windows.firstObject, *b = q.windows.count > 1 ? q.windows[1] : nil;
            BOOL same = ps.count == 1 && q.note == nil && q.error == nil
                && [q.key isEqualToString:@"grok"] && [q.name isEqualToString:@"Grok"]
                && [q.plan isEqualToString:@"SuperGrok"] && [q.warning isEqualToString:@"Renew the login"]
                && fabs(q.fetchedAt.timeIntervalSince1970 - 1700000000) < 0.001
                && q.windows.count == 2
                && [a.label isEqualToString:@"Week"] && fabs(a.used - 56) < 0.001 && a.primary
                && fabs(a.resetAt.timeIntervalSince1970 - 1700604800) < 0.001 && fabs(a.period - 604800) < 0.001
                && [b.label isEqualToString:@"5 hours"] && fabs(b.used - 12.5) < 0.001 && !b.primary
                && fabs(b.resetAt.timeIntervalSince1970 - 1700018000) < 0.001 && fabs(b.period - 18000) < 0.001
                && [snap[@"version"] isEqual:@1] && llround([snap[@"generatedAt"] doubleValue]) == 1700000000
                && fabs([snap[@"tolerance"] doubleValue] - 10) < 0.001
                && text && ![text containsString:@"kimi/code split"]
                && [snap[@"providers"][0][@"error"] isKindOfClass:NSNull.class];
            printf("%s status snapshot round-trip\n", same ? "OK" : "FAIL");
            if (!same) return 1;
            NSDictionary *prov = [snap[@"providers"] isKindOfClass:NSArray.class] ? snap[@"providers"][0] : nil;
            NSArray *ws = [prov[@"windows"] isKindOfClass:NSArray.class] ? prov[@"windows"] : nil;
            BOOL keys = tmSameKeys(snap, @[@"generatedAt", @"providers", @"tolerance", @"version"])
                && tmSameKeys(prov, @[@"error", @"fetchedAt", @"key", @"name", @"plan", @"warning", @"windows"])
                && ws.count == 2
                && tmSameKeys(ws[0], @[@"label", @"period", @"primary", @"resetAt", @"used"])
                && tmSameKeys(ws[1], @[@"label", @"period", @"primary", @"resetAt", @"used"])
                && ws[0][@"primary"] == (id)kCFBooleanTrue && ws[1][@"primary"] == (id)kCFBooleanFalse;
            printf("%s status snapshot keys\n", keys ? "OK" : "FAIL");
            if (!keys) return 1;
        }
        // Three hours later the read is stale and the app counts as stopped; a minute later it does not.
        // used 58 sits inside ±10 and outside ±5, so the verdict only matches if tolerance is read back.
        {
            NSDate *gen = [NSDate dateWithTimeIntervalSince1970:1700000000];
            NSTimeInterval period = 7 * 86400.0;
            TMProvider *p = [TMProvider new];
            p.key = @"grok";
            p.name = @"Grok";
            p.plan = @"SuperGrok";
            p.fetchedAt = gen;
            p.windows = @[
                [TMWindow label:@"5 hours" used:10 reset:[gen dateByAddingTimeInterval:18000] period:18000 primary:NO],
                [TMWindow label:@"Week" used:58 reset:[gen dateByAddingTimeInterval:period / 2] period:period primary:YES],
            ];
            NSDictionary *snap = [TMStatus snapshotForProviders:@[p] tolerance:5 now:gen];
            NSDictionary *old = [TMStatus reportFromSnapshot:snap now:[gen dateByAddingTimeInterval:3 * 3600]];
            NSDate *soon = [gen dateByAddingTimeInterval:60];
            NSDictionary *fresh = [TMStatus reportFromSnapshot:snap now:soon];
            TMVerdict *v = [TMVerdict verdictFor:p.primaryWindow now:soon tolerance:5];
            NSString *want = @"unknown";
            switch (v.state) {
                case TMStateUnder: want = @"under"; break;
                case TMStateOk:    want = @"ok"; break;
                case TMStateOver:  want = @"over"; break;
                default: break;
            }
            NSDictionary *op = [old[@"providers"] isKindOfClass:NSArray.class] ? old[@"providers"][0] : nil;
            NSDictionary *fp = [fresh[@"providers"] isKindOfClass:NSArray.class] ? fresh[@"providers"][0] : nil;
            NSDictionary *fv = [fp[@"verdict"] isKindOfClass:NSDictionary.class] ? fp[@"verdict"] : nil;
            BOOL aged = [op[@"stale"] isKindOfClass:NSNumber.class] && [op[@"stale"] boolValue]
                && llround([old[@"age"] doubleValue]) == 10800
                && old[@"appRunning"] == (id)kCFBooleanFalse;
            BOOL live = fp[@"stale"] == (id)kCFBooleanFalse
                && fresh[@"appRunning"] == (id)kCFBooleanTrue
                && llround([fresh[@"age"] doubleValue]) == 60
                && [fv[@"state"] isEqualToString:want]
                && fabs([fv[@"used"] doubleValue] - 58) < 0.001
                && fabs([fv[@"expected"] doubleValue] - v.expected) < 0.001
                && fv[@"strong"] == (v.strong ? (id)kCFBooleanTrue : (id)kCFBooleanFalse);
            BOOL keys = tmSameKeys(fresh, @[@"age", @"appRunning", @"generatedAt", @"now", @"providers", @"tolerance", @"version"])
                && tmSameKeys(fp, @[@"error", @"fetchedAt", @"key", @"name", @"plan", @"stale", @"verdict", @"warning", @"windows"]);
            BOOL ok = aged && live && keys && v.state == TMStateOver;
            printf("%s status report age, stale, verdict\n", ok ? "OK" : "FAIL");
            if (!ok) return 1;
        }
        // No window → null verdict. A window too young to project → null, and the document still encodes.
        {
            NSDate *now = [NSDate dateWithTimeIntervalSince1970:1700000000];
            TMProvider *bare = [TMProvider new];
            bare.key = @"ollama";
            bare.name = @"Ollama";
            bare.fetchedAt = now;
            TMProvider *early = [TMProvider new];
            early.key = @"kimi";
            early.name = @"Kimi";
            early.fetchedAt = now;
            early.windows = @[[TMWindow label:@"Week" used:1 reset:[now dateByAddingTimeInterval:604800 - 60] period:604800 primary:YES]];
            NSDictionary *snap = [TMStatus snapshotForProviders:@[bare, early] tolerance:10 now:now];
            NSDictionary *rep = [TMStatus reportFromSnapshot:snap now:now];
            NSArray *rps = [rep[@"providers"] isKindOfClass:NSArray.class] ? rep[@"providers"] : nil;
            id v0 = rps.count > 0 ? rps[0][@"verdict"] : nil;
            NSDictionary *v1 = rps.count > 1 && [rps[1][@"verdict"] isKindOfClass:NSDictionary.class] ? rps[1][@"verdict"] : nil;
            BOOL ok = [v0 isKindOfClass:NSNull.class]
                && [v1[@"projected"] isKindOfClass:NSNull.class]
                && fabs([v1[@"used"] doubleValue] - 1) < 0.001
                && tmSameKeys(v1, @[@"detail", @"elapsed", @"exhaustAt", @"expected", @"headline", @"hi", @"lo",
                                    @"perDay", @"perHour", @"projected", @"state", @"strong", @"timeLeft", @"used", @"waste"])
                && [NSJSONSerialization isValidJSONObject:rep];
            printf("%s status report null verdict and projection\n", ok ? "OK" : "FAIL");
            if (!ok) return 1;
        }
        // Version 2, a providers value that is not a list, and a string `used` never throw.
        {
            NSArray *v2 = nil, *notArray = nil, *parsed = nil;
            BOOL threw = NO;
            @try {
                v2 = [TMStatus providersFromSnapshot:@{@"version": @2, @"providers": @[@{@"key": @"grok"}]}];
                notArray = [TMStatus providersFromSnapshot:@{@"version": @1, @"providers": @"grok"}];
                parsed = [TMStatus providersFromSnapshot:@{
                    @"version": @1,
                    @"providers": @[
                        @"not-a-provider",
                        @{@"key": @"grok", @"windows": @[
                            @"nope",
                            @{@"label": @"Week", @"used": @"56", @"period": @604800, @"primary": @YES},
                            @{@"label": @"Null", @"used": [NSNull null], @"period": @604800, @"primary": @YES},
                            @{@"label": @"Missing", @"period": @604800, @"primary": @YES},
                            @{@"label": @"Month", @"used": @10, @"period": @2592000, @"primary": @NO},
                        ]},
                    ],
                }];
            } @catch (NSException *e) {
                threw = YES;
            }
            TMProvider *gp = parsed.count == 1 ? parsed[0] : nil;
            BOOL windowOK = parsed == nil || parsed.count == 0 || (gp && (gp.windows.count == 0
                || (gp.windows.count == 1 && fabs(gp.windows[0].used - 10) < 0.001
                    && [gp.windows[0].label isEqualToString:@"Month"])));
            BOOL ok = !threw && v2 == nil && notArray == nil && windowOK;
            printf("%s status snapshot rejects a bad document\n", ok ? "OK" : "FAIL");
            if (!ok) return 1;
        }
        // Same quotas a minute later do not touch the file; six minutes, or a new used, does.
        // Before the first read (placeholders only) status.json is not written.
        {
            NSString *dir = tmFreshSupport(@"status-early");
            TMProvider *ph = [TMProvider new]; ph.key = @"grok"; ph.name = @"Grok"; ph.error = @"Reading…";
            [TMStatus writeProviders:@[ph] tolerance:10 now:[NSDate date]];
            BOOL ok = ![NSFileManager.defaultManager fileExistsAtPath:[dir stringByAppendingPathComponent:@"status.json"]];
            printf("%s status.json not written before the first read\n", ok ? "OK" : "FAIL");
            if (!ok) return 1;
        }
        {
            NSString *dir = tmFreshSupport(@"status");
            NSString *path = [dir stringByAppendingPathComponent:@"status.json"];
            NSDate *t0 = [NSDate dateWithTimeIntervalSince1970:1700000000];
            NSDate *reset = [t0 dateByAddingTimeInterval:86400];
            TMProvider *p = tmProv(@"grok", 56, reset, 7 * 86400.0, t0, nil);
            p.name = @"Grok";
            p.plan = @"SuperGrok";
            [TMStatus writeProviders:@[p] tolerance:10 now:t0];
            NSData *d1 = [NSData dataWithContentsOfFile:path];
            NSDictionary *a1 = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
            unsigned mode = [a1[NSFilePosixPermissions] unsignedShortValue] & 0777;
            [TMStatus writeProviders:@[p] tolerance:10 now:[t0 dateByAddingTimeInterval:60]];
            NSData *d2 = [NSData dataWithContentsOfFile:path];
            NSDictionary *a2 = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
            BOOL skipped = d1 && [d1 isEqualToData:d2]
                && [a1[NSFileModificationDate] isEqualToDate:a2[NSFileModificationDate]];
            [TMStatus writeProviders:@[p] tolerance:10 now:[t0 dateByAddingTimeInterval:6 * 60]];
            NSData *d3 = [NSData dataWithContentsOfFile:path];
            NSDictionary *j3 = [NSJSONSerialization JSONObjectWithData:d3 ?: [NSData data] options:0 error:nil];
            BOOL aged = [j3 isKindOfClass:NSDictionary.class]
                && llround([j3[@"generatedAt"] doubleValue]) == 1700000000LL + 6 * 60
                && ![d3 isEqualToData:d1];
            TMProvider *p2 = tmProv(@"grok", 57, reset, 7 * 86400.0, t0, nil);
            p2.name = @"Grok";
            p2.plan = @"SuperGrok";
            [TMStatus writeProviders:@[p2] tolerance:10 now:[t0 dateByAddingTimeInterval:6 * 60]];
            NSData *d4 = [NSData dataWithContentsOfFile:path];
            NSDictionary *j4 = [NSJSONSerialization JSONObjectWithData:d4 ?: [NSData data] options:0 error:nil];
            NSDictionary *a4 = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
            unsigned mode4 = [a4[NSFilePosixPermissions] unsignedShortValue] & 0777;
            double used = [j4[@"providers"][0][@"windows"][0][@"used"] doubleValue];
            BOOL changed = d4 && ![d4 isEqualToData:d3] && fabs(used - 57) < 0.001 && mode4 == 0600;
            BOOL ok = mode == 0600 && skipped && aged && changed;
            printf("%s status.json permissions and rewrite: mode=%o\n", ok ? "OK" : "FAIL", mode);
            if (!ok) return 1;
            // A provider not read yet in this run keeps the entry written before; another one is added.
            TMProvider *ph = [TMProvider new]; ph.key = @"grok"; ph.name = @"Grok"; ph.error = @"Reading…";
            TMProvider *k = tmProv(@"kimi", 20, reset, 7 * 86400.0, t0, nil); k.name = @"Kimi";
            [TMStatus writeProviders:@[ph, k] tolerance:10 now:[t0 dateByAddingTimeInterval:7 * 60]];
            NSDictionary *j5 = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:path] ?: [NSData data] options:0 error:nil];
            NSArray *e5 = j5[@"providers"];
            BOOL kept = e5.count == 2 && [e5[0][@"key"] isEqual:@"grok"]
                && fabs([e5[0][@"windows"][0][@"used"] doubleValue] - 57) < 0.001
                && [e5[0][@"error"] isKindOfClass:NSNull.class] && [e5[1][@"key"] isEqual:@"kimi"];
            printf("%s status.json keeps the previous entry of a provider not read yet\n", kept ? "OK" : "FAIL");
            if (!kept) return 1;
        }
        // Unknown verdict: numbers null. No read time: stale.
        {
            NSDate *now = [NSDate dateWithTimeIntervalSince1970:1700000000];
            NSDictionary *snap = @{ @"version": @1, @"generatedAt": @1700000000, @"tolerance": @10, @"providers": @[
                @{ @"key": @"grok", @"fetchedAt": @1700000000, @"windows": @[ @{ @"label": @"Week", @"used": @40, @"resetAt": [NSNull null], @"period": @604800, @"primary": @YES } ] },
                @{ @"key": @"kimi", @"windows": @[ @{ @"label": @"Week", @"used": @40, @"resetAt": @1700300000, @"period": @604800, @"primary": @YES } ] } ] };
            NSDictionary *r = [TMStatus reportFromSnapshot:snap now:now];
            NSDictionary *gv = r[@"providers"][0][@"verdict"];
            BOOL nulls = [gv[@"state"] isEqual:@"unknown"] && [gv[@"perDay"] isKindOfClass:NSNull.class]
                && [gv[@"timeLeft"] isKindOfClass:NSNull.class] && [gv[@"waste"] isKindOfClass:NSNull.class]
                && [gv[@"expected"] isKindOfClass:NSNull.class] && [gv[@"used"] doubleValue] == 40;
            BOOL stale = [r[@"providers"][1][@"stale"] boolValue] && ![r[@"providers"][0][@"stale"] boolValue];
            BOOL ok = nulls && stale;
            printf("%s status report: unknown verdict has null numbers, no read time is stale\n", ok ? "OK" : "FAIL");
            if (!ok) return 1;
        }
        {
            BOOL fits = TMPercentFitsInside(40, 20);
            BOOL tight = !TMPercentFitsInside(30, 20);
            BOOL edge = TMPercentFitsInside(ceil(20) + 10 + 4, 20);
            BOOL zero = !TMPercentFitsInside(0, 20);
            BOOL neg = !TMPercentFitsInside(-8, 12);
            BOOL ok = fits && tight && edge && zero && neg;
            printf("%s percent fits inside the fill\n", ok ? "OK" : "FAIL");
            if (!ok) return 1;
        }
        if (tmCheckDetailTiles()) return 1;
        printf("OK\n");
    }
    return 0;
}
