#import <Cocoa/Cocoa.h>
typedef NS_ENUM(NSInteger, Reason) { Unknown = -1, Clear, Overlap, Fill, GreenMenu };

typedef struct {
    CGWindowID number;
    NSRect bounds;
} WindowSample;

typedef struct {
    WindowSample sample;
    double since;
} PendingOverlap;

// Only sample a bounded number of normal windows between full scans.
enum { MaxFillTargets = 8 };

typedef struct {
    WindowSample entries[MaxFillTargets];
    int count;
} FillTargets;

typedef struct {
    CGWindowID number;
    double changed;
} Restore;

BOOL needsConfirmation(PendingOverlap *pending, WindowSample candidate, double now);
BOOL expanding(WindowSample before, WindowSample after);
BOOL isTranslation(WindowSample before, WindowSample after, BOOL held);
BOOL isLiveResize(WindowSample before, WindowSample after, NSPoint pointer);
Reason classify(NSRect w, NSRect dock, NSRect area);
BOOL headingForFill(NSRect start, NSRect current, NSRect desktop);
BOOL movingToDesktop(const FillTargets *targets, CGWindowID number, NSRect current, NSRect desktop);
BOOL settling(Restore *restore, WindowSample before, WindowSample after, NSRect desktop, double now);
