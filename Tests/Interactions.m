#import "Fixtures.h"
#import "DDMonitor.h"
#import "DDPreferences.h"
#include <assert.h>

// Exercise the same mouse handler and adaptive scheduling as the application.
// Events stay in process. A virtual clock advances even during long animations.
@interface DDMonitor (InteractionTests)
- (void)tick:(NSTimer *)timer;
- (void)earlyFill:(NSEvent *)event;
- (void)sampleTopDrag:(NSPoint)point held:(BOOL)held time:(double)now;
- (void)scheduleAfter:(double)seconds;
- (void)workspaceEvent:(NSNotification *)event;
@end

@interface ReplayMonitor : DDMonitor
@property double nextPoll;
@end
@implementation ReplayMonitor

- (void)scheduleAfter:(double)seconds {
    self.nextPoll = fixtureTime + seconds;
}

@end

static ReplayMonitor *monitor;
static NSTimer *timer;
static const NSRect small = {{360, 280}, {1100, 640}};
static const NSRect full = {{0, 30}, {2560, 1410}};
static const NSPoint gap = {820, 304};
static const NSPoint button = {490, 304};

static void frame(NSRect rect) {
    windows = @[ row(77, @"Sample", 0, rect) ];
}

static void advance(double duration) {
    double end = fixtureTime + duration;
    while (monitor.nextPoll <= end) {
        assert(monitor.nextPoll > fixtureTime);
        fixtureTime = monitor.nextPoll;
        [monitor tick:timer];
    }
    fixtureTime = end;
}

static void resetSample(NSString *bundle) {
    [monitor stop];
    fixtureHeld = hidden = NO;
    fixtureBundle = bundle;
    frame(small);
    monitor = [ReplayMonitor new];
    [monitor setValue:@YES forKey:@"ready"];
    [monitor tick:timer];
    advance(1);
    assert(!hidden && monitor.reason == Clear);
    writes = scans = targetedReads = 0;
}

static void mouse(NSPoint p, BOOL down, int count, int recipient, CGEventFlags flags) {
    fixtureHeld = down;
    fixturePointer = p;
    CGEventRef e = CGEventCreateMouseEvent(NULL, down ? kCGEventLeftMouseDown : kCGEventLeftMouseUp, p,
                                           kCGMouseButtonLeft);
    CGEventSetTimestamp(e, (CGEventTimestamp)(fixtureTime * 1e9));
    CGEventSetIntegerValueField(e, kCGMouseEventClickState, count);
    CGEventSetIntegerValueField(e, kCGMouseEventWindowUnderMousePointerThatCanHandleThisEvent, recipient);
    CGEventSetFlags(e, flags);
    [monitor earlyFill:[NSEvent eventWithCGEvent:e]];
    CFRelease(e);
}

static void click(NSPoint p, int count) {
    mouse(p, YES, count, 77, 0);
    advance(.045);
    mouse(p, NO, count, 77, 0);
}

static void checkClickRecipients(void) {
    resetSample(@"com.apple.finder");
    windows = @[ row(12, @"Overlay", 0, NSMakeRect(gap.x - 63, gap.y - 63, 126, 126)), windows.firstObject ];
    mouse(gap, YES, 1, 77, 0);
    assert(targetedReads == 1 && !scans && !hidden);
    advance(.05);
    mouse(gap, NO, 1, 77, 0);
    assert(hidden && writes == 1);
    advance(.075);
    int reads = targetedReads + scans;
    mouse(gap, YES, 2, 77, 0);
    assert(hidden && reads == targetedReads + scans);
    mouse(gap, NO, 2, 77, 0);
    advance(.25);
    assert(!hidden && writes == 2);

    resetSample(@"com.apple.finder");
    click(button, 1);
    click(button, 2);
    click(button, 3);
    advance(.7);
    assert(!writes);

    // Second click slips a few points across the control boundary.
    click(NSMakePoint(692, 304), 1);
    click(NSMakePoint(696, 304), 2);
    advance(.7);
    assert(!writes);

    // A panel disappeared and another app is now under the pointer.
    click(button, 1);
    windows = @[ row(88, @"Other", 0, NSOffsetRect(small, -340, 0)) ];
    mouse(button, YES, 2, 88, 0);
    mouse(button, NO, 2, 88, 0);
    advance(.7);
    assert(!writes);

    resetSample(@"com.apple.finder");
    for (int i = 1; i <= 2; i++) {
        mouse(gap, YES, i, 77, kCGEventFlagMaskCommand);
        mouse(gap, NO, i, 77, kCGEventFlagMaskCommand);
    }
    mouse(gap, YES, 1, 77, kCGEventFlagMaskCommand);
    mouse(gap, NO, 1, 77, 0);
    click(gap, 2);
    mouse(gap, YES, 1, 77, 0);
    mouse(gap, NO, 1, 77, kCGEventFlagMaskAlternate);
    mouse(gap, YES, 1, 77, 0);
    mouse(gap, NO, 1, 88, 0);
    mouse(gap, YES, 1, 77, 0);
    mouse(gap, NO, 0, 77, 0);
    advance(.6);
    assert(!writes);
}

