//! WindowServer provides two very different sorts of CFArray: raw window
//! IDs for ordering/probes, and property-list dictionaries for snapshots.
//! Keep those representations separate. Never copy the whole list into Rust.
use super::{Mac, dock, prefs};
use crate::{
    motion::Sample,
    toolbar::Layout,
    tracker::{CAPACITY, Query, WindowInfo, WindowList, WindowSource},
};
use objc2_app_kit::{NSApplicationActivationPolicy, NSRunningApplication};
use objc2_core_foundation::{
    CFArray, CFBoolean, CFDictionary, CFNumber, CFRetained, CFString, CFType, CGRect,
};
use objc2_core_graphics::{self as cg, CGWindowListOption as Options};
use objc2_foundation::{NSString, ns_string};
use std::{ffi::c_void, ptr};

fn options() -> Options {
    Options::OptionOnScreenOnly | Options::ExcludeDesktopElements
}

#[derive(Default)]
pub(super) struct TargetIds {
    ids: [u32; CAPACITY],
    list: Option<CFRetained<CFArray>>,
}
impl TargetIds {
    fn query(&mut self, samples: &[Sample]) -> Option<CFRetained<CFArray>> {
        if samples.is_empty() || samples.len() > CAPACITY {
            return None;
        }
        let mut ids = [0; CAPACITY];
        for (id, s) in ids.iter_mut().zip(samples) {
            *id = s.id;
        }
        if self.ids != ids || self.list.is_none() {
            let mut raw = ids.map(|id| id as usize as *const c_void);
            // SAFETY: Core Graphics takes raw IDs in pointer slots, without
            // CF object callbacks. CFArrayCreate copies the slots immediately.
            self.list = unsafe {
                CFArray::new(None, raw.as_mut_ptr(), samples.len() as isize, ptr::null())
            };
            self.ids = ids;
        }
        // SAFETY: Only the non-retaining array of IDs above is passed here.
        unsafe { cg::CGWindowListCreateDescriptionFromArray(Some(self.list.as_deref()?)) }
    }
}

type Properties = CFDictionary<CFString, CFType>;
pub(super) struct Rows(CFRetained<CFArray<Properties>>);
struct Row<'a>(&'a Properties);

impl WindowSource for Mac {
    type Rows = Rows;
    fn order(&self) -> u64 {
        let Some(ids) = cg::CGWindowListCreate(options(), 0) else {
            return 0;
        };
        let mut hash = 14695981039346656037u64;
        for i in 0..ids.len() {
            // SAFETY: This immutable list contains raw IDs, never dereference them.
            let id = unsafe { ids.value_at_index(i as isize) } as usize;
            hash = (hash ^ id as u64).wrapping_mul(1099511628211);
        }
        hash
    }
    fn windows(&self, query: Query<'_>) -> Option<Rows> {
        let rows = match query {
            Query::All => cg::CGWindowListCopyWindowInfo(options(), 0),
            Query::Recipient(id) => {
                cg::CGWindowListCopyWindowInfo(Options::OptionIncludingWindow, id)
            }
            Query::Tracked(ids) => self.targets.borrow_mut().query(ids),
        }?;
        // SAFETY: All three CGWindow description APIs return immutable
        // arrays of dictionaries with CFString keys and CF object values.
        Some(Rows(unsafe { CFRetained::cast_unchecked(rows) }))
    }
}

impl WindowList for Rows {
    fn len(&self) -> usize {
        self.0.len()
    }
    fn row(&self, index: usize) -> impl WindowInfo + '_ {
        assert!(index < self.len());
        // SAFETY: Bounds checked, immutable, borrowed only for this scan.
        Row(unsafe { self.0.get_unchecked(index as isize) })
    }
}
impl Row<'_> {
    fn get(&self, key: &CFString) -> Option<&CFType> {
        // SAFETY: The dictionary is owned by the immutable snapshot.
        unsafe { self.0.get_unchecked(key) }
    }
    fn number(&self, key: &CFString) -> Option<&CFNumber> {
        self.get(key)?.downcast_ref()
    }
    fn owner(&self) -> Option<&NSString> {
        let s: &CFString = self
            .get(unsafe { cg::kCGWindowOwnerName })?
            .downcast_ref()?;
        Some(s.as_ref())
    }
    fn app(&self) -> Option<objc2::rc::Retained<NSRunningApplication>> {
        let pid = self.number(unsafe { cg::kCGWindowOwnerPID })?.as_i32()?;
        NSRunningApplication::runningApplicationWithProcessIdentifier(pid)
    }
}
impl WindowInfo for Row<'_> {
    fn layer(&self) -> i32 {
        self.number(unsafe { cg::kCGWindowLayer })
            .and_then(CFNumber::as_i32)
            .unwrap_or(i32::MIN)
    }
    fn onscreen(&self) -> bool {
        self.get(unsafe { cg::kCGWindowIsOnscreen })
            .and_then(CFType::downcast_ref::<CFBoolean>)
            .is_some_and(CFBoolean::as_bool)
    }
    fn sample(&self) -> Option<Sample> {
        // SAFETY: The kCGWindow symbols are immutable framework constants.
        if self.number(unsafe { cg::kCGWindowAlpha })?.as_f64()? < 0.05
            || self.owner() == Some(ns_string!("WindowManager"))
        {
            return None;
        }
        let bounds = self
            .get(unsafe { cg::kCGWindowBounds })?
            .downcast_ref::<CFDictionary>()?;
        let mut r = CGRect::default();
        // SAFETY: This is the system's bounds dictionary, and r is writable.
        if !unsafe { cg::CGRectMakeWithDictionaryRepresentation(Some(bounds), &mut r) } {
            return None;
        }
        let id = self
            .number(unsafe { cg::kCGWindowNumber })?
            .as_i64()?
            .try_into()
            .ok()?;
        Some(Sample {
            id,
            rect: dock::rect(r),
        })
    }
    fn green_menu(&self) -> bool {
        self.owner() == Some(ns_string!("ThemeWidgetControlViewService"))
    }
    fn visible_app(&self) -> bool {
        let Some(app) = self.app() else {
            return false;
        };
        if app.activationPolicy() == NSApplicationActivationPolicy::Prohibited || app.isHidden() {
            return false;
        }
        let bundle = app.bundleIdentifier();
        bundle.as_deref() != Some(ns_string!("com.apple.dock"))
            && bundle.as_deref() != Some(ns_string!("com.apple.WindowManager"))
    }
    fn profile(&self) -> (Layout, bool) {
        // Executed only for a title hit, never on an idle tick.
        let bundle = self.app().and_then(|a| a.bundleIdentifier());
        let layout = Layout::identify(
            &bundle
                .as_deref()
                .map(ToString::to_string)
                .unwrap_or_default(),
            &self.owner().map(ToString::to_string).unwrap_or_default(),
        );
        (layout, prefs::single_for(bundle.as_deref()))
    }
}
