#import "TMModel.h"
#import "TMLocale.h"
#include <math.h>
#include <string.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
#include <sys/stat.h>
#include <sys/file.h>
#import <CoreFoundation/CoreFoundation.h>

#pragma mark - Formatting

NSString *TMPct(double v) {
    if (isnan(v)) return @"–";
    double a = fabs(v);
    NSString *s = (a < 10 && fabs(a - round(a)) > 0.05)
        ? [NSString stringWithFormat:@"%.1f%%", v]
        : [NSString stringWithFormat:@"%.0f%%", v];
    return TMItalian() ? [s stringByReplacingOccurrencesOfString:@"." withString:@","] : s;
}

// Italian elides before a vowel sound (1, 8, 11, 80–89, 800–899) and uses
// "lo"/"allo" before zero ("lo 0%", "allo 0,4%"). The whole number is the
// integer prefix of the string TMPct prints, before ',' or '.' ("0,4" → 0).
NSString *TMPctLead(NSString *lead, double pct) {
    if (!lead || !TMItalian() || !isfinite(pct)) return lead;
    BOOL al = [lead hasSuffix:@"al "];
    if (!al && ![lead hasSuffix:@"il "]) return lead;
    NSInteger whole = [TMPct(pct) integerValue];
    BOOL vowel = whole == 1 || whole == 8 || whole == 11
        || (whole >= 80 && whole <= 89) || (whole >= 800 && whole <= 899);
    NSString *art = vowel ? (al ? @"all'" : @"l'")
                          : whole == 0 ? (al ? @"allo " : @"lo ")
                                       : (al ? @"al " : @"il ");
    NSString *was = al ? @"al " : @"il ";
    if ([art isEqualToString:was]) return lead;
    return [[lead substringToIndex:lead.length - was.length] stringByAppendingString:art];
}

NSInteger TMDayDistance(NSDate *d, NSDate *now);
BOOL TMDayElides(NSDate *d);
NSString *TMSpokenWhen(NSDate *d, NSDate *now, BOOL withClock);

static NSString *timeOf(NSDate *d) {
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = TMLocale();
    f.timeZone = NSTimeZone.localTimeZone;
    [f setLocalizedDateFormatFromTemplate:@"jmm"];
    f.timeZone = NSTimeZone.localTimeZone;
    return [f stringFromDate:d];
}

// Month and day names follow the UI language. English keeps the Mac's region
// (en_IT → "December"); Italian is it_IT. Clocks and numerals stay on TMLocale().
static NSLocale *nameLocale(void) {
    if (TMItalian()) return [NSLocale localeWithLocaleIdentifier:@"it_IT"];
    NSString *region = [NSLocale componentsFromLocaleIdentifier:NSLocale.currentLocale.localeIdentifier][NSLocaleCountryCode];
    if (!region.length) return [NSLocale localeWithLocaleIdentifier:@"en"];
    return [NSLocale localeWithLocaleIdentifier:[@"en_" stringByAppendingString:region]];
}

static NSString *dayOf(NSDate *d) {   // English: "Dec 8" / "8 Dec"; Italian: "8/12"
    if (TMItalian()) {
        NSDateComponents *c = [NSCalendar.currentCalendar components:NSCalendarUnitDay | NSCalendarUnitMonth fromDate:d];
        return [NSString stringWithFormat:@"%ld/%ld", (long)c.day, (long)c.month];
    }
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = nameLocale();
    f.timeZone = NSTimeZone.localTimeZone;
    [f setLocalizedDateFormatFromTemplate:@"MMMd"];
    f.timeZone = NSTimeZone.localTimeZone;
    return [[f stringFromDate:d] stringByReplacingOccurrencesOfString:@" " withString:@"\u00A0"];
}

// "8 December" / "8 dicembre" in the UI language. Day first in both.
// U+00A0 keeps the day and the month on one line.
static NSString *dayMonth(NSDate *d) {
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = nameLocale();
    NSCalendar *cal = [NSCalendar.currentCalendar copy];
    cal.timeZone = NSTimeZone.localTimeZone;
    f.calendar = cal;
    f.timeZone = NSTimeZone.localTimeZone;
    f.dateFormat = @"d\u00A0MMMM";
    return [f stringFromDate:d];
}

// Whole days from today's local midnight to `d`'s. 0 = today, 1 = tomorrow.
NSInteger TMDayDistance(NSDate *d, NSDate *now) {
    if (!d) return NSIntegerMax;
    NSCalendar *cal = NSCalendar.currentCalendar;
    NSDate *base = now ?: [NSDate date];
    return [cal components:NSCalendarUnitDay
                  fromDate:[cal startOfDayForDate:base]
                    toDate:[cal startOfDayForDate:d]
                   options:0].day;
}

// Italian elides the article before 1, 8 and 11 ("l'1", "l'8", "all'11").
BOOL TMDayElides(NSDate *d) {
    if (!d) return NO;
    NSInteger day = [NSCalendar.currentCalendar component:NSCalendarUnitDay fromDate:d];
    return day == 1 || day == 8 || day == 11;
}

// Today and tomorrow lead with the clock ("21:40 today", "21:40 di oggi").
// A later day is "8 December", plus the clock when `withClock` (an exhaustion instant).
NSString *TMSpokenWhen(NSDate *d, NSDate *now, BOOL withClock) {
    if (!d) return @"";
    NSInteger days = TMDayDistance(d, now);
    if (days == 0) return [NSString stringWithFormat:TML(@"%@ today"), timeOf(d)];
    if (days == 1) return [NSString stringWithFormat:TML(@"%@ tomorrow"), timeOf(d)];
    if (!withClock) return dayMonth(d);
    return [NSString stringWithFormat:@"%@ %@ %@", dayMonth(d), TML(@"at"), timeOf(d)];
}

NSString *TMWhen(NSDate *d, NSDate *now) {
    if (!d) return @"–";
    NSCalendar *cal = NSCalendar.currentCalendar;
    NSInteger hour = [cal component:NSCalendarUnitHour fromDate:d];
    NSInteger days = [cal components:NSCalendarUnitDay fromDate:[cal startOfDayForDate:now]
                              toDate:[cal startOfDayForDate:d] options:0].day;
    BOOL it = TMItalian();
    if (days == 0) return [NSString stringWithFormat:TML(hour >= 18 ? @"tonight at %@" : @"today at %@"), timeOf(d)];
    if (days == 1) return [NSString stringWithFormat:TML(@"tomorrow at %@"), timeOf(d)];
    NSString *on = it ? (TMDayElides(d) ? @"l'" : @"il ") : @"on ";
    if (days > 1 && days < 7) return [NSString stringWithFormat:TML(@"%@%@ at %@"), on, dayOf(d), timeOf(d)];
    return [on stringByAppendingString:dayOf(d)];
}

