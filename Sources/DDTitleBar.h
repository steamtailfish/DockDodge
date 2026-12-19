#import <Cocoa/Cocoa.h>

typedef NS_ENUM(NSInteger, DDTitleHit) { DDNoTitle, DDDoubleOnly, DDFirstRelease };
DDTitleHit titleHit(NSPoint point, NSRect frame, NSString *bundle, NSString *owner);
BOOL firstClickSpace(NSString *bundle, NSString *owner, CGFloat x, CGFloat y, CGFloat width);
