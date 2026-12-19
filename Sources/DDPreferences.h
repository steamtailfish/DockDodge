#import <Cocoa/Cocoa.h>

extern NSString *const appModesKey;
BOOL defaultSingle(void);
BOOL useSingle(NSString *bundle);
BOOL earlyFillEnabled(void);
BOOL greenMenuEnabled(void);
void setGreenMenuEnabled(BOOL enabled);
void saveMode(BOOL off, BOOL doubleOnly);
void saveOverride(NSString *bundle, NSNumber *single);
void migrateChatSetting(void);