// These preferences are scoped to the test process. Nothing is saved to
// the app's domain, including when an assertion terminates the test.
static void checkClickModes(void) {
    NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
    NSDictionary *original = [prefs volatileDomainForName:NSArgumentDomain];
    NSPoint edge = {696, 304}, control = {692, 304};
    [prefs setVolatileDomain:@{@"DisableQuickClick" : @YES} forName:NSArgumentDomain];
    resetSample(@"com.apple.finder");
    click(edge, 1);
    assert(!hidden);
    click(control, 2);
    advance(.6);
    assert(!writes);
    click(gap, 1);
    advance(.08);
    assert(!hidden);
    int reads = scans + targetedReads;
    mouse(NSMakePoint(gap.x + 2, gap.y), YES, 2, 77, 0);
    assert(hidden && scans + targetedReads == reads);
    mouse(gap, NO, 2, 77, 0);
    advance(.25);
    assert(!hidden && writes == 2);

    [prefs setVolatileDomain:@{@"DisableEarlyFill" : @YES} forName:NSArgumentDomain];
    resetSample(@"com.apple.finder");
    click(gap, 1);
    click(gap, 2);
    advance(.6);
    assert(!writes);
    frame(full);
    advance(1.2);
    assert(hidden);

    [prefs setVolatileDomain:@{
        @"DisableQuickClick" : @YES,
        @"SingleClickByApp" : @{@"com.apple.finder" : @YES}
    }
                     forName:NSArgumentDomain];
    resetSample(@"com.apple.finder");
    mouse(edge, YES, 1, 77, 0);
    advance(.045);
    mouse(control, NO, 1, 77, 0);
    advance(.6);
    assert(!writes);
    click(gap, 1);
    assert(hidden);
    [prefs setVolatileDomain:original forName:NSArgumentDomain];
}

// Check the same title point under both defaults, two per-app overrides,
// and the global off switch. Only the test process sees these preferences.
static void checkProfileModes(NSString *bundle, NSRect bounds, NSPoint title) {
    NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
    NSDictionary *original = [prefs volatileDomainForName:NSArgumentDomain];
    NSArray *settings = @[
        @{},
        @{@"DisableQuickClick" : @YES},
        @{@"DisableQuickClick" : @YES,
          @"SingleClickByApp" : @{bundle : @YES}},
        @{@"SingleClickByApp" : @{bundle : @NO}},
        @{@"DisableEarlyFill" : @YES,
          @"SingleClickByApp" : @{bundle : @YES}}
    ];
    const DDTitleHit expected[] = {DDFirstRelease, DDDoubleOnly, DDFirstRelease, DDDoubleOnly, DDNoTitle};
    assert(settings.count == sizeof(expected) / sizeof(*expected));
    for (NSUInteger i = 0; i < settings.count; i++) {
        [prefs setVolatileDomain:settings[i] forName:NSArgumentDomain];
        resetSample(bundle);
        frame(bounds);
        advance(.6);
        click(title, 1);
        assert(hidden == (expected[i] == DDFirstRelease));
        advance(.07);
        click(title, 2);
        assert(hidden == (expected[i] != DDNoTitle));
        advance(.3);
        assert(!hidden);
    }
    [prefs setVolatileDomain:original forName:NSArgumentDomain];
}

static NSRect between(NSRect from, NSRect to, double fraction) {
    return NSMakeRect(NSMinX(from) + (NSMinX(to) - NSMinX(from)) * fraction,
                      NSMinY(from) + (NSMinY(to) - NSMinY(from)) * fraction,
                      NSWidth(from) + (NSWidth(to) - NSWidth(from)) * fraction,
                      NSHeight(from) + (NSHeight(to) - NSHeight(from)) * fraction);
}

// The global switches take precedence over per-app exceptions in both
// directions. A double must never generate a transient hide in single-only.
static void checkGlobalClicks(NSString *bundle, NSRect bounds, NSPoint title) {
    NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
    NSDictionary *original = [prefs volatileDomainForName:NSArgumentDomain];
    double delay = NSEvent.doubleClickInterval;
    for (DDTitleClicks mode = DDTitleOff; mode <= DDTitleAdaptive; mode++) {
        for (int override = 0; override <= 1; override++) {
            [prefs setVolatileDomain:@{
                @"TitleBarClicks" : @(mode),
                @"SingleClickByApp" : @{bundle : @(override)}
            }
                             forName:NSArgumentDomain];
            resetSample(bundle);
            frame(bounds);
            advance(.6);
            BOOL quick = mode == DDTitleAdaptive && override;
            click(title, 1);
            assert(hidden == quick);
            advance(delay - .015);
            assert(hidden == quick);
            advance(.045);
            if (!quick) {
                assert(hidden == (mode == DDTitleSingle));
            }
            advance(.4);
            assert(!hidden && writes == ((quick || mode == DDTitleSingle) ? 2 : 0));

            for (double gapFraction = .04; gapFraction < 1; gapFraction += .42) {
                writes = 0;
                click(title, 1);
                advance(gapFraction * MAX(.01, delay - .045));
                assert(hidden == quick);
                mouse(title, YES, 2, 77, 0);
                assert(hidden == !!(mode & DDTitleDouble));
                advance(.04);
                mouse(title, NO, 2, 77, 0);
                advance(delay + .4);
                assert(!hidden && writes == ((mode & DDTitleDouble) ? 2 : 0));
            }
        }
    }
    [prefs setVolatileDomain:original forName:NSArgumentDomain];
}

