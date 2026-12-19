#import "DDPreferences.h"

NSString *const appModesKey = @"SingleClickByApp";

BOOL defaultSingle(void) {
    return ![NSUserDefaults.standardUserDefaults boolForKey:@"DisableQuickClick"];
}

BOOL useSingle(NSString *bundle) {
    NSNumber *choice =
        bundle.length ? [NSUserDefaults.standardUserDefaults dictionaryForKey:appModesKey][bundle] : nil;
    return choice ? choice.boolValue : defaultSingle();
}

void migrateChatSetting(void) {
    NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
    if (![prefs boolForKey:@"ChatGPTQuickClick"]) {
        return;
    }
    // Previously "ChatGPT only" could be saved without a global setting.
    if (![prefs objectForKey:@"DisableQuickClick"]) {
        [prefs setBool:YES forKey:@"DisableQuickClick"];
    }
    if ([prefs boolForKey:@"DisableQuickClick"]) {
        NSMutableDictionary *choices =
            [[prefs dictionaryForKey:appModesKey] mutableCopy] ?: [NSMutableDictionary new];
        if (!choices[@"com.openai.chat"]) {
            choices[@"com.openai.chat"] = @YES;
        }
        [prefs setObject:choices forKey:appModesKey];
    }
    [prefs removeObjectForKey:@"ChatGPTQuickClick"];
}

BOOL earlyFillEnabled(void) {
    return ![NSUserDefaults.standardUserDefaults boolForKey:@"DisableEarlyFill"];
}

BOOL greenMenuEnabled(void) {
    return ![NSUserDefaults.standardUserDefaults boolForKey:@"DisableGreenMenu"];
}

void setGreenMenuEnabled(BOOL enabled) {
    [NSUserDefaults.standardUserDefaults setBool:!enabled forKey:@"DisableGreenMenu"];
}

void saveMode(BOOL off, BOOL doubleOnly) {
    NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
    [prefs setBool:off forKey:@"DisableEarlyFill"];
    if (!off) {
        [prefs setBool:doubleOnly forKey:@"DisableQuickClick"];
    }
}

void saveOverride(NSString *bundle, NSNumber *single) {
    if (!bundle.length) {
        return;
    }
    NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *choices =
        [[prefs dictionaryForKey:appModesKey] mutableCopy] ?: [NSMutableDictionary new];
    choices[bundle] = single;
    [prefs setObject:choices forKey:appModesKey];
}
