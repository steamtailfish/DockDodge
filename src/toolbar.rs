//! Location heuristics only. DockDodge never asks for Accessibility access.
use crate::geometry::{Point, Rect};

#[derive(Copy, Clone, Debug, Eq, PartialEq, Default)]
pub enum Hit {
    #[default]
    None,
    DoubleOnly,
    FirstRelease,
}

#[derive(Copy, Clone, Debug, Eq, PartialEq, Default)]
pub enum Layout {
    #[default]
    Regular,
    Safari,
    WeChat,
    Chat,
    Sidebar,
    Navigation,
    Inspector,
    Document,
    CenterSelector,
    CenterSearch,
    BrowserTabs,
    EditorTabs,
    Activity,
    BibDesk,
    Calendar,
    Chrome,
    Clock,
    Code,
    Console,
    Contacts,
    Dictionary,
    Finder,
    Mail,
    Movie,
    Music,
    Netdisk,
    Notes,
    OfficeTabs,
    Outlook,
    Photos,
    Preview,
    Shortcuts,
    UpperStrip,
    Zotero,
}

impl Layout {
    pub fn identify(bundle: &str, owner: &str) -> Self {
        use Layout::*;
        if owner.starts_with("Safari") || bundle.starts_with("com.apple.Safari") {
            return Safari;
        }
        if matches!(owner, "微信" | "WeChat" | "Weixin") || bundle == "com.tencent.xinWeChat" {
            return WeChat;
        }
        if matches!(bundle, "com.openai.chat" | "com.openai.codex") || owner == "ChatGPT" {
            return Chat;
        }
        match bundle {
            "com.google.Chrome" => Chrome,
            id if id.starts_with("com.google.Chrome.app.") => Document,
            id if id.starts_with("com.google.Chrome") => BrowserTabs,
            id if id.starts_with("com.microsoft.VSCode") => Code,
            "com.apple.finder" => Finder,
            "com.apple.Preview" => Preview,
            "com.apple.DiskUtility" | "com.apple.Automator" | "net.sourceforge.skim-app.skim" => {
                Navigation
            }
            "com.apple.Maps"
            | "com.bambulab.bambu-studio"
            | "com.netease.163music"
            | "com.goodnotesapp.x"
            | "com.gingerlabs.Notability" => UpperStrip,
            "com.apple.Notes" => Notes,
            "com.apple.mail" => Mail,
            "com.apple.shortcuts" => Shortcuts,
            "com.apple.Console" => Console,
            "edu.ucsd.cs.mmccrack.bibdesk" => BibDesk,
            "com.apple.systempreferences"
            | "com.apple.iBooksX"
            | "com.apple.podcasts"
            | "com.apple.TV" => Inspector,
            "com.apple.AddressBook" => Contacts,
            "com.apple.Dictionary" => Dictionary,
            "com.apple.Pages"
            | "com.apple.Numbers"
            | "com.apple.Keynote"
            | "com.apple.ScriptEditor2"
            | "com.microsoft.Word"
            | "com.microsoft.Excel"
            | "com.microsoft.Powerpoint"
            | "TeXShop"
            | "com.lemon.lvpro" => Document,
            "com.apple.iMovieApp" => Movie,
            "com.apple.Photos" => Photos,
            "com.apple.iCal" => Calendar,
            "com.apple.clock" => Clock,
            "com.apple.ActivityMonitor" => Activity,
            "com.apple.freeform" => CenterSelector,
            "com.apple.Music" => Music,
            "com.apple.dt.Xcode" | "com.bytedance.macos.feishu" | "com.google.android.studio" => {
                CenterSearch
            }
            "com.baidu.netdisk" => Netdisk,
            "com.microsoft.Outlook" => Outlook,
            "com.microsoft.edgemac" | "com.brave.Browser" | "org.mozilla.firefox" => BrowserTabs,
            "org.zotero.zotero" => Zotero,
            "com.kingsoft.wpsoffice.mac" => OfficeTabs,
            "com.valvesoftware.steam" => EditorTabs,
            "com.tencent.qq"
            | "com.google.GeminiMacOS"
            | "notion.id"
            | "com.apple.MobileSMS"
            | "com.apple.FaceTime"
            | "com.apple.reminders"
            | "com.apple.Passwords"
            | "com.apple.VoiceMemos"
            | "com.apple.journal"
            | "com.apple.Home"
            | "com.apple.news"
            | "com.apple.stocks"
            | "com.apple.weather"
            | "com.apple.AppStore"
            | "com.apple.TestFlight"
            | "com.apple.FontBook"
            | "com.apple.findmy"
            | "com.apple.games"
            | "com.apple.mobilephone"
            | "com.bytedance.douyin.desktop"
            | "com.gostraight.smallAccountBook"
            | "io.github.clash-verge-rev.clash-verge-rev" => Sidebar,
            _ => Regular,
        }
    }
    pub fn zoom_button(self, point: Point, frame: Rect, modern: bool) -> bool {
        let x = point.x - frame.x;
        let y = point.y - frame.y;
        let circle = |cx: f64, cy: f64, r: f64| (x - cx).powi(2) + (y - cy).powi(2) <= r * r;
        // WeChat's green button overlaps the yellow button of some native apps.
        if self == Self::WeChat && circle(48., 18., 6.) {
            return true;
        }
        if modern {
            circle(62., 16., 7.) || circle(65., 20., 7.) || circle(72., 26., 7.)
        } else {
            circle(54., 11., 7.) || circle(60., 20., 7.) || circle(61., 26., 7.)
        }
    }