static void checkPendingSingle(void) {
    NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
    NSDictionary *original = [prefs volatileDomainForName:NSArgumentDomain];
    double delay = NSEvent.doubleClickInterval;
    for (int scenario = 0; scenario < 10; scenario++) {
        [prefs setVolatileDomain:@{@"TitleBarClicks" : @(DDTitleSingle)} forName:NSArgumentDomain];
        resetSample(@"com.apple.finder");
        click(gap, 1);
        assert(!hidden);
        switch (scenario) {
        case 0:
            frame(NSOffsetRect(small, 10, 20));
            break;
        case 1:
            windows = @[];
            break;
        case 2:
            windows = @[ row(88, @"Other", 0, small), windows.firstObject ];
            break;
        case 3:
            click(button, 1);
            break;
        case 4:
            [monitor reloadPreferences];
            break;
        case 5:
            [monitor togglePause];
            [monitor togglePause];
            break;
        case 6:
            [monitor workspaceEvent:[NSNotification
                                        notificationWithName:NSWorkspaceActiveSpaceDidChangeNotification
                                                      object:nil]];
            break;
        case 7: // The second press cancels the pending single even when held.
            mouse(gap, YES, 2, 77, 0);
            advance(delay + .12);
            mouse(gap, NO, 2, 77, 0);
            break;
        case 8: // Zoom approaches the desktop bounds without filling it.
            click(gap, 2);
            for (int j = 1; j <= 18; j++) {
                frame(between(small, geometry.desktop, j / 22.));
                advance(1. / 60);
            }
            break;
        case 9:
            click(gap, 2);
            click(gap, 3);
            break;
        }
        advance(delay + .7);
        assert(!hidden && !writes);
    }
    for (DDTitleClicks mode = DDTitleOff; mode <= DDTitleAdaptive; mode++) {
        [prefs setVolatileDomain:@{@"TitleBarClicks" : @(mode)} forName:NSArgumentDomain];
        resetSample(@"com.apple.finder");
        click(button, 1);
        click(button, 2);
        advance(delay + .6);
        assert(!writes);
        frame(full);
        advance(1.2);
        assert(hidden);
        frame(small);
        advance(.7);
        assert(!hidden);
        mouse(gap, YES, 1, 77, 0);
        advance(.05);
        mouse(NSMakePoint(gap.x, gap.y + 40), NO, 1, 77, 0);
        advance(delay + .6);
        assert(writes == 2);
        NSPoint green = NSMakePoint(414, 291);
        if (@available(macOS 26.0, *)) {
            green = NSMakePoint(432, 306);
        }
        mouse(green, YES, 1, 77, kCGEventFlagMaskAlternate);
        assert(hidden);
        mouse(green, NO, 1, 77, kCGEventFlagMaskAlternate);
        advance(.6);
        assert(!hidden);
    }
    [prefs setVolatileDomain:original forName:NSArgumentDomain];
    puts("Pending single, cancellation, native zoom and actual Fill passed.");
}

// These profiles have a draggable strip above the toolbar. A narrow window
// may have no gap at button height. Keep a usable gap at desktop widths.
static void checkToolbarWidths(void) {
    NSString *apps = [NSString stringWithContentsOfFile:@"Tests/ToolbarApps.txt"
                                               encoding:NSUTF8StringEncoding
                                                  error:NULL];
    assert(apps.length);
    const int widths[] = {420, 500, 620, 740, 840, 1024, 1136, 1280, 1440, 1920, 2160};
    int count = 0;
    for (NSString *bundle in [apps componentsSeparatedByString:@"\n"]) {
        if (!bundle.length) {
            continue;
        }
        count++;
        ToolbarLayout layout = layoutForApp(bundle, @"");
        for (size_t i = 0; i < sizeof(widths) / sizeof(*widths); i++) {
            int w = widths[i];
            NSRect bounds = NSMakeRect(0, 30, w, 640);
            assert(titleHitForLayout(NSMakePoint(w / 2, 36), bounds, layout) == DDFirstRelease);
            assert(titleHitForLayout(NSMakePoint(w / 2, 76), bounds, layout) == DDNoTitle);
            for (int y = 10; y <= 52; y += 14) {
                assert(titleHitForLayout(NSMakePoint(93, 30 + y), bounds, layout) == DDNoTitle);
                assert(titleHitForLayout(NSMakePoint(w - 47, 30 + y), bounds, layout) == DDNoTitle);
            }
            int length = 0, longest = 0, middle = 0;
            for (int x = 112; x < w - 80; x++) {
                DDTitleHit hit = titleHitForLayout(NSMakePoint(x, 54), bounds, layout);
                length = hit == DDFirstRelease ? length + 1 : 0;
                if (length > longest) {
                    longest = length;
                    middle = x - length / 2;
                }
            }
            if (w >= 1024 && longest < 25) {
                NSLog(@"Missing title gap for %@ at %d points", bundle, w);
                abort();
            }
            if (w == 1280) {
                checkProfileModes(bundle, bounds, NSMakePoint(middle, 54));
                checkGlobalClicks(bundle, bounds, NSMakePoint(middle, 54));
            }
        }
    }
    printf("%d toolbar profiles, 11 widths, four switch states, app overrides and legacy settings passed.\n",
           count);
}

