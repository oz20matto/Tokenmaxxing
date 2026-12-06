// Renders the same panel and menu bar title as the app to PNG, in light and dark, English and Italian.
// Also writes panel-<lang>-<mode>-open.png with the Grok card's details open.
// Menu-bar-only apps cannot be screenshotted from a script, so this is how the UI is checked
// before installing.
// Usage (from the repo folder): tools/bin/harness <output-folder> [--live]
//   without --live it uses sample data; with --live it reads the four sources (~40 s).
//   TM_NO_CLAUDE=1 skips Claude (its TUI is the slowest read).
//   TM_LANG=en or TM_LANG=it renders a single language.
//   TM_SCALE=2 writes each PNG at twice the pixel density, same size in points. Default is 1.
#import <Cocoa/Cocoa.h>
#import "../TMModel.h"
#import "../TMReaders.h"
#import "../TMViews.h"
#import "../TMLocale.h"

static NSArray<TMProvider *> *sample(NSDate *now) {
    TMProvider *g = [TMProvider new]; g.key = @"grok"; g.name = @"Grok"; g.plan = @"SuperGrok";
    g.windows = @[[TMWindow label:@"Week" used:20 reset:[now dateByAddingTimeInterval:4 * 86400] period:7 * 86400 primary:YES]];
    // The Kimi CLI does not show the plan. Month, plus a 5-hour window, and the split note it prints.
    TMProvider *k = [TMProvider new]; k.key = @"kimi"; k.name = @"Kimi"; k.plan = nil;
    k.windows = @[[TMWindow label:@"Month" used:55 reset:[now dateByAddingTimeInterval:15 * 86400] period:30 * 86400 primary:YES],
                  [TMWindow label:@"5 hours" used:40 reset:[now dateByAddingTimeInterval:2 * 3600] period:5 * 3600 primary:NO]];
    k.note = [TML(@"Split: ") stringByAppendingString:@"kimi 30% · code 25%"];
    // Week only in this sample: no 5-hour window.
    TMProvider *c = [TMProvider new]; c.key = @"claude"; c.name = @"Claude"; c.plan = @"Max 5x";
    c.windows = @[[TMWindow label:@"Week" used:90 reset:[now dateByAddingTimeInterval:2 * 86400] period:7 * 86400 primary:YES]];
    // Free: weekly allowance at 14%, so the percent chip fits in the fill, plus a 5-hour session.
    TMProvider *o = [TMProvider new]; o.key = @"ollama"; o.name = @"Ollama"; o.plan = @"Free";
    o.windows = @[[TMWindow label:@"Week" used:14 reset:[now dateByAddingTimeInterval:5 * 86400] period:7 * 86400 primary:YES],
                  [TMWindow label:@"Session" used:20 reset:[now dateByAddingTimeInterval:3 * 3600] period:5 * 3600 primary:NO]];
    return @[g, k, c, o];
}

// TM_SCALE is a positive integer. Absent, empty, 1, or anything that is not an integer from 2 to 8
// keeps the original 1× bitmap. A higher value is pixels ×N at the same point size.
static int pngScale(void) {
    const char *env = getenv("TM_SCALE");
    if (!env || !*env) return 1;
    char *end = NULL;
    long n = strtol(env, &end, 10);
    if (n > 1 && n <= 8 && end && *end == '\0') return (int)n;
    return 1;
}

static void writePNG(NSView *v, NSString *path) {
    int scale = pngScale();
    NSBitmapImageRep *rep;
    if (scale == 1) {
        rep = [v bitmapImageRepForCachingDisplayInRect:v.bounds];
    } else {
        NSSize pt = v.bounds.size;
        NSInteger pxW = (NSInteger)(pt.width * scale + 0.5);
        NSInteger pxH = (NSInteger)(pt.height * scale + 0.5);
        rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                                                       pixelsWide:pxW
                                                       pixelsHigh:pxH
                                                    bitsPerSample:8
                                                  samplesPerPixel:4
                                                         hasAlpha:YES
                                                         isPlanar:NO
                                                   colorSpaceName:NSCalibratedRGBColorSpace
                                                      bytesPerRow:0
                                                     bitsPerPixel:0];
        // Point size stays the view bounds, so the PNG density is `scale` (144 dpi at 2).
        rep.size = pt;
    }
    [v cacheDisplayInRect:v.bounds toBitmapImageRep:rep];
    [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES];
}

