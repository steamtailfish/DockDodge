#import "DDMotion.h"

// Owned by the application delegate. All input and polling run on the main thread.
@interface DDMonitor : NSObject
@property (nonatomic, readonly) BOOL ready, paused;
@property (nonatomic, readonly) Reason reason;
- (void)start;
- (void)stop;
- (void)togglePause;
- (void)reloadPreferences;
@end