// Stable tracked windows should not require a full desktop query every
// other poll, even when predictive frame tracking is turned off.
static void checkIdleWindowReuse(void) {
    NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
    NSDictionary *original = [prefs volatileDomainForName:NSArgumentDomain];
    [prefs setVolatileDomain:@{@"TitleBarClicks" : @(DDTitleOff)} forName:NSArgumentDomain];
    resetSample(@"com.apple.finder");
    advance(3);
    scans = 0;
    advance(60);
    assert(scans > 0 && scans <= 40 && !writes);
    // A second display should not force a full scan. Zooming over there
    // should leave the main Dock visible until the window actually crosses it.
    windows = @[ row(53, @"Other", 0, NSOffsetRect(small, 2560, 0)), windows.firstObject ];
    advance(3);
    scans = 0;
    advance(60);
    assert(scans > 0 && scans <= 40 && !writes);
    windows = @[ row(53, @"Other", 0, NSOffsetRect(full, 2560, 0)), windows.lastObject ];
    advance(1.2);
    assert(!writes);
    windows = @[ row(53, @"Other", 0, NSOffsetRect(small, 0, 460)), windows.lastObject ];
    advance(.8);
    assert(hidden && writes == 1);
    frame(small);
    advance(.6);
    assert(!hidden && writes == 2);
    [prefs setVolatileDomain:original forName:NSArgumentDomain];
}

// Replay the primary-display WeChat click that used to reserve the Dock's
// height until after zoom. The app chooses its destination on mouse-up.
static void checkWeChatZoom(void) {
    NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
    NSDictionary *original = [prefs volatileDomainForName:NSArgumentDomain];
    const NSRect start = {{796, 102}, {1419, 1119}};
    const NSPoint zoom = {843.8, 118.1};
    const NSPoint title = {1550, 120};
    const CGEventFlags option = kCGEventFlagMaskAlternate;
    for (DDTitleClicks mode = DDTitleOff; mode <= DDTitleAdaptive; mode++) {
        [prefs setVolatileDomain:@{
            @"TitleBarClicks" : @(mode),
            @"DisableGreenMenu" : @YES
        }
                         forName:NSArgumentDomain];
        resetSample(@"com.tencent.xinWeChat");
        frame(start);
        advance(.75);
        if (mode == DDTitleOff) {
            click(title, 1);
            advance(NSEvent.doubleClickInterval + .4);
            click(title, 1);
            click(title, 2);
            advance(.6);
            assert(!writes);
        }
        click(zoom, 1);
        advance(.6);
        assert(!writes);
        mouse(zoom, YES, 1, 77, option);
        assert(hidden && writes == 1);
        advance(.112);
        mouse(zoom, NO, 1, 77, option);
        assert(hidden && writes == 1);
        advance(.05);
        for (int i = 1; i <= 19; i++) {
            frame(between(start, full, i / 19.));
            advance(1. / 60);
            assert(hidden && writes == 1);
        }
        advance(.6);
        NSPoint restore = {47.8, 46.1};
        mouse(restore, YES, 1, 77, option);
        advance(.08);
        mouse(restore, NO, 1, 77, option);
        frame(start);
        advance(.35);
        assert(!hidden && writes == 2);

        [monitor togglePause];
        mouse(zoom, YES, 1, 77, option);
        mouse(zoom, NO, 1, 77, option);
        assert(!hidden && writes == 2);
        [monitor togglePause];
        mouse(zoom, YES, 1, 77, option);
        assert(hidden && writes == 3);
        mouse(title, NO, 0, 77, option);
        advance(.25);
        assert(!hidden && writes == 4);
    }
    [prefs setVolatileDomain:original forName:NSArgumentDomain];
    puts("WeChat Option zoom and restore across all four title-bar modes passed.");
}

