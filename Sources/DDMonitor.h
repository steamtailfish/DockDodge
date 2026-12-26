#import "DDMotion.h"

// Owned by the application delegate. All input and polling run on the main thread.
@interface DDMonitor : NSObject
@property (nonatomic, readonly) BOOL ready, paused;
@property (nonatomic, readonly) Reason reason;
@property (nonatomic, readonly) BOOL dockStalled;
@property (nonatomic, copy) void (^dockStatusChanged)(BOOL stalled);
- (BOOL)restartStalledDock;
- (void)start;
- (void)stop;
- (void)togglePause;
- (void)reloadPreferences;
@end
