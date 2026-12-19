#import <Cocoa/Cocoa.h>

#import "DDDock.h"
#import "DDMotion.h"

typedef struct {
    WindowSample front, candidate;
    Reason reason;
    BOOL growing;
} DDObservation;

typedef struct {
    WindowSample nearby;
    CGWindowID title;
    BOOL single;
} DDClickTarget;

typedef NS_ENUM(NSInteger, DDProbe) { DDStable, DDChanged, DDGrowing };
uint64_t windowOrder(void);
@interface DDWindowTracker : NSObject
@property (nonatomic, readonly) BOOL hasTargets, fullyTracked;

- (void)invalidate;
- (void)trackBlocker:(WindowSample)window;
- (DDObservation)scan:(DDGeometry)geometry greenMenu:(BOOL)enabled;
- (DDProbe)probe;
- (DDClickTarget)hitAt:(NSPoint)point screen:(NSRect)screen;
@end