    pub fn hit(self, point: Point, frame: Rect) -> Hit {
        let (x, y, w) = (point.x - frame.x, point.y - frame.y, frame.w);
        if !frame.normal_window() || x < 78. || x >= w - 5. || !(0. ..=52.).contains(&y) {
            return Hit::None;
        }
        if self.blank(x, y, w) {
            Hit::FirstRelease
        } else if self == Self::Regular || (self == Self::WeChat && y > 38. && wechat_space(x, w)) {
            Hit::DoubleOnly
        } else {
            Hit::None
        }
    }

    fn blank(self, x: f64, y: f64, w: f64) -> bool {
        use Layout::*;
        if y > if self == Chat { 44. } else { 38. } {
            return false;
        }
        let right = w - x;
        let edge = x.min(right);
        // Even a collapsed toolbar can have a continuous upper drag strip.
        if !matches!(self, Regular | Sidebar | Chat | Safari | WeChat) && y <= 7. {
            return edge >= 180f64.min(w * 0.35);
        }
        if w < 500. {
            return false;
        }
        let mid = w * 0.5;
        let distance = (x - mid).abs();
        match self {
            // Exclude navigation, address field, share and tab buttons.
            Safari => x >= 256. && right >= 156. && distance > 235f64.max(w * 0.21),
            WeChat => wechat_space(x, w),
            Activity => (x >= 155. && x < mid - 240.) || (x > mid + 180. && right >= 340.),
            Dictionary => x >= 178. && right >= (w * 0.51).clamp(350., 426.),
            Finder => x >= 335f64.min(w * 0.39) && right >= (w * 0.42).clamp(380., 480.),
            Clock => edge >= 115. && distance > 158.,
            Preview => x >= 235. && right >= 725f64.min(w * 0.59),
            Shortcuts => x >= 245. && right >= 475f64.min(mid),
            Mail => (x >= 230. && x < 505f64.min(w * 0.39)) || (x >= 660. && x < mid - 250.),
            Photos => (x >= 230. && x < mid - 108.) || (x > mid + 235. && right >= 610.),
            Music => x >= 218. && x < mid + 90. - 415f64.min(w * 0.175),
            Contacts => (150. ..=265.).contains(&x) || (x >= 365. && right >= 120.),
            Movie => edge >= 135. && distance > 65.,
            Console => x >= 180. && right >= 550f64.min(w * 0.57),
            Notes => x >= 325. && right >= 490f64.min(mid),
            Calendar => x >= 230. && right >= 155. && distance > 135.,
            Code => y <= 30. && edge >= 155. && distance > 380f64.min(w * 0.21 + 62.),
            Outlook => edge >= 155. && distance > w * 0.21,
            BibDesk => x >= 160. && right >= 710f64.min(w * 0.59),
            UpperStrip => edge >= 155. && y <= 28.,
            Netdisk => x >= 285f64.max(w * 0.36) && right >= 260. && y <= 30.,
            Zotero => x >= 550f64.max(w * 0.52) && right >= 100. && y <= 28.,
            OfficeTabs => x >= 455f64.max(mid) && right >= 130. && y <= 28.,
            Chrome => x >= 420f64.max(w * 0.72) && right >= 90. && y <= 30.,
            Navigation => y <= 32. && x >= 360f64.min(w * 0.43) && right >= 480f64.min(w * 0.42),
            Inspector => {
                y <= 32. && x >= 390f64.min(w * 0.53) && right >= (w * 0.26).clamp(180., 300.)
            }
            Document => y <= 28. && edge >= 180f64.max(w * 0.38),
            CenterSelector | CenterSearch => {
                let half = if self == CenterSearch {
                    300f64.min(w * 0.21)
                } else {
                    185f64.min(w * 0.15)
                };
                y <= 30. && edge >= 240f64.min(w * 0.24) && distance > half
            }
            BrowserTabs => y <= 30. && (96. ..=192.).contains(&right),
            EditorTabs => y <= 28. && right >= 180. && right <= 320f64.min(w * 0.42),
            Sidebar => {
                y <= 32.
                    && x >= (w * 0.44).clamp(320., 520.)
                    && right >= (w * 0.24).clamp(180., 300.)
            }
            Regular => y <= 32. && edge >= 180f64.max(w / 3.),
            Chat => x >= (w - 690.).clamp(220., 420.) && right >= (w * 0.22).clamp(180., 290.),
        }
    }
}