static void checkOptionZoom(void) {
    const CGEventFlags option = kCGEventFlagMaskAlternate;
    NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
    NSDictionary *original = [prefs volatileDomainForName:NSArgumentDomain];
    BOOL modern = NO;
    if (@available(macOS 26.0, *)) {
        modern = YES;
    }
    NSPoint offsets[] = {modern ? NSMakePoint(62, 16) : NSMakePoint(54, 11),
                         modern ? NSMakePoint(65, 20) : NSMakePoint(60, 20),
                         modern ? NSMakePoint(72, 26) : NSMakePoint(61, 26)};
    for (int i = 0; i < 3; i++) {
        [prefs setVolatileDomain:@{
            @"DisableQuickClick" : @(i == 1),
            @"DisableGreenMenu" : @(i == 2)
        }
                         forName:NSArgumentDomain];
        resetSample(@"com.apple.Safari");
        NSPoint p = NSMakePoint(NSMinX(small) + offsets[i].x, NSMinY(small) + offsets[i].y);
        click(p, 1);
        for (int j = 1; j <= 2; j++) {
            NSPoint other = NSMakePoint(p.x - (modern ? 23 : 20) * j, p.y);
            mouse(other, YES, 1, 77, option);
            mouse(other, NO, 1, 77, option);
        }
        mouse(p, YES, 1, 77, option | kCGEventFlagMaskShift);
        mouse(p, NO, 1, 77, option);
        mouse(p, YES, 1, 88, option);
        mouse(p, NO, 1, 88, option);
        mouse(gap, YES, 1, 77, option);
        mouse(gap, NO, 1, 77, option);
        windows = @[ row(53, @"Other", 0, NSOffsetRect(small, 2560, 0)), windows.firstObject ];
        NSPoint secondary = NSMakePoint(p.x + 2560, p.y);
        mouse(secondary, YES, 1, 53, option);
        mouse(secondary, NO, 1, 53, option);
        advance(.6);
        assert(!writes);

        resetSample(@"com.apple.Safari");
        mouse(p, YES, 1, i ? 77 : 0, option);
        assert(hidden && writes == 1);
        int reads = scans + targetedReads;
        advance(i == 0 ? .012 : i == 1 ? .08 : 1.5);
        assert(hidden && writes == 1 && scans + targetedReads == reads);
        mouse(p, NO, 1, 77, i ? option : 0);
        advance(.15);
        for (int j = 1; j <= 42; j++) {
            frame(between(small, full, j / 42.));
            advance(1. / 60);
            assert(hidden && writes == 1);
        }
        advance(.4);
        NSPoint restore = NSMakePoint(offsets[i].x, NSMinY(full) + offsets[i].y);
        mouse(restore, YES, 2, 77, option);
        mouse(restore, NO, 2, 77, option);
        frame(small);
        advance(.24);
        assert(!hidden && writes == 2);

        mouse(p, YES, 1, 77, option);
        assert(hidden);
        advance(.10);
        mouse(gap, NO, 0, 0, option);
        advance(.10);
        assert(!hidden && writes == 4);
        mouse(p, YES, 1, 77, option);
        mouse(p, NO, 1, 77, option);
        advance(.30);
        assert(!hidden && writes == 6);
        mouse(p, YES, 1, 77, option);
        advance(.9);
        fixtureHeld = NO;
        advance(.25);
        assert(!hidden && writes == 8);
        [prefs setVolatileDomain:@{@"DisableEarlyFill" : @YES} forName:NSArgumentDomain];
        resetSample(@"com.apple.Safari");
        mouse(p, YES, 1, 77, option);
        assert(hidden && writes == 1);
        mouse(p, NO, 1, 77, option);
        advance(.5);
        assert(!hidden && writes == 2);
    }
    [prefs setVolatileDomain:original forName:NSArgumentDomain];

    // The same point can be a zoom button in WeChat or a toolbar
    // control in a standard window. Never widen the global hit area.
    const NSPoint custom[] = {{405.6, 298.1}, {408.3, 298.1}, {405.3, 298},
                              {411.2, 302.4}, {406.8, 302.1}, {409.7, 295.6}};
    for (size_t i = 0; i < sizeof(custom) / sizeof(*custom); i++) {
        resetSample(@"com.apple.Safari");
        mouse(custom[i], YES, 1, 77, option);
        mouse(custom[i], NO, 1, 77, option);
        assert(!writes);

        resetSample(@"com.tencent.xinWeChat");
        NSPoint yellow = NSMakePoint(390, 298);
        mouse(yellow, YES, 1, 77, option);
        mouse(yellow, NO, 1, 77, option);
        NSPoint below = NSMakePoint(407.3, 304);
        mouse(below, YES, 1, 77, option);
        mouse(below, NO, 1, 77, option);
        assert(!writes);
        mouse(custom[i], YES, 1, 77, option);
        assert(hidden && writes == 1);
        advance(.08);
        mouse(custom[i], NO, 1, 77, option);
        frame(full);
        advance(.5);
        assert(hidden && writes == 1);
    }
    puts("Option zoom, restore, long hold, cancellation and control exclusions passed.");
}

static void checkFillAndRestore(void) {
    const double delays[] = {0, .03, .08, .12, .16, .20, .215, .242, .298, .35, .39, .45, .52};
    for (size_t i = 0; i < sizeof(delays) / sizeof(*delays); i++) {
        resetSample(@"com.apple.Safari");
        frame(full);
        advance(1.25);
        assert(hidden);
        NSPoint title = NSMakePoint(535, 54);
        click(title, 1);
        advance(.08);
        click(title, 2);
        for (int j = 1; j <= 24; j++) {
            frame(between(full, small, j / 24.));
            advance(.016);
        }
        advance(delays[i]);
        if (delays[i] >= .20) {
            assert(!hidden);
        }
        title = NSMakePoint(1225, 304);
        click(title, 1);
        advance(.08);
        assert(hidden);
        click(title, 2);
        int before = writes;
        for (int j = 1; j <= 36; j++) {
            frame(between(small, full, j / 36.));
            advance(.016);
            assert(hidden && before == writes);
        }
        advance(.7);
        assert(hidden && before == writes);
    }
}

