#import <Cocoa/Cocoa.h>

#import "DDDock.h"
#import "DDMotion.h"
#import "DDTitleBar.h"

typedef struct {
    WindowSample front, candidate;
    Reason reason;
    BOOL growing, expanding, moving;
} DDObservation;

typedef struct {
    WindowSample nearby;
    CGWindowID title;
    BOOL single;
    ToolbarLayout layout;
} DDClickTarget;

typedef NS_ENUM(NSInteger, DDProbe) { DDStable, DDChanged, DDGrowing };
uint64_t windowOrder(void);
@interface DDWindowTracker : NSObject
@property (nonatomic, readonly) BOOL hasTargets, fullyTracked;
// When Fill prediction is disabled, use the same bounded list to catch
// movement onto the Dock display without scanning all windows each time.
@property (nonatomic) BOOL boundsOnly;
@property (nonatomic) CGWindowID preferredWindow;

- (void)invalidate;
- (void)trackOnly:(WindowSample)window;
- (WindowSample)lastSample:(CGWindowID)number;
- (DDObservation)scan:(DDGeometry)geometry greenMenu:(BOOL)enabled;
- (DDProbe)probe;
- (DDClickTarget)hitAt:(NSPoint)point screen:(NSRect)screen recipient:(CGWindowID)recipient;
@end