NSString *TMUntil(NSDate *d, NSDate *now) {
    if (!d) return TML(@"until the reset");
    BOOL it = TMItalian();
    if ([NSCalendar.currentCalendar isDate:d inSameDayAsDate:now])
        return [(it ? @"fino alle " : @"until ") stringByAppendingString:timeOf(d)];
    return [(it ? (TMDayElides(d) ? @"fino all'" : @"fino al ") : @"until ") stringByAppendingString:dayOf(d)];
}

NSString *TMDuration(NSTimeInterval s) {
    if (s < 0) s = 0;
    long m = lround(s / 60), d = m / 1440, h = (m % 1440) / 60, mm = m % 60;
    if (d > 0) return [NSString stringWithFormat:TML(@"%ld d %ld h"), d, h];
    if (h > 0) return [NSString stringWithFormat:@"%ld h %ld min", h, mm];
    return [NSString stringWithFormat:@"%ld min", mm];
}

NSString *TMStateName(TMState s) {
    switch (s) {
        case TMStateUnder: return @"Undermaxing";
        case TMStateOk:    return @"Tokenmaxing";
        case TMStateOver:  return @"Overmaxing";
        default:           return @"–";
    }
}

NSString *TMStateVerb(TMState s) {
    switch (s) {
        case TMStateUnder: return TML(@"push");
        case TMStateOk:    return TML(@"right pace");
        case TMStateOver:  return TML(@"slow down");
        default:           return @"";
    }
}

#pragma mark - Windows and providers

@implementation TMWindow
+ (instancetype)label:(NSString *)l used:(double)u reset:(NSDate *)r period:(NSTimeInterval)p primary:(BOOL)pr {
    TMWindow *w = [self new];
    w.label = l; w.used = u; w.resetAt = r; w.period = p; w.primary = pr;
    return w;
}
@end

// A read older than this no longer supports a current verdict.
static const NSTimeInterval kTMStaleAfter = 2 * 3600;

@implementation TMProvider
- (TMWindow *)primaryWindow {
    for (TMWindow *w in self.windows) if (w.primary) return w;
    return self.windows.firstObject;
}
- (BOOL)isStaleAt:(NSDate *)now {
    if (self.error != nil) return YES;
    if (!self.fetchedAt || !now) return NO;
    return [now timeIntervalSinceDate:self.fetchedAt] > kTMStaleAfter;
}
@end

#pragma mark - Verdict

@implementation TMVerdict

+ (TMVerdict *)verdictFor:(TMWindow *)w now:(NSDate *)now tolerance:(double)tol {
    TMVerdict *v = [TMVerdict new];
    v.used = w.used;
    v.projected = NAN;
    if (!w.resetAt || w.period <= 0) { v.state = TMStateUnknown; v.headline = TML(@"Reset time unknown"); return v; }
    // A reset already in the past is not a full window: wait for the next read.
    NSTimeInterval left = [w.resetAt timeIntervalSinceDate:now];
    if (left <= 0) {
        v.state = TMStateUnknown;
        v.headline = TML(@"Reset passed · waiting for the next read");
        return v;
    }
    left = fmin(left, w.period);
    NSTimeInterval gone = w.period - left;
    double elapsed = gone / w.period;
    double used = fmax(0, w.used), remaining = fmax(0, 100 - used);

    v.timeLeft = left;
    v.elapsed = elapsed;
    v.expected = elapsed * 100;
    v.lo = fmax(0, v.expected - tol);
    v.hi = fmin(100, v.expected + tol);
    v.perDay  = left > 0 ? remaining / (left / 86400.0) : 0;
    v.perHour = left > 0 ? remaining / (left / 3600.0) : 0;

    double pace = gone > 0 ? used / gone : 0;   // % per second so far
    // Project only after a minimum share of the period, otherwise it is noise.
    if (elapsed >= 0.03) {
        v.projected = used + pace * left;
        v.waste = fmax(0, 100 - v.projected);
    }
    if (pace > 0 && remaining > 0) {
        NSDate *end = [now dateByAddingTimeInterval:remaining / pace];
        if ([end compare:w.resetAt] == NSOrderedAscending) v.exhaustAt = end;
    }

    if (used >= 100 || used > v.hi) v.state = TMStateOver;
    else if (used < v.lo)           v.state = TMStateUnder;
    else                            v.state = TMStateOk;

    BOOL longWindow = w.period >= 86400;
    v.strong = longWindow && v.state == TMStateUnder && left <= 12 * 3600 && remaining >= 20;

    NSString *when = TMWhen(w.resetAt, now);
    BOOL daily = left > 2 * 86400;
    switch (v.state) {
        case TMStateUnder:
            if (v.strong)
                v.headline = [NSString stringWithFormat:TML(@"%@ left · resets %@"), TMPct(remaining), when];
            else if (daily)
                v.headline = [NSString stringWithFormat:TML(@"Use ~%@/day %@"), TMPct(v.perDay), TMUntil(w.resetAt, now)];
            else
                v.headline = [NSString stringWithFormat:TML(@"Use ~%@/hour %@"), TMPct(v.perHour), TMUntil(w.resetAt, now)];
            if (!isnan(v.projected))
                v.detail = [NSString stringWithFormat:TML(@"Predicted: %@ · Wasted: %@"), TMPct(fmin(100, v.projected)), TMPct(v.waste)];
            break;
        case TMStateOk:
            v.headline = TML(@"Keep going");
            if (v.exhaustAt && !isnan(v.projected))
                v.detail = [NSString stringWithFormat:TML(@"Predicted: %@ · runs out %@"), TMPct(v.projected), TMWhen(v.exhaustAt, now)];
            else if (!isnan(v.projected))
                v.detail = [NSString stringWithFormat:TML(@"Predicted: %@"), TMPct(v.projected)];
            break;
        case TMStateOver:
            if (used >= 100) {
                v.headline = [NSString stringWithFormat:TML(@"Limit reached · resets %@"), when];
            } else if (v.exhaustAt) {
                NSTimeInterval early = [w.resetAt timeIntervalSinceDate:v.exhaustAt];
                v.headline = [NSString stringWithFormat:TML(@"Runs out %@"), TMWhen(v.exhaustAt, now)];
                v.detail = [NSString stringWithFormat:TML(daily ? @"%@ early · Target: ~%@/day"
                                                                : @"%@ early · Target: ~%@/hour"),
                            TMDuration(early), TMPct(daily ? v.perDay : v.perHour)];
            } else {
                v.headline = TML(@"Above the band");
            }
            break;
        default: break;
    }
    return v;
}

@end

#pragma mark - Plans

@implementation TMPlanAdvisor

static NSString *gSupportOverride;