fn wechat_space(x: f64, w: f64) -> bool {
    w >= 720. && x >= (w * 0.46).clamp(440., 620.) && x < w - (w * 0.20).clamp(200., 260.)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn calibrated_title_bars() {
        let mut count = 0;
        for line in include_str!("../Tests/TitleBars.tsv")
            .lines()
            .filter(|s| !s.is_empty() && !s.starts_with('#'))
        {
            let mut fields = line.split('\t');
            let id = fields.next().unwrap();
            let layout = Layout::identify(id, "");
            let num = |s: &str| s.parse::<f64>().unwrap();
            let r = Rect::new(0., 0., num(fields.next().unwrap()), 700.);
            let blank = Point::new(num(fields.next().unwrap()), num(fields.next().unwrap()));
            assert_eq!(layout.hit(blank, r), Hit::FirstRelease, "{id}");
            count += 1;
            for field in fields {
                let (x, y) = field.split_once(',').unwrap();
                assert_eq!(
                    layout.hit(Point::new(num(x), num(y)), r),
                    Hit::None,
                    "{id} control {field}"
                );
                count += 1;
            }
        }
        assert!(count >= 186);
    }
    #[test]
    fn custom_buttons_do_not_leak_into_other_profiles() {
        let frame = Rect::new(360., 280., 1100., 640.);
        let custom = Point::new(408., 298.);
        assert!(Layout::WeChat.zoom_button(custom, frame, true));
        assert!(!Layout::Finder.zoom_button(custom, frame, true));
        assert!(Layout::Finder.zoom_button(Point::new(414., 291.), frame, false));
        assert!(Layout::Safari.zoom_button(Point::new(432., 306.), frame, true));
        assert_eq!(Layout::Safari.hit(Point::new(910., 304.), frame), Hit::None);
        assert_eq!(
            Layout::Safari.hit(Point::new(1235., 304.), frame),
            Hit::FirstRelease
        );
        assert_eq!(Layout::WeChat.hit(Point::new(535., 304.), frame), Hit::None);
        assert_eq!(
            Layout::WeChat.hit(Point::new(1000., 304.), frame),
            Hit::FirstRelease
        );
    }
}