static void checkDragAndMenu(void) {
    resetSample(@"com.apple.finder");
    mouse(gap, YES, 1, 77, 0);
    advance(.05);
    for (int j = 0; j < 40; j++) {
        NSRect moving = NSOffsetRect(small, 0, 385 + j * 5);
        moving.size.width += j % 3;
        frame(moving);
        fixturePointer = NSMakePoint(gap.x, NSMinY(moving) + 24);
        advance(.03);
        if (NSIntersectsRect(moving, geometry.dock)) {
            assert(hidden);
        }
    }
    assert(hidden && writes == 1);
    frame(small);
    advance(.1);
    assert(!hidden);
    mouse(fixturePointer, NO, 1, 77, 0);
    advance(.65);
    assert(!hidden && writes == 2);
    windows = @[
        row(85, @"ThemeWidgetControlViewService", 101, NSMakeRect(440, 340, 240, 330)), windows.firstObject
    ];
    advance(.55);
    assert(hidden);
    frame(small);
    advance(.36);
    assert(!hidden);

    // The dragged window is behind a small floating palette.
    resetSample(@"com.apple.finder");
    NSDictionary *panel = row(93, @"Palette", 0, NSMakeRect(450, 140, 132, 120));
    windows = @[ panel, windows.firstObject ];
    advance(.6);
    mouse(gap, YES, 1, 77, 0);
    frame(NSOffsetRect(small, 0, 455));
    windows = @[ panel, windows.firstObject ];
    fixturePointer = NSMakePoint(gap.x, gap.y + 455);
    advance(.035);
    assert(hidden);
    mouse(fixturePointer, NO, 0, 77, 0);

    resetSample(@"com.apple.finder");
    mouse(NSMakePoint(gap.x, NSMaxY(small)), YES, 1, 77, 0);
    NSRect taller = small;
    taller.size.height += 455;
    frame(taller);
    fixturePointer = NSMakePoint(gap.x, NSMaxY(taller));
    advance(.035);
    assert(hidden);
    mouse(fixturePointer, NO, 0, 77, 0);
}

static void stackPanels(NSRect rect) {
    NSMutableArray *stack = [NSMutableArray array];
    for (int i = 0; i < 15; i++) {
        [stack addObject:row(100 + i, @"Panel", 0, NSMakeRect(610 + i, 475 + i, 670, 540))];
    }
    [stack addObject:row(77, @"Sample", 0, rect)];
    windows = stack;
}

static void checkCrowdedEdge(void) {
    resetSample(@"com.apple.finder");
    stackPanels(small);
    advance(1);
    mouse(gap, YES, 1, 77, 0);
    advance(.06);
    NSRect edge = NSOffsetRect(small, 0, NSMinY(geometry.dock) - NSMaxY(small));
    const int offsets[] = {1, -1, 2, 0, -2, 1, -1};
    for (size_t i = 0; i < sizeof(offsets) / sizeof(*offsets); i++) {
        NSRect rect = NSOffsetRect(edge, 0, offsets[i]);
        stackPanels(rect);
        fixturePointer = NSMakePoint(gap.x, NSMinY(rect) + 24);
        advance(i ? .14 : .04);
        assert(hidden && writes == 1);
    }
    mouse(fixturePointer, NO, 0, 77, 0);
    advance(.11);
    assert(!hidden && writes == 2);
}

static void checkFastDrop(void) {
    // The pointer can cross the Dock without moving a window at all.
    // Then test a real translation, both with and without a final held sample.
    for (int i = 0; i < 3; i++) {
        resetSample(@"com.apple.finder");
        stackPanels(small);
        advance(.7);
        mouse(gap, YES, 1, 77, 0);
        advance(.08);
        NSPoint p = {gap.x, gap.y + 455};
        if (i) {
            NSRect rect = NSOffsetRect(small, 0, 455);
            rect.size.width++;
            stackPanels(rect);
        }
        if (i != 2) {
            fixturePointer = p;
            [monitor sampleTopDrag:p held:YES time:fixtureTime];
            advance(.012);
            assert(hidden == (i == 1));
        }
        mouse(p, NO, 0, 77, 0);
        advance(.018);
        assert(hidden == (i > 0) && writes == (i > 0));
    }
}

// Only the window leaving Fill determines when shrinking has finished.
// A palette can stay at the front of the window list the entire time.
static void checkCoveredRestore(void) {
    for (int clicked = 0; clicked <= 1; clicked++) {
        resetSample(@"com.apple.Safari");
        stackPanels(full);
        advance(1.25);
        assert(hidden);
        if (clicked) {
            NSPoint title = {535, 54};
            click(title, 1);
            advance(.08);
            click(title, 2);
        }
        for (int i = 1; i <= 42; i++) {
            stackPanels(between(full, small, i / 42.));
            advance(1. / 60);
            assert(hidden && writes == 1);
        }
        advance(.19);
        assert(!hidden && writes == 2);
    }
}

// A custom toolbar can put a draggable gap in an estimated control area.
// Observe the window identified by the click, even behind many palettes.
static void checkCoveredFill(void) {
    for (int tile = 0; tile <= 1; tile++) {
        resetSample(@"com.apple.Safari");
        stackPanels(small);
        advance(.8);
        NSPoint uncertain = {910, 304};
        click(uncertain, 1);
        advance(.08);
        click(uncertain, 2);
        assert(!hidden && !writes);
        NSRect end = tile ? NSMakeRect(1280, 30, 1280, 1324) : geometry.desktop;
        for (int i = 1; i <= 42; i++) {
            stackPanels(between(small, end, i / 42.));
            advance(1. / 60);
            if (i >= 7) {
                assert(hidden != tile && writes == !tile);
            }
        }
        advance(.8);
        assert(hidden != tile && writes == !tile);
    }
}