int main(int argc, char **argv) {
    // Sample shots must not read this Mac's history.json or plans.json: the plan line in the open
    // card would show real numbers. Run again with an empty home folder for Application Support.
    BOOL sampleMode = !(argc > 2 && !strcmp(argv[2], "--live"));
    // A separate marker decides the re-run, so a CFFIXED_USER_HOME already set cannot skip it.
    if (sampleMode && !getenv("TM_HARNESS_ISOLATED")) {
        char home[] = "/tmp/tm-harness-XXXXXX";
        if (!mkdtemp(home)) { perror("mkdtemp"); return 1; }
        // exec keeps the PID: the owner marker proves this run created `home`, so only it is removed.
        char owner[32]; snprintf(owner, sizeof owner, "%d", (int)getpid());
        if (setenv("CFFIXED_USER_HOME", home, 1) || setenv("TM_HARNESS_ISOLATED", "1", 1)
            || setenv("TM_HARNESS_OWNER", owner, 1)) {
            perror("setenv"); rmdir(home); return 1;
        }
        execvp(argv[0], argv);
        perror("execvp");
        rmdir(home);
        return 1;
    }
    @autoreleasepool {
        [NSApplication sharedApplication];
        TMSetResourceDirectory([NSFileManager.defaultManager.currentDirectoryPath stringByAppendingPathComponent:@"Resources"]);
        NSString *out = argc > 1 ? @(argv[1]) : @".";
        BOOL live = argc > 2 && !strcmp(argv[2], "--live");
        NSString *sampleSupport = nil;
        // Sample shots use a fixed made-up day at 10:00 local (Monday 7 January 2030), so the clock
        // and the reset dates in the details are the same on every run and never the render date.
        NSDateComponents *fixed = [NSDateComponents new];
        fixed.year = 2030; fixed.month = 1; fixed.day = 7; fixed.hour = 10;
        NSDate *now = live ? [NSDate date] : [[NSCalendar currentCalendar] dateFromComponents:fixed];
        if (!live) {
            // Sample shots also get a Grok series and four closed periods, written into a fresh
            // temporary folder (never the user's Application Support, even if isolation changes).
            sampleSupport = [NSTemporaryDirectory() stringByAppendingPathComponent:
                [NSString stringWithFormat:@"tm-harness-%d", (int)NSProcessInfo.processInfo.processIdentifier]];
            [NSFileManager.defaultManager removeItemAtPath:sampleSupport error:nil];
            [NSFileManager.defaultManager createDirectoryAtPath:sampleSupport withIntermediateDirectories:YES attributes:nil error:nil];
            TMSetSupportDirectoryOverride(sampleSupport);
            NSDate *reset = [now dateByAddingTimeInterval:4 * 86400];
            NSTimeInterval period = 7 * 86400;
            double start = reset.timeIntervalSince1970 - period;
            double nowT = now.timeIntervalSince1970;
            double slot[] = {0.04, 0.16, 0.27, 0.39, 0.50, 0.63, 0.75, 0.90};
            double used[] = {0.0, 2.2, 4.1, 5.4, 9.1, 11.4, 12.6, 17.8};
            for (int i = 0; i < 8; i++) {
                TMProvider *g = [TMProvider new];
                g.key = @"grok";
                g.fetchedAt = [NSDate dateWithTimeIntervalSince1970:start + (nowT - start) * slot[i]];
                g.windows = @[[TMWindow label:@"Week" used:used[i] reset:reset period:period primary:YES]];
                [TMHistory recordProvider:g];
            }
            NSDictionary *hist = @{@"grok": @{@"finals": @[
                @{@"used": @36}, @{@"used": @81}, @{@"used": @48}, @{@"used": @64}
            ]}};
            NSData *data = [NSJSONSerialization dataWithJSONObject:hist options:0 error:nil];
            [data writeToFile:[sampleSupport stringByAppendingPathComponent:@"history.json"] atomically:YES];
        }

        // TM_LANG=it renders only Italian (useful with --live, which reads once per language).
        NSArray *langs = getenv("TM_LANG") ? @[@(getenv("TM_LANG"))] : @[@"en", @"it"];
        for (NSString *lang in langs) {
            TMSetLanguage(lang);
            NSArray *ps;
            if (live) {
                TMProvider *c = getenv("TM_NO_CLAUDE") ? nil : [TMReaders readClaude];
                if (!c) { c = [TMProvider new]; c.key = @"claude"; c.name = @"Claude";
                          c.error = TML(@"No Claude Code login: run `claude` in Terminal and use /login"); }
                ps = @[[TMReaders readGrok], [TMReaders readKimi], c, [TMReaders readOllama]];
            } else ps = sample(now);

            for (NSString *mode in @[@"light", @"dark"]) {
                BOOL dark = [mode isEqual:@"dark"];
                NSAppearance *ap = [NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
                [ap performAsCurrentDrawingAppearance:^{
                    TMPanelView *panel = [[TMPanelView alloc] initWithFrame:NSMakeRect(0, 0, TM_PANEL_W, 100)];
                    panel.appearance = ap;
                    [panel showProviders:ps tolerance:10 updatedAt:now busy:NO now:now];
                    NSView *bg = [[NSView alloc] initWithFrame:panel.bounds];
                    bg.appearance = ap; bg.wantsLayer = YES;
                    bg.layer.backgroundColor = [NSColor colorWithWhite:dark ? 0.17 : 0.96 alpha:1].CGColor;
                    [bg addSubview:panel];
                    writePNG(bg, [out stringByAppendingPathComponent:[NSString stringWithFormat:@"panel-%@-%@.png", lang, mode]]);

                    TMPanelView *openPanel = [[TMPanelView alloc] initWithFrame:NSMakeRect(0, 0, TM_PANEL_W, 100)];
                    openPanel.appearance = ap;
                    [openPanel setOpenProviderKey:@"grok"];
                    [openPanel showProviders:ps tolerance:10 updatedAt:now busy:NO now:now];
                    NSView *openBg = [[NSView alloc] initWithFrame:openPanel.bounds];
                    openBg.appearance = ap; openBg.wantsLayer = YES;
                    openBg.layer.backgroundColor = [NSColor colorWithWhite:dark ? 0.17 : 0.96 alpha:1].CGColor;
                    [openBg addSubview:openPanel];
                    writePNG(openBg, [out stringByAppendingPathComponent:[NSString stringWithFormat:@"panel-%@-%@-open.png", lang, mode]]);

                    NSAttributedString *t = TMStatusTitle(ps, 10, now);
                    NSSize s = t.size;
                    NSTextField *f = [NSTextField labelWithAttributedString:t];
                    f.appearance = ap;
                    NSView *bar = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, ceil(s.width) + 24, 24)];
                    bar.appearance = ap; bar.wantsLayer = YES;
                    bar.layer.backgroundColor = [NSColor colorWithWhite:dark ? 0.12 : 0.92 alpha:1].CGColor;
                    f.frame = NSMakeRect(12, 3, ceil(s.width) + 4, 18);
                    [bar addSubview:f];
                    writePNG(bar, [out stringByAppendingPathComponent:[NSString stringWithFormat:@"menubar-%@-%@.png", lang, mode]]);

                    // Every provider switched off: the app's own glyph keeps the item clickable.
                    NSTextField *ef = [NSTextField labelWithAttributedString:TMStatusTitle(@[], 10, now)];
                    ef.appearance = ap;
                    NSView *ebar = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 40, 24)];
                    ebar.appearance = ap; ebar.wantsLayer = YES;
                    ebar.layer.backgroundColor = bar.layer.backgroundColor;
                    ef.frame = NSMakeRect(12, 3, 20, 18);
                    [ebar addSubview:ef];
                    writePNG(ebar, [out stringByAppendingPathComponent:[NSString stringWithFormat:@"menubar-%@-%@-empty.png", lang, mode]]);
                }];
            }
        }
        printf("PNG in %s\n", out.UTF8String);
        if (sampleSupport) [NSFileManager.defaultManager removeItemAtPath:sampleSupport error:nil];
        const char *home = getenv("CFFIXED_USER_HOME"), *owner = getenv("TM_HARNESS_OWNER");
        if (!live && home && owner && atoi(owner) == (int)getpid()
            && strncmp(home, "/tmp/tm-harness-", sizeof("/tmp/tm-harness-") - 1) == 0)
            [NSFileManager.defaultManager removeItemAtPath:@(home) error:nil];
    }
    return 0;
}
