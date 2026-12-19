#import "DDPreferences.h"

NSString *const appModesKey = @"SingleClickByApp";

static NSString *const titleClicksKey = @"TitleBarClicks";

BOOL defaultSingle(void) {
    NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
    // A legacy double-first setup can have explicit single-click exceptions.
    // Keep its old automatic choice until the user changes the global switches.
    return ![prefs boolForKey:@"DisableQuickClick"] || [prefs objectForKey:titleClicksKey] != nil;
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

DDTitleClicks titleClicks(void) {
    NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
    NSNumber *saved = [prefs objectForKey:titleClicksKey];
    if (saved) {
        return saved.unsignedIntegerValue & DDTitleAdaptive;
    }
    if ([prefs boolForKey:@"DisableEarlyFill"]) {
        return DDTitleOff;
    }
    if (!defaultSingle() && ![[prefs dictionaryForKey:appModesKey].allValues containsObject:@YES]) {
        return DDTitleDouble;
    }
    return DDTitleAdaptive;
}

void setTitleClicks(DDTitleClicks clicks) {
    [NSUserDefaults.standardUserDefaults setInteger:clicks forKey:titleClicksKey];
}

BOOL greenMenuEnabled(void) {
    return ![NSUserDefaults.standardUserDefaults boolForKey:@"DisableGreenMenu"];
}

void setGreenMenuEnabled(BOOL enabled) {
    [NSUserDefaults.standardUserDefaults setBool:!enabled forKey:@"DisableGreenMenu"];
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