void TMSetSupportDirectoryOverride(NSString *path) {
    gSupportOverride = [path copy];
}

+ (NSString *)supportDirectory {
    NSString *dir = gSupportOverride;
    if (!dir) {
        NSString *base = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
        dir = [base stringByAppendingPathComponent:@"Tokenmaxxing"];
    }
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

static NSDictionary *userPlans(void) {
    NSString *p = [[TMPlanAdvisor supportDirectory] stringByAppendingPathComponent:@"plans.json"];
    NSData *d = [NSData dataWithContentsOfFile:p];
    if (!d) return nil;
    id j = [NSJSONSerialization JSONObjectWithData:d options:0 error:nil];
    return [j isKindOfClass:NSDictionary.class] ? j : nil;
}

// YES when this provider's plans.json entry is present but not a usable ladder.
static BOOL plansJSONIgnored(NSString *key) {
    id entry = userPlans()[key];
    if (!entry) return NO;
    if (![entry isKindOfClass:NSDictionary.class]) return YES;
    id plans = ((NSDictionary *)entry)[@"plans"];
    // Missing or empty (the template written by "Open plans.json") means "use the built-in ladder".
    if (!plans || ([plans isKindOfClass:NSArray.class] && ![(NSArray *)plans count])) return NO;
    return [TMPlanAdvisor validLadder:plans] == nil;
}

static NSString *noteInvalidPlans(NSString *text, NSString *key) {
    if (!text || !plansJSONIgnored(key)) return text;
    return [text stringByAppendingString:TML(@" (plans.json ignored: invalid)")];
}

// Public prices in USD per month. "capacity" = relative quota between plans of the same
// provider; "estimated": true when the provider does not publish that ratio.
// Kimi has no built-in ladder: set it in plans.json.
+ (NSArray *)validLadder:(id)custom {
    if (![custom isKindOfClass:NSArray.class] || ![(NSArray *)custom count]) return nil;
    for (id item in (NSArray *)custom) {
        if (![item isKindOfClass:NSDictionary.class]) return nil;
        NSDictionary *d = item;
        id name = d[@"name"];
        if (![name isKindOfClass:NSString.class] || ![name length]) return nil;
        id price = d[@"price"], cap = d[@"capacity"];
        if (![price isKindOfClass:NSNumber.class] || ![cap isKindOfClass:NSNumber.class]) return nil;
        double pv = [price doubleValue], cv = [cap doubleValue];
        if (!isfinite(pv) || !isfinite(cv) || !(cv > 0)) return nil;
        id est = d[@"estimated"];
        if (est && ![est isKindOfClass:NSNumber.class]) return nil;
    }
    return custom;
}

+ (NSArray<NSDictionary *> *)ladderForKey:(NSString *)key {
    id entry = userPlans()[key];
    if ([entry isKindOfClass:NSDictionary.class]) {
        NSArray *custom = [self validLadder:((NSDictionary *)entry)[@"plans"]];
        if (custom.count) return custom;
    }
    NSDictionary *builtin = @{
        @"claude": @[ @{@"name": @"Pro", @"price": @20, @"capacity": @1},
                      @{@"name": @"Max 5x", @"price": @100, @"capacity": @5},
                      @{@"name": @"Max 20x", @"price": @200, @"capacity": @20} ],
        @"ollama": @[ @{@"name": @"Free", @"price": @0, @"capacity": @1, @"estimated": @YES},
                      @{@"name": @"Pro", @"price": @20, @"capacity": @10, @"estimated": @YES},
                      @{@"name": @"Max", @"price": @100, @"capacity": @50, @"estimated": @YES} ],
        @"grok":   @[ @{@"name": @"SuperGrok", @"price": @30, @"capacity": @1, @"estimated": @YES},
                      @{@"name": @"SuperGrok Heavy", @"price": @300, @"capacity": @10, @"estimated": @YES} ],
    };
    return builtin[key];
}

+ (NSString *)configuredPlanForKey:(NSString *)key {
    NSString *pref = [NSUserDefaults.standardUserDefaults stringForKey:[@"plan." stringByAppendingString:key]];
    if (pref.length) return pref;
    id entry = userPlans()[key];
    if (![entry isKindOfClass:NSDictionary.class]) return nil;
    id a = ((NSDictionary *)entry)[@"current"];
    return [a isKindOfClass:NSString.class] && [a length] ? a : nil;
}

+ (NSString *)adviceForKey:(NSString *)key plan:(NSString *)plan estimate:(double)estimate {
    if (!plan.length) return nil;
    if (isnan(estimate))
        return noteInvalidPlans([NSString stringWithFormat:TML(@"%@: too early to judge the plan"), plan], key);
    NSArray<NSDictionary *> *ladder = [self ladderForKey:key];
    NSInteger cur = NSNotFound;
    for (NSInteger i = 0; i < (NSInteger)ladder.count; i++) {
        id name = ladder[i][@"name"];
        if ([name isKindOfClass:NSString.class] && [[name lowercaseString] isEqualToString:plan.lowercaseString]) cur = i;
    }
    if (cur == NSNotFound)
        return noteInvalidPlans([NSString stringWithFormat:TML(@"%@: ~%@ predicted (plan prices unknown)"), plan, TMPct(estimate)], key);

    NSDictionary *c = ladder[cur];
    double cap = [c[@"capacity"] doubleValue], price = [c[@"price"] doubleValue];
    // Above 110% you clearly run out before the reset; between 95 and 110 you are at the edge.
    if (estimate >= 110) {
        if (cur + 1 < (NSInteger)ladder.count) {
            NSDictionary *n = ladder[cur + 1];
            return noteInvalidPlans([NSString stringWithFormat:TML(@"%@ runs out early · consider %@ (+$%.0f/mo)"),
                    plan, n[@"name"], [n[@"price"] doubleValue] - price], key);
        }
        return noteInvalidPlans([NSString stringWithFormat:TML(@"%@ runs out early · already the top plan"), plan], key);
    }
    // The cheapest lower plan that would hold your usage with some margin (≤ 85%).
    for (NSInteger i = 0; i < cur; i++) {
        NSDictionary *l = ladder[i];
        double lcap = [l[@"capacity"] doubleValue];
        if (lcap <= 0 || cap <= 0) continue;
        double onLower = estimate * cap / lcap;
        if (onLower <= 85) {
            BOOL est = ([c[@"estimated"] isKindOfClass:NSNumber.class] && [c[@"estimated"] boolValue])
                    || ([l[@"estimated"] isKindOfClass:NSNumber.class] && [l[@"estimated"] boolValue]);
            return noteInvalidPlans([NSString stringWithFormat:TML(@"Downgrade? %@ would do (−$%.0f/mo, ~%@)%@"),
                    l[@"name"], price - [l[@"price"] doubleValue], TMPct(onLower), est ? TML(@" (estimate)") : @""], key);
        }
    }
    if (estimate >= 95)
        return noteInvalidPlans([NSString stringWithFormat:TML(@"%@ plan at the edge (~%@ predicted)"), plan, TMPct(estimate)], key);
    return noteInvalidPlans([NSString stringWithFormat:TML(@"%@ plan fits (~%@ predicted)"), plan, TMPct(estimate)], key);
}

@end

#pragma mark - History

@implementation TMHistory

static NSString *historyPath(void) {
    return [[TMPlanAdvisor supportDirectory] stringByAppendingPathComponent:@"history.json"];
}

static NSMutableDictionary *loadHistory(void) {
    NSData *d = [NSData dataWithContentsOfFile:historyPath()];
    id j = d ? [NSJSONSerialization JSONObjectWithData:d options:NSJSONReadingMutableContainers error:nil] : nil;
    return [j isKindOfClass:NSMutableDictionary.class] ? j : [NSMutableDictionary new];
}

+ (BOOL)sampleAt:(double)at closesPeriodEndingAt:(double)reset period:(double)period {
    if (!isfinite(at) || !isfinite(reset)) return NO;
    double share = (isfinite(period) && period > 0) ? period * 0.10 : 0;
    double limit = share > 3600 ? share : 3600;   // max(1 h, 10% of the period)
    double before = reset - at;
    return before >= 0 && before <= limit;
}

+ (void)recordProvider:(TMProvider *)p {
    TMWindow *w = p.primaryWindow;
    if (!w.resetAt || p.error) return;
    @synchronized (self) {
        NSMutableDictionary *h = loadHistory();
        id existing = h[p.key];
        NSMutableDictionary *e = [existing isKindOfClass:NSDictionary.class] ? [existing mutableCopy] : [NSMutableDictionary new];
        id resetObj = e[@"reset"];
        double lastReset = [resetObj isKindOfClass:NSNumber.class] ? [resetObj doubleValue] : 0;
        double newReset = w.resetAt.timeIntervalSince1970;
        // The reset moved forward. Close the previous period only when its sample
        // sits near that reset. Entries with no `at` (older than this rule) stay open.
        if (lastReset > 0 && newReset > lastReset + 3600) {
            id atObj = e[@"at"];
            id periodObj = e[@"period"];
            double period = [periodObj isKindOfClass:NSNumber.class] ? [periodObj doubleValue] : 0;
            id used = e[@"used"];
            if ([atObj isKindOfClass:NSNumber.class] && [used isKindOfClass:NSNumber.class] &&
                [self sampleAt:[atObj doubleValue] closesPeriodEndingAt:lastReset period:period]) {
                id raw = e[@"finals"];
                NSMutableArray *f = [raw isKindOfClass:NSArray.class] ? [raw mutableCopy] : [NSMutableArray new];
                [f addObject:@{@"end": @(lastReset), @"used": used}];
                while (f.count > 8) [f removeObjectAtIndex:0];
                e[@"finals"] = f;
            }
        }
        NSDate *at = p.fetchedAt ?: [NSDate date];
        e[@"reset"] = @(newReset);
        e[@"used"] = @(w.used);
        e[@"at"] = @(at.timeIntervalSince1970);
        e[@"period"] = @(w.period);
        h[p.key] = e;
        NSData *out = [NSJSONSerialization dataWithJSONObject:h options:NSJSONWritingPrettyPrinted error:nil];
        [out writeToFile:historyPath() atomically:YES];
        [TMSamples recordProvider:p];
    }
}

+ (NSArray<NSNumber *> *)finalsForKey:(NSString *)key {
    NSMutableArray *r = [NSMutableArray new];
    id entry = loadHistory()[key];
    if (![entry isKindOfClass:NSDictionary.class]) return r;
    id finals = ((NSDictionary *)entry)[@"finals"];
    if (![finals isKindOfClass:NSArray.class]) return r;
    for (id f in finals) {
        if (![f isKindOfClass:NSDictionary.class]) continue;
        id used = ((NSDictionary *)f)[@"used"];
        if ([used isKindOfClass:NSNumber.class]) [r addObject:used];
    }
    return r;
}

+ (double)estimateForProvider:(TMProvider *)p verdict:(TMVerdict *)v {
    NSArray<NSNumber *> *finals = [self finalsForKey:p.key];
    NSArray *recent = finals.count > 4 ? [finals subarrayWithRange:NSMakeRange(finals.count - 4, 4)] : finals;
    double sum = 0; for (NSNumber *n in recent) sum += n.doubleValue;
    BOOL projOk = !isnan(v.projected) && v.elapsed >= 0.2;
    if (recent.count && projOk) return (sum / recent.count + v.projected) / 2;
    if (recent.count) return sum / recent.count;
    // A single partial period is noisy: without history the projection is discounted by 10%,
    // so being in the upper part of the band does not trigger an upgrade on its own.
    if (projOk) return v.projected * 0.9;
    return NAN;
}

@end

#pragma mark - Samples

@implementation TMSample
@end

// samples-YYYY-MM.csv — exactly that shape, digits only, month 01–12.
static BOOL parseSampleFileName(NSString *name, int *year, int *month) {
    const char *s = name.UTF8String;
    if (!s || strlen(s) != 19) return NO;
    if (strncmp(s, "samples-", 8) != 0 || s[12] != '-' || s[15] != '.' || strcmp(s + 16, "csv") != 0)
        return NO;
    for (int i = 8; i <= 11; i++) if (s[i] < '0' || s[i] > '9') return NO;
    for (int i = 13; i <= 14; i++) if (s[i] < '0' || s[i] > '9') return NO;
    int y = (s[8] - '0') * 1000 + (s[9] - '0') * 100 + (s[10] - '0') * 10 + (s[11] - '0');
    int m = (s[13] - '0') * 10 + (s[14] - '0');
    if (m < 1 || m > 12) return NO;
    *year = y;
    *month = m;
    return YES;
}

static NSCalendar *utcCal(void) {
    NSCalendar *cal = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
    cal.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    return cal;
}

static BOOL sampleKeyOK(NSString *key) {
    if (!key.length) return NO;
    for (NSUInteger i = 0; i < key.length; i++) {
        unichar c = [key characterAtIndex:i];
        if (!((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9'))) return NO;
    }
    return YES;
}

static NSString *trimField(NSString *s) {
    return [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
}

static NSLocale *posixLocale(void) {
    static NSLocale *loc;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ loc = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"]; });
    return loc;
}

// Rejects NaN, inf, and trailing junk. Always '.' — never the user's decimal comma. Does not clamp.
static BOOL parseFiniteNumber(NSString *s, double *out) {
    if (!s.length) return NO;
    NSScanner *sc = [NSScanner scannerWithString:s];
    sc.locale = posixLocale();
    double v = 0;
    if (![sc scanDouble:&v] || !sc.atEnd || !isfinite(v)) return NO;
    *out = v;
    return YES;
}

static NSString *sampleFilePath(NSDate *at) {
    NSDateComponents *c = [utcCal() components:NSCalendarUnitYear | NSCalendarUnitMonth fromDate:at];
    NSString *name = [NSString stringWithFormat:@"samples-%04d-%02d.csv", (int)c.year, (int)c.month];
    return [[TMPlanAdvisor supportDirectory] stringByAppendingPathComponent:name];
}

// One write(2) on an O_APPEND descriptor: the kernel places the whole row at the end,
// so two app instances writing at once never overwrite each other's rows. If an earlier write
// was cut short (disk full), the file does not end in a newline: start on a new line, so the
// cut row stays alone and this one is still readable. A blank line in between is skipped on read.
static BOOL appendUTF8(NSString *path, NSString *line) {
    NSData *row = [line dataUsingEncoding:NSUTF8StringEncoding];
    if (!row.length) return NO;
    int fd = open(path.fileSystemRepresentation, O_RDWR | O_APPEND | O_CREAT | O_CLOEXEC, 0644);
    if (fd < 0) return NO;
    NSData *data = row;
    struct stat st;
    char last = '\n';
    if (fstat(fd, &st) == 0 && st.st_size > 0 && pread(fd, &last, 1, st.st_size - 1) == 1 && last != '\n') {
        NSMutableData *healed = [NSMutableData dataWithBytes:"\n" length:1];
        [healed appendData:row];
        data = healed;
    }
    ssize_t n;
    do { n = write(fd, data.bytes, data.length); } while (n < 0 && errno == EINTR);
    close(fd);
    return n == (ssize_t)data.length;
}

// Keep the current UTC month and the two before it. Anything older, and only
// names that are exactly samples-YYYY-MM.csv, is removed.
static void pruneOldSampleFiles(void) {
    NSString *dir = [TMPlanAdvisor supportDirectory];
    NSDateComponents *c = [utcCal() components:NSCalendarUnitYear | NSCalendarUnitMonth fromDate:[NSDate date]];
    int current = (int)c.year * 12 + (int)c.month;
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil]) {
        int y = 0, m = 0;
        if (![name isKindOfClass:NSString.class] || !parseSampleFileName(name, &y, &m)) continue;
        if (y * 12 + m >= current - 2) continue;
        NSString *path = [dir stringByAppendingPathComponent:name];
        BOOL isDir = NO;
        if ([NSFileManager.defaultManager fileExistsAtPath:path isDirectory:&isDir] && !isDir)
            [NSFileManager.defaultManager removeItemAtPath:path error:nil];
    }
}

static NSArray<NSString *> *samplePathsOverlapping(double start, double end) {
    if (!(end >= start)) return @[];
    NSCalendar *cal = utcCal();
    NSDateComponents *step = [NSDateComponents new];
    step.month = 1;
    NSDateComponents *sc = [cal components:NSCalendarUnitYear | NSCalendarUnitMonth
                                   fromDate:[NSDate dateWithTimeIntervalSince1970:start]];
    sc.day = 1;
    NSDate *cursor = [cal dateFromComponents:sc];
    NSDateComponents *ec = [cal components:NSCalendarUnitYear | NSCalendarUnitMonth
                                   fromDate:[NSDate dateWithTimeIntervalSince1970:end]];
    int last = (int)ec.year * 12 + (int)ec.month;
    NSString *dir = [TMPlanAdvisor supportDirectory];
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    NSDate *prev = nil;
    while (cursor) {
        if (prev && [cursor compare:prev] != NSOrderedDescending) break;
        NSDateComponents *c = [cal components:NSCalendarUnitYear | NSCalendarUnitMonth fromDate:cursor];
        int idx = (int)c.year * 12 + (int)c.month;
        NSString *name = [NSString stringWithFormat:@"samples-%04d-%02d.csv", (int)c.year, (int)c.month];
        NSString *path = [dir stringByAppendingPathComponent:name];
        if ([NSFileManager.defaultManager fileExistsAtPath:path]) [paths addObject:path];
        if (idx >= last) break;
        prev = cursor;
        cursor = [cal dateByAddingComponents:step toDate:cursor options:0];
    }
    return paths;
}

static NSArray<TMSample *> *capSamples(NSArray<TMSample *> *sorted) {
    NSUInteger n = sorted.count;
    if (n <= 400) return sorted;
    NSMutableArray<TMSample *> *out = [NSMutableArray arrayWithCapacity:400];
    double span = (double)(n - 1);
    for (NSUInteger i = 0; i < 400; i++) {
        NSUInteger idx = (NSUInteger)llround(span * (double)i / 399.0);
        if (idx >= n) idx = n - 1;
        [out addObject:sorted[idx]];
    }
    return out;
}

@implementation TMSamples

+ (void)recordProvider:(TMProvider *)p {
    if (!p || p.error) return;
    TMWindow *w = p.primaryWindow;
    if (!w.resetAt || !(w.period > 0) || !sampleKeyOK(p.key) || !isfinite(w.used)) return;
    NSDate *at = p.fetchedAt ?: [NSDate date];
    double ats = at.timeIntervalSince1970, reset = w.resetAt.timeIntervalSince1970;
    if (!isfinite(ats) || !isfinite(reset)) return;
    // stringWithFormat %f is not locale-aware, so the separator stays a dot.
    NSString *line = [NSString stringWithFormat:@"%.0f,%@,%.2f,%.0f,%.0f\n", ats, p.key, w.used, reset, w.period];
    @synchronized (self) {
        if (!appendUTF8(sampleFilePath(at), line)) return;
        pruneOldSampleFiles();
    }
}

+ (TMSample *)parseLine:(NSString *)line key:(NSString *)key {
    if (![line isKindOfClass:NSString.class] || ![key isKindOfClass:NSString.class] || !key.length) return nil;
    NSArray<NSString *> *parts = [trimField(line) componentsSeparatedByString:@","];
    if (parts.count != 5 || ![trimField(parts[1]) isEqualToString:key]) return nil;
    double at = 0, used = 0, reset = 0, period = 0;
    if (!parseFiniteNumber(trimField(parts[0]), &at) || !parseFiniteNumber(trimField(parts[2]), &used) ||
        !parseFiniteNumber(trimField(parts[3]), &reset) || !parseFiniteNumber(trimField(parts[4]), &period))
        return nil;
    if (used < 0 || used > 100) return nil;
    TMSample *s = [TMSample new];
    s.at = at;
    s.used = used;
    s.reset = reset;
    s.period = period;
    return s;
}

+ (NSArray<TMSample *> *)samplesForKey:(NSString *)key reset:(NSDate *)reset period:(NSTimeInterval)period {
    if (!key.length || !reset || !(period > 0)) return @[];
    double end = reset.timeIntervalSince1970, start = end - period;
    if (!isfinite(start) || !isfinite(end)) return @[];
    @synchronized (self) {
        NSMutableArray<TMSample *> *all = [NSMutableArray array];
        // Rows of the other services are skipped on the bytes, before building a string.
        NSData *needle = [[NSString stringWithFormat:@",%@,", key] dataUsingEncoding:NSUTF8StringEncoding];
        for (NSString *path in samplePathsOverlapping(start, end)) {
            // Row by row: one damaged row (not UTF-8) must not hide the rest of the month.
            NSData *data = [NSData dataWithContentsOfFile:path];
            const char *bytes = data.bytes;
            NSUInteger len = data.length, from = 0;
            while (from < len) {
                const char *nl = memchr(bytes + from, '\n', len - from);
                NSUInteger to = nl ? (NSUInteger)(nl - bytes) : len;
                NSUInteger rowStart = from;
                from = to + 1;
                if (!needle.length || !memmem(bytes + rowStart, to - rowStart, needle.bytes, needle.length)) continue;
                NSString *row = [[NSString alloc] initWithBytes:bytes + rowStart length:to - rowStart encoding:NSUTF8StringEncoding];
                TMSample *s = row ? [self parseLine:row key:key] : nil;
                if (s && s.at >= start && s.at <= end && fabs(s.reset - end) <= period * 0.25 &&
                    fabs(s.period - period) <= period * 0.25) [all addObject:s];
            }
        }
        NSArray<TMSample *> *sorted = [all sortedArrayUsingComparator:^NSComparisonResult(TMSample *a, TMSample *b) {
            if (a.at < b.at) return NSOrderedAscending;
            if (a.at > b.at) return NSOrderedDescending;
            return NSOrderedSame;
        }];
        return capSamples(sorted);
    }
}

@end

#pragma mark - Alerts

@implementation TMAlerts

// `over` is the primary window in TMStateOver. `strong` is v.strong. One notice per kind per period.
+ (NSArray<NSString *> *)alertsForProvider:(TMProvider *)p verdict:(TMVerdict *)v now:(NSDate *)now
                                    record:(NSDictionary *)record newRecord:(NSDictionary **)outRecord {
    if (outRecord) *outRecord = record;
    if (![record isKindOfClass:NSDictionary.class]) record = nil;
    if (!p || [p isStaleAt:now]) return @[];
    TMWindow *w = p.primaryWindow;
    if (!w || !w.resetAt || !(w.period > 0)) return @[];
    double reset = w.resetAt.timeIntervalSince1970, period = w.period;
    if (!isfinite(reset)) return @[];

    // Same quarter-period tolerance as +[TMSamples samplesForKey:reset:period:].
    NSNumber *savedReset = [record[@"reset"] isKindOfClass:NSNumber.class] ? record[@"reset"] : nil;
    NSNumber *savedPeriod = [record[@"period"] isKindOfClass:NSNumber.class] ? record[@"period"] : nil;
    BOOL same = NO;
    if (savedReset && savedPeriod && isfinite(savedReset.doubleValue) && isfinite(savedPeriod.doubleValue)) {
        double tol = period * 0.25;
        same = fabs(savedReset.doubleValue - reset) <= tol && fabs(savedPeriod.doubleValue - period) <= tol;
    }
    id o = record[@"over"], st = record[@"strong"];   // a hand-edited value of another type is "not sent"
    BOOL sentOver = [o isKindOfClass:NSNumber.class] && [o boolValue];
    BOOL sentStrong = [st isKindOfClass:NSNumber.class] && [st boolValue];
    if (!same) { sentOver = NO; sentStrong = NO; }   // a new period clears the kinds already sent

    NSString *kind = nil;
    if (v && v.state == TMStateOver && !sentOver) kind = @"over";
    else if (v && v.strong && !sentStrong) kind = @"strong";
    if (!kind && (same || !record)) return @[];

    NSMutableDictionary *next = [NSMutableDictionary dictionary];
    next[@"reset"] = same ? savedReset : @(reset);
    next[@"period"] = same ? savedPeriod : @(period);
    next[@"over"] = @(sentOver || [kind isEqualToString:@"over"]);
    next[@"strong"] = @(sentStrong || [kind isEqualToString:@"strong"]);
    if (outRecord) *outRecord = [next copy];
    return kind ? @[kind] : @[];
}

// -1: no lock (fail open). The directory is the support folder, which the app creates.
static int alertsLock(void) {
    NSString *path = [[TMPlanAdvisor supportDirectory] stringByAppendingPathComponent:@"alerts.lock"];
    int fd = open(path.fileSystemRepresentation, O_RDWR | O_CREAT | O_CLOEXEC, 0600);
    if (fd < 0) return -1;
    // Main thread: never wait on a stopped instance. Up to ~0.5 s, then fail open.
    for (int i = 0; flock(fd, LOCK_EX | LOCK_NB) != 0; i++) {
        if ((errno != EWOULDBLOCK && errno != EINTR) || i >= 10) { close(fd); return -1; }
        usleep(50000);
    }
    return fd;
}

static void alertsUnlock(int fd) {
    if (fd < 0) return;
    flock(fd, LOCK_UN);
    close(fd);
}

static void alertsSyncDisk(NSUserDefaults *d) {
    CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication);
    [d synchronize];
}

+ (NSDictionary<NSString *, NSArray<NSString *> *> *)alertsForProviders:(NSArray<TMProvider *> *)ps
                                                             tolerance:(double)tol now:(NSDate *)now
                                                              defaults:(NSUserDefaults *)d {
    int fd = alertsLock();
    if (fd >= 0) alertsSyncDisk(d);
    NSDictionary *sent = [d dictionaryForKey:@"alerts.sent"] ?: @{};
    NSMutableDictionary *next = [sent mutableCopy];
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    BOOL changed = NO;
    for (TMProvider *p in ps) {
        if (!p.key.length) continue;
        TMWindow *w = p.primaryWindow;
        NSString *slot = (w.label.length) ? [NSString stringWithFormat:@"%@|%@", p.key, w.label] : p.key;
        BOOL labeled = w.label.length && ![slot isEqualToString:p.key];
        id raw = sent[slot];
        BOOL adoptLegacy = NO;
        // The old plain-key record goes to the first window whose period matches it (same quarter-period
        // tolerance as the record itself). A Month record is not given to Week: it waits for Month.
        NSDictionary *legacy = labeled && [sent[p.key] isKindOfClass:NSDictionary.class] ? sent[p.key] : nil;
        NSNumber *lp = [legacy[@"period"] isKindOfClass:NSNumber.class] ? legacy[@"period"] : nil;
        if (legacy && ![raw isKindOfClass:NSDictionary.class] && lp && w.period > 0
            && fabs(lp.doubleValue - w.period) <= w.period * 0.25) {
            raw = legacy;
            adoptLegacy = YES;
            [next removeObjectForKey:p.key];
        }
        TMVerdict *v = w ? [TMVerdict verdictFor:w now:now tolerance:tol] : nil;
        NSDictionary *rec = [raw isKindOfClass:NSDictionary.class] ? raw : nil;
        NSDictionary *fresh = nil;
        NSArray *kinds = [self alertsForProvider:p verdict:v now:now record:rec newRecord:&fresh];
        if (adoptLegacy) {
            next[slot] = (fresh && fresh != rec) ? fresh : rec;
            changed = YES;
        } else if (fresh && fresh != rec) {
            next[slot] = fresh;
            changed = YES;
        }
        if (kinds.count) out[p.key] = kinds;
    }
    if (changed) {
        [d setObject:next forKey:@"alerts.sent"];
        if (fd >= 0) alertsSyncDisk(d);
    }
    alertsUnlock(fd);
    return out;
}

@end

#pragma mark - Status snapshot

static const NSJSONWritingOptions kTMStatusJSON = NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys;

static id statusNum(double v) {
    return isfinite(v) ? @(v) : [NSNull null];
}

static id statusEpoch(NSDate *d) {
    if (![d isKindOfClass:NSDate.class]) return [NSNull null];
    NSTimeInterval t = d.timeIntervalSince1970;
    if (!isfinite(t)) return [NSNull null];
    return @(llround(t));
}

static id statusString(NSString *s) {
    return [s isKindOfClass:NSString.class] ? s : [NSNull null];
}

static NSNumber *statusFinite(id v) {
    if (![v isKindOfClass:NSNumber.class]) return nil;
    return isfinite([v doubleValue]) ? v : nil;
}

// JSON tokens. TMStateName is the localized UI word, not this.
static NSString *statusState(TMState s) {
    switch (s) {
        case TMStateUnder: return @"under";
        case TMStateOk:    return @"ok";
        case TMStateOver:  return @"over";
        default:           return @"unknown";
    }
}

static NSDictionary *statusWindowJSON(TMWindow *w) {
    return @{
        @"label": statusString(w.label),
        @"used": statusNum(w.used),
        @"resetAt": statusEpoch(w.resetAt),
        @"period": statusNum(w.period),
        @"primary": [NSNumber numberWithBool:w.primary],
    };
}

// An unknown verdict computed nothing: its numbers are null, not zeros.
static NSDictionary *statusVerdictJSON(TMVerdict *v) {
    BOOL known = v.state != TMStateUnknown;
    NSNull *nul = [NSNull null];
    if (!known) return @{
        @"state": statusState(v.state), @"strong": @NO, @"used": statusNum(v.used),
        @"expected": nul, @"lo": nul, @"hi": nul, @"elapsed": nul, @"timeLeft": nul,
        @"perDay": nul, @"perHour": nul, @"projected": nul, @"waste": nul, @"exhaustAt": nul,
        @"headline": statusString(v.headline), @"detail": statusString(v.detail),
    };
    return @{
        @"state": statusState(v.state),
        @"strong": [NSNumber numberWithBool:v.strong],
        @"used": statusNum(v.used),
        @"expected": statusNum(v.expected),
        @"lo": statusNum(v.lo),
        @"hi": statusNum(v.hi),
        @"elapsed": statusNum(v.elapsed),
        @"timeLeft": statusNum(v.timeLeft),
        @"perDay": statusNum(v.perDay),
        @"perHour": statusNum(v.perHour),
        @"projected": statusNum(v.projected),
        @"waste": isnan(v.projected) ? nul : statusNum(v.waste),
        @"exhaustAt": v.exhaustAt ? statusEpoch(v.exhaustAt) : [NSNull null],
        @"headline": statusString(v.headline),
        @"detail": statusString(v.detail),
    };
}

static NSDictionary *statusProviderJSON(TMProvider *p, NSDate *now, double tol, BOOL withVerdict) {
    NSMutableArray *windows = [NSMutableArray array];
    for (id item in p.windows)
        if ([item isKindOfClass:TMWindow.class]) [windows addObject:statusWindowJSON(item)];
    NSMutableDictionary *d = [@{
        @"key": statusString(p.key),
        @"name": statusString(p.name),
        @"plan": statusString(p.plan),
        @"fetchedAt": statusEpoch(p.fetchedAt),
        @"error": statusString(p.error),
        @"warning": statusString(p.warning),
        @"windows": windows,
    } mutableCopy];
    if (withVerdict) {
        // No read time means nothing proves the numbers are current.
        d[@"stale"] = [NSNumber numberWithBool:[p isStaleAt:now] || !p.fetchedAt];
        TMWindow *w = p.primaryWindow;
        d[@"verdict"] = w ? statusVerdictJSON([TMVerdict verdictFor:w now:now tolerance:tol]) : [NSNull null];
    }
    return d;
}

// `used` must be a finite number: missing, null or any other type drops the window, never 0%.
static TMWindow *statusWindowFromJSON(NSDictionary *d) {
    NSNumber *usedN = statusFinite(d[@"used"]);
    if (!usedN) return nil;
    double used = usedN.doubleValue;
    TMWindow *w = [TMWindow new];
    w.label = [d[@"label"] isKindOfClass:NSString.class] ? d[@"label"] : nil;
    w.used = used;
    NSNumber *reset = statusFinite(d[@"resetAt"]);
    if (reset) w.resetAt = [NSDate dateWithTimeIntervalSince1970:reset.doubleValue];
    NSNumber *period = statusFinite(d[@"period"]);
    if (period) w.period = period.doubleValue;
    id primary = d[@"primary"];
    w.primary = [primary isKindOfClass:NSNumber.class] && [(NSNumber *)primary boolValue];
    return w;
}

static TMProvider *statusProviderFromJSON(id item) {
    if (![item isKindOfClass:NSDictionary.class]) return nil;
    NSDictionary *d = item;
    TMProvider *p = [TMProvider new];
    p.key = [d[@"key"] isKindOfClass:NSString.class] ? d[@"key"] : nil;
    p.name = [d[@"name"] isKindOfClass:NSString.class] ? d[@"name"] : nil;
    p.plan = [d[@"plan"] isKindOfClass:NSString.class] ? d[@"plan"] : nil;
    p.error = [d[@"error"] isKindOfClass:NSString.class] ? d[@"error"] : nil;
    p.warning = [d[@"warning"] isKindOfClass:NSString.class] ? d[@"warning"] : nil;
    NSNumber *fetched = statusFinite(d[@"fetchedAt"]);
    if (fetched) p.fetchedAt = [NSDate dateWithTimeIntervalSince1970:fetched.doubleValue];
    NSMutableArray *windows = [NSMutableArray array];
    id raw = d[@"windows"];
    if ([raw isKindOfClass:NSArray.class]) {
        for (id w in (NSArray *)raw) {
            if (![w isKindOfClass:NSDictionary.class]) continue;
            TMWindow *win = statusWindowFromJSON(w);
            if (win) [windows addObject:win];
        }
    }
    p.windows = windows;
    return p;
}

@implementation TMStatus

+ (NSDictionary *)snapshotForProviders:(NSArray<TMProvider *> *)ps tolerance:(double)tol now:(NSDate *)now {
    NSMutableArray *out = [NSMutableArray array];
    for (id item in ps)
        if ([item isKindOfClass:TMProvider.class]) [out addObject:statusProviderJSON(item, nil, 0, NO)];
    return @{
        @"version": @1,
        @"generatedAt": statusEpoch(now),
        @"tolerance": statusNum(tol),
        @"providers": out,
    };
}

+ (NSArray<TMProvider *> *)providersFromSnapshot:(NSDictionary *)snap {
    if (![snap isKindOfClass:NSDictionary.class]) return nil;
    NSNumber *ver = statusFinite(snap[@"version"]);
    if (!ver || ver.doubleValue != 1.0) return nil;
    id raw = snap[@"providers"];
    if (![raw isKindOfClass:NSArray.class]) return nil;
    NSMutableArray *out = [NSMutableArray array];
    for (id item in (NSArray *)raw) {
        TMProvider *p = statusProviderFromJSON(item);
        if (p) [out addObject:p];
    }
    return out;
}

+ (NSDictionary *)reportFromSnapshot:(NSDictionary *)snap now:(NSDate *)now {
    NSArray<TMProvider *> *ps = [self providersFromSnapshot:snap];
    if (!ps) return nil;
    NSNumber *gen = statusFinite([snap isKindOfClass:NSDictionary.class] ? snap[@"generatedAt"] : nil);
    NSNumber *tolN = statusFinite(snap[@"tolerance"]);
    long long genS = gen ? llround(gen.doubleValue) : 0;
    long long nowS = [now isKindOfClass:NSDate.class] ? llround(now.timeIntervalSince1970) : 0;
    long long age = nowS - genS;
    double tol = tolN ? tolN.doubleValue : 0;
    NSMutableArray *out = [NSMutableArray array];
    for (TMProvider *p in ps) [out addObject:statusProviderJSON(p, now, tol, YES)];
    return @{
        @"version": @1,
        @"generatedAt": gen ? @(genS) : [NSNull null],
        @"tolerance": tolN ? @(tol) : [NSNull null],
        @"now": @(nowS),
        @"age": @(age),
        @"appRunning": [NSNumber numberWithBool:age <= 600],
        @"providers": out,
    };
}

// Compared bytes omit generatedAt, which changes on every call. A quiet app still rewrites after
// five minutes so a reader can see the process is alive. The clock is `now`, not the wall clock.
+ (void)writeProviders:(NSArray<TMProvider *> *)ps tolerance:(double)tol now:(NSDate *)now {
    static NSData *lastBody;
    static NSTimeInterval lastAt;
    static NSMutableDictionary *lastByKey;   // provider entries last written, by key
    NSString *dir = [TMPlanAdvisor supportDirectory];
    NSString *path = [dir stringByAppendingPathComponent:@"status.json"];
    if (!lastByKey) {
        // First call of this process: start from the file a previous run left.
        lastByKey = [NSMutableDictionary dictionary];
        NSData *old = [NSData dataWithContentsOfFile:path];
        id doc = old ? [NSJSONSerialization JSONObjectWithData:old options:0 error:nil] : nil;
        id list = [doc isKindOfClass:NSDictionary.class] && [self providersFromSnapshot:doc] ? doc[@"providers"] : nil;
        for (id e in list)
            if ([e isKindOfClass:NSDictionary.class] && [e[@"key"] isKindOfClass:NSString.class]) lastByKey[e[@"key"]] = e;
    }
    NSMutableDictionary *snap = [[self snapshotForProviders:ps tolerance:tol now:now] mutableCopy];
    // A provider not read yet in this run ("Reading…") keeps the entry written before, if any.
    NSMutableArray *entries = [snap[@"providers"] mutableCopy];
    NSUInteger i = 0;
    for (id p in ps) {
        if (![p isKindOfClass:TMProvider.class]) continue;
        TMProvider *tp = p;
        NSDictionary *prev = tp.key ? lastByKey[tp.key] : nil;
        if (!tp.fetchedAt && prev && i < entries.count) entries[i] = prev;
        i++;
    }
    snap[@"providers"] = entries;
    NSMutableDictionary *body = [snap mutableCopy];
    [body removeObjectForKey:@"generatedAt"];
    NSData *bodyData = [NSJSONSerialization dataWithJSONObject:body options:kTMStatusJSON error:nil];
    if (!bodyData) return;
    NSTimeInterval at = [now isKindOfClass:NSDate.class] ? now.timeIntervalSince1970 : 0;
    if (lastBody && [lastBody isEqualToData:bodyData] && (at - lastAt) <= 5 * 60) return;
    NSData *data = [NSJSONSerialization dataWithJSONObject:snap options:kTMStatusJSON error:nil];
    if (!data) return;
    // Never write before the first read: the placeholders ("Reading…") would replace the last good file.
    BOOL anyRead = NO;
    for (id p in ps) if ([p isKindOfClass:TMProvider.class] && [(TMProvider *)p fetchedAt]) anyRead = YES;
    if (!anyRead) return;
    // mkstemp creates the file 0600, so it is never readable by others, then rename is atomic.
    char tmpl[PATH_MAX];
    if (snprintf(tmpl, sizeof tmpl, "%s/.status.json.XXXXXX", dir.fileSystemRepresentation) >= (int)sizeof tmpl) return;
    int fd = mkstemp(tmpl);
    if (fd < 0) return;
    const uint8_t *b = data.bytes; size_t left = data.length; BOOL ok = YES;
    while (left > 0) {
        ssize_t n = write(fd, b, left);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) { ok = NO; break; }
        b += n; left -= (size_t)n;
    }
    if (close(fd) != 0) ok = NO;
    if (!ok || rename(tmpl, path.fileSystemRepresentation) != 0) { unlink(tmpl); return; }
    lastBody = bodyData;
    lastAt = at;
    for (NSDictionary *e in entries)
        if ([e[@"key"] isKindOfClass:NSString.class]) lastByKey[e[@"key"]] = e;
}

@end
