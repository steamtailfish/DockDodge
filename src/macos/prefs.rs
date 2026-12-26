//! Read the same defaults domain as the original app. Keep the per-app
//! dictionary intact when either title-bar switch is turned off.
use crate::monitor::{Mode, Settings};
use objc2::rc::Retained;
use objc2_foundation::{NSMutableCopying, NSNumber, NSString, NSUserDefaults, ns_string};

pub fn defaults() -> Retained<NSUserDefaults> {
    NSUserDefaults::standardUserDefaults()
}

fn modes_key() -> &'static NSString {
    ns_string!("SingleClickByApp")
}
fn title_key() -> &'static NSString {
    ns_string!("TitleBarClicks")
}
fn legacy_key() -> &'static NSString {
    ns_string!("DisableQuickClick")
}
fn green_key() -> &'static NSString {
    ns_string!("DisableGreenMenu")
}

pub fn settings() -> Settings {
    let d = defaults();
    let mode = if d.objectForKey(title_key()).is_some() {
        Mode::from_bits(d.integerForKey(title_key()) as usize)
    } else if d.boolForKey(ns_string!("DisableEarlyFill")) {
        Mode::Off
    } else if d.boolForKey(legacy_key())
        && d.dictionaryForKey(modes_key())
            .is_none_or(|m| m.count() == 0)
    {
        Mode::Double
    } else {
        Mode::Adaptive
    };
    Settings {
        mode,
        green: !d.boolForKey(green_key()),
    }
}
pub fn toggle_title(bit: Mode) {
    defaults().setInteger_forKey((settings().mode as isize) ^ (bit as isize), title_key());
}
pub fn toggle_green() {
    defaults().setBool_forKey(settings().green, green_key());
}

pub fn override_for(id: &NSString) -> Option<bool> {
    defaults()
        .dictionaryForKey(modes_key())?
        .objectForKey(id)?
        .downcast_ref::<NSNumber>()
        .map(|n| n.boolValue())
}
pub fn single_for(id: Option<&NSString>) -> bool {
    id.and_then(override_for).unwrap_or_else(|| {
        let d = defaults();
        !d.boolForKey(legacy_key()) || d.objectForKey(title_key()).is_some()
    })
}
pub fn save_override(id: &NSString, choice: Option<bool>) {
    let d = defaults();
    let choices = d
        .dictionaryForKey(modes_key())
        .map(|v| v.mutableCopy())
        .unwrap_or_default();
    if let Some(value) = choice {
        choices.insert(id, &NSNumber::numberWithBool(value));
    } else {
        choices.removeObjectForKey(id);
    }
    if choices.count() == 0 {
        d.removeObjectForKey(modes_key());
    } else {
        // SAFETY: The only new entry is a string key with a Boolean value.
        unsafe {
            d.setObject_forKey(Some(&choices), modes_key());
        }
    }
}
pub fn migrate() {
    let d = defaults();
    let chat = ns_string!("ChatGPTQuickClick");
    if !d.boolForKey(chat) {
        return;
    }
    if d.objectForKey(legacy_key()).is_none() {
        d.setBool_forKey(true, legacy_key());
    }
    let id = ns_string!("com.openai.chat");
    if d.boolForKey(legacy_key()) && override_for(id).is_none() {
        save_override(id, Some(true));
    }
    d.removeObjectForKey(chat);
}
pub fn fallback_depth() -> f64 {
    defaults()
        .persistentDomainForName(ns_string!("com.apple.dock"))
        .and_then(|d| d.objectForKey(ns_string!("tilesize")))
        .and_then(|x| x.downcast_ref::<NSNumber>().map(|n| n.doubleValue()))
        .unwrap_or(48.)
        + 26.
}