static void checkGenie(void) {
    const NSRect normal = {{308, 392}, {1920, 948}};
    const NSRect icon = {{1300, 1380}, {45, 55}};
    for (int held = 0; held <= 1; held++) {
        for (int steps = 28; steps <= 32; steps++) {
            resetSample(@"com.microsoft.VSCode");
            frame(normal);
            advance(1);
            fixtureHeld = held;
            fixturePointer = NSMakePoint(NSMidX(icon), NSMidY(icon));
            for (int i = 0; i <= steps; i++) {
                frame(between(normal, icon, (double)i / steps));
                advance(.011);
            }
            windows = @[];
            advance(.35);
            for (int i = 0; i <= steps; i++) {
                NSRect r = between(icon, normal, (double)i / steps);
                frame(
                    NSMakeRect(round(r.origin.x), round(r.origin.y), round(NSWidth(r)), round(NSHeight(r))));
                advance(.011);
            }
            fixtureHeld = NO;
            advance(1.2);
            assert(!hidden && !writes);
        }
    }
}

static void checkDisplayAndHolds(void) {
    for (int i = 0; i < 2; i++) {
        resetSample(@"com.apple.finder");
        NSPoint p = NSMakePoint(685 + 2560 * i, 634);
        windows = @[ windows.firstObject, row(53, @"Other", 0, NSOffsetRect(small, 2560, 0)) ];
        advance(.8);
        int initial = scans;
        mouse(p, YES, 1, i ? 53 : 77, 0);
        advance(4);
        mouse(p, NO, 1, i ? 53 : 77, 0);
        assert(!writes && scans - initial < (i ? 25 : 80));
    }

    resetSample(@"com.apple.finder");
    mouse(gap, YES, 1, 77, 0);
    DDGeometry old = geometry;
    geometry.screen = NSOffsetRect(geometry.screen, 2560, 0);
    geometry.desktop = NSOffsetRect(geometry.desktop, 2560, 0);
    geometry.dock = NSOffsetRect(geometry.dock, 2560, 0);
    [monitor
        workspaceEvent:[NSNotification notificationWithName:NSApplicationDidChangeScreenParametersNotification
                                                     object:nil]];
    mouse(gap, NO, 1, 77, 0);
    advance(.7);
    assert(!writes);
    geometry = old;
}

static void checkBlockerReplacement(void) {
    resetSample(@"com.apple.finder");
    frame(full);
    advance(1.2);
    assert(hidden);
    windows = @[ row(78, @"Other", 0, NSOffsetRect(small, 0, 455)), row(77, @"Sample", 0, small) ];
    advance(.75);
    assert(hidden && writes == 1);
    frame(small);
    advance(.5);
    assert(!hidden && writes == 2);
}

// Both Fill and a half tile can start after the popover has disappeared.
// A delayed animation must neither uncover the Dock midway through Fill
// nor leave it hidden after a tile finishes above the reserved edge.
static void checkDelayedAnimation(void) {
    const NSRect destinations[] = {full, geometry.desktop, NSMakeRect(0, 30, 1280, 1324),
                                   NSMakeRect(85, 52, 2000, 1100)};
    for (int trigger = 0; trigger < 3; trigger++) {
        for (int i = 0; i < 4; i++) {
            resetSample(@"com.apple.finder");
            NSRect start = small;
            if (trigger == 0) {
                windows = @[
                    row(98, @"ThemeWidgetControlViewService", 101, NSMakeRect(400, 340, 260, 236)),
                    row(76, @"Overlay", 0, NSMakeRect(425, 340, 126, 126)),
                    row(75, @"Panel", 0, NSMakeRect(1580, 340, 400, 440)), windows.firstObject
                ];
                advance(.75);
            } else if (trigger == 1) {
                mouse(gap, YES, 1, 77, 0);
                advance(.06);
                start = NSOffsetRect(small, 0, -250);
                mouse(NSMakePoint(1020, 10), NO, 0, 77, 0);
            } else {
                click(gap, 1);
                advance(.08);
                click(gap, 2);
            }
            assert(hidden);
            frame(start);
            advance(.15);
            for (int step = 1; step <= 42; step++) {
                NSRect rect = between(start, destinations[i], step / 42.);
                if (i % 2) {
                    stackPanels(rect);
                } else {
                    frame(rect);
                }
                advance(1. / 60);
                if (i < 2) {
                    assert(hidden && writes == 1);
                }
            }
            advance(.45);
            assert(hidden == (i < 2) && writes == (i < 2 ? 1 : 2));
        }
    }
}

static void screenChange(void) {
    [monitor
        workspaceEvent:[NSNotification notificationWithName:NSApplicationDidChangeScreenParametersNotification
                                                     object:nil]];
}

