#import <Cocoa/Cocoa.h>

typedef NS_OPTIONS(NSUInteger, DDTitleClicks) {
    DDTitleOff = 0,
    DDTitleSingle = 1 << 0,
    DDTitleDouble = 1 << 1,
    DDTitleAdaptive = DDTitleSingle | DDTitleDouble
};

extern NSString *const appModesKey;
BOOL defaultSingle(void);
BOOL useSingle(NSString *bundle);
DDTitleClicks titleClicks(void);
void setTitleClicks(DDTitleClicks clicks);
BOOL greenMenuEnabled(void);
void setGreenMenuEnabled(BOOL enabled);
void saveOverride(NSString *bundle, NSNumber *single);
void migrateChatSetting(void);
