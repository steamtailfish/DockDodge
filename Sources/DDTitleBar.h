#import <Cocoa/Cocoa.h>

typedef NS_ENUM(NSInteger, DDTitleHit) { DDNoTitle, DDDoubleOnly, DDFirstRelease };
// Keep only the layout between mouse events, without retaining app metadata.
typedef enum ToolbarLayout : NSInteger ToolbarLayout;
ToolbarLayout layoutForApp(NSString *bundle, NSString *owner);
BOOL zoomButtonAt(NSPoint point, NSRect frame, ToolbarLayout layout);
DDTitleHit titleHitForLayout(NSPoint point, NSRect frame, ToolbarLayout layout);
DDTitleHit titleHit(NSPoint point, NSRect frame, NSString *bundle, NSString *owner);
BOOL firstClickSpace(NSString *bundle, NSString *owner, CGFloat x, CGFloat y, CGFloat width);