static void checkReservation(void) {
    DDGeometry saved = geometry;
    NSRect display = NSMakeRect(-2560, 125, 2560, 1440);
    assert(dockInset(display, NSMakeRect(-2560, 155, 2560, 1319), 2) == 91);
    assert(dockInset(display, NSMakeRect(-2469, 155, 2469, 1410), 3) == 91);
    assert(dockInset(display, NSMakeRect(-2560, 155, 2469, 1410), 4) == 91);
    assert(dockInset(display, NSMakeRect(-2560, 155, 2560, 1410), 2) == 0);
    geometry.desktop.size.height = 1319;
    geometry.dock.origin.y = 1349;
    geometry.dock.size.height = geometry.depth = 91;
    geometry.reservedDepth = geometry.measuredDepth = 91;

    // Reproduce the captured Safari trace. The flag flips but both real
    // measurements stay at 91. The warning must never send a signal by itself.
    resetSample(@"com.apple.Safari");
    __block int warnings = 0, cleared = 0;
    monitor.dockStatusChanged = ^(BOOL stalled) {
        if (stalled) {
            warnings++;
        } else {
            cleared++;
        }
    };
    frame(geometry.desktop);
    advance(1.8);
    assert(hidden && !monitor.dockStalled && !warnings);
    advance(2);
    assert(monitor.dockStalled && warnings == 1 && writes == 1);
    advance(30);
    assert(!dockRestarts && warnings == 1 && writes == 1 && !cleared);
    assert([monitor restartStalledDock]);
    assert(dockRestarts == 1 && !monitor.dockStalled && cleared == 1);
    [monitor restartStalledDock];
    int before = scans;
    advance(1);
    assert(scans == before && dockRestarts == 1);
    geometry.measuredDepth = geometry.reservedDepth = 0;
    advance(4);
    assert(hidden && !monitor.dockStalled && writes == 1);

    // A real app may choose a smaller window even on a healthy desktop.
    // A temporarily revealed Dock also must not trigger the warning.
    geometry.measuredDepth = 91;
    screenChange();
    advance(4);
    assert(!monitor.dockStalled && warnings == 1);
    geometry.measuredDepth = 0;
    geometry.reservedDepth = 91;
    screenChange();
    advance(4);
    assert(!monitor.dockStalled);
    geometry.measuredDepth = 91;
    screenChange();
    advance(1.6);
    geometry.reservedDepth = 0;
    screenChange();
    advance(4);
    assert(!monitor.dockStalled && warnings == 1);

    // Self-recovery with the menu open invalidates the action.
    geometry.reservedDepth = 91;
    screenChange();
    advance(3);
    assert(monitor.dockStalled && warnings == 2);
    geometry.reservedDepth = geometry.measuredDepth = 0;
    [monitor restartStalledDock];
    assert(!monitor.dockStalled && dockRestarts == 1);

    // A changed Dock, display switch or pause cannot inherit a repair.
    geometry.reservedDepth = geometry.measuredDepth = 91;
    screenChange();
    advance(3);
    assert(monitor.dockStalled);
    fixtureDockPID++;
    assert(![monitor restartStalledDock] && dockRestarts == 1);
    geometry.screen = NSOffsetRect(geometry.screen, 2560, 0);
    screenChange();
    [monitor restartStalledDock];
    assert(!monitor.dockStalled && dockRestarts == 1);
    geometry.screen = saved.screen;
    screenChange();
    advance(3);
    assert(monitor.dockStalled);
    [monitor togglePause];
    [monitor restartStalledDock];
    assert(!monitor.dockStalled && !hidden && dockRestarts == 1);

    // Restoring a failed Fill must leave enough time to open the menu.
    resetSample(@"com.apple.finder");
    frame(geometry.desktop);
    advance(4);
    assert(monitor.dockStalled);
    frame(small);
    advance(2);
    assert(!hidden && monitor.dockStalled);
    advance(61);
    assert(!monitor.dockStalled && dockRestarts == 1);
    // Three short attempts can expose the same failure without leaving
    // any single window filled long enough for three consecutive readings.
    resetSample(@"com.apple.finder");
    for (int i = 0; i < 3; i++) {
        frame(geometry.desktop);
        [monitor tick:nil];
        advance(.15);
        assert(hidden);
        advance(.85);
        assert(monitor.dockStalled == (i == 2));
        frame(small);
        advance(.65);
        assert(!hidden);
    }
    assert(dockRestarts == 1);
    resetSample(@"com.apple.finder");
    for (int i = 0; i < 3; i++) {
        frame(geometry.desktop);
        [monitor tick:nil];
        advance(1);
        frame(small);
        advance(11);
        assert(!monitor.dockStalled && !hidden);
    }
    geometry = saved;
    puts("Dock reservation, delayed release, manual repair, display and PID changes passed.");
}

void checkInteractions(void) {
    timer = [NSTimer timerWithTimeInterval:10
                                   repeats:NO
                                     block:^(NSTimer *unused){
                                     }];
    checkClickRecipients();
    checkClickModes();
    checkIdleWindowReuse();
    checkWeChatZoom();
    checkPendingSingle();
    checkToolbarWidths();
    checkOptionZoom();
    checkFillAndRestore();
    checkDragAndMenu();
    checkCrowdedEdge();
    checkFastDrop();
    checkCoveredRestore();
    checkCoveredFill();
    checkGenie();
    checkDisplayAndHolds();
    checkBlockerReplacement();
    checkDelayedAnimation();
    checkReservation();
    [monitor stop];
    monitor = nil;
    timer = nil;
    puts("Clicks, 13 restore timings, drag, resize, menu, displays and blocker replacement passed.");
}
