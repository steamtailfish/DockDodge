#import "DDTitleBar.h"

static BOOL titlePoint(NSPoint p, NSRect r) {
    return r.size.width >= 260 && r.size.height >= 140 && p.x >= NSMinX(r) + 78 && p.x < NSMaxX(r) - 5 &&
           p.y >= NSMinY(r) && p.y <= NSMinY(r) + 52;
}

// WeChat puts a search field and conversation controls in the title row.
// Limit speculative clicks to the open strip between them. The normal
// resize and window-motion detectors still work outside this strip.
static BOOL weChatTitleSpace(CGFloat x, CGFloat width) {
    if (width < 720) {
        return NO;
    }
    CGFloat leading = MAX(440, MIN(width * .46, 620));
    CGFloat trailing = MAX(200, MIN(width * .20, 260));
    return x >= leading && x < width - trailing;
}

// Safari's navigation and tab controls stay near the window edges as
// the address field grows. Only predict in the gaps between these groups.
// On narrow windows the gaps can disappear entirely.
static BOOL safariTitleSpace(CGFloat x, CGFloat y, CGFloat width) {
    const CGFloat navigation = 256, actions = 156, toolbarHeight = 38;
    if (y > toolbarHeight || x < navigation || width - x < actions) {
        return NO;
    }
    return fabs(x - width * .5) > MAX(235, width * .21);
}

// Keep known controls out of both single and repeated clicks. A real
// window move or resize can still be observed anywhere on the toolbar.
enum ToolbarLayout : NSInteger {
    RegularTitle,
    SafariTitle,
    WeChatTitle,
    ChatTitle,
    SidebarTitle,
    NavigationTitle,
    InspectorTitle,
    DocumentTitle,
    CenterSelector,
    CenterSearch,
    BrowserTabs,
    EditorTabs,
    ActivityTitle,
    BibDeskTitle,
    CalendarTitle,
    ChromeTitle,
    ClockTitle,
    CodeTitle,
    ConsoleTitle,
    ContactsTitle,
    DictionaryTitle,
    FinderTitle,
    MailTitle,
    MovieTitle,
    MusicTitle,
    NetdiskTitle,
    NotesTitle,
    OfficeTabsTitle,
    OutlookTitle,
    PhotosTitle,
    PreviewTitle,
    ShortcutsTitle,
    UpperStripTitle,
    ZoteroTitle
};

// AppKit moves the traffic lights together for plain, compact and
// unified toolbars. Keep the yellow button out of the zoom hit area.
static BOOL inButton(CGFloat x, CGFloat y, CGFloat cx, CGFloat cy, CGFloat radius) {
    CGFloat dx = x - cx, dy = y - cy;
    return dx * dx + dy * dy <= radius * radius;
}

BOOL zoomButtonAt(NSPoint point, NSRect frame, ToolbarLayout layout) {
    CGFloat x = point.x - NSMinX(frame), y = point.y - NSMinY(frame);
    // WeChat's custom buttons are smaller and farther left. Applying this offset
    // globally would include the minimize button of other apps.
    if (layout == WeChatTitle && inButton(x, y, 48, 18, 6)) {
        return YES;
    }
    if (@available(macOS 26.0, *)) {
        return inButton(x, y, 62, 16, 7) || inButton(x, y, 65, 20, 7) || inButton(x, y, 72, 26, 7);
    }
    return inButton(x, y, 54, 11, 7) || inButton(x, y, 60, 20, 7) || inButton(x, y, 61, 26, 7);
}

ToolbarLayout layoutForApp(NSString *bundle, NSString *owner) {
    if ([owner hasPrefix:@"Safari"] || [bundle hasPrefix:@"com.apple.Safari"]) {
        return SafariTitle;
    }
    if ([owner isEqual:@"微信"] || [owner isEqual:@"WeChat"] || [owner isEqual:@"Weixin"] ||
        [bundle isEqual:@"com.tencent.xinWeChat"]) {
        return WeChatTitle;
    }
    if ([bundle isEqual:@"com.openai.chat"] || [bundle isEqual:@"com.openai.codex"] ||
        [owner isEqual:@"ChatGPT"]) {
        return ChatTitle;
    }
    if (!bundle.length) {
        return RegularTitle;
    }
    static NSDictionary *layouts;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        layouts = @{
            @"com.apple.finder" : @(FinderTitle),
            @"com.apple.Preview" : @(PreviewTitle),
            @"com.apple.DiskUtility" : @(NavigationTitle),
            @"com.apple.Maps" : @(UpperStripTitle),
            @"com.apple.Notes" : @(NotesTitle),
            @"com.apple.mail" : @(MailTitle),
            @"com.apple.shortcuts" : @(ShortcutsTitle),
            @"com.apple.Automator" : @(NavigationTitle),
            @"com.apple.Console" : @(ConsoleTitle),
            @"net.sourceforge.skim-app.skim" : @(NavigationTitle),
            @"edu.ucsd.cs.mmccrack.bibdesk" : @(BibDeskTitle),

            @"com.apple.systempreferences" : @(InspectorTitle),
            @"com.apple.AddressBook" : @(ContactsTitle),
            @"com.apple.iBooksX" : @(InspectorTitle),
            @"com.apple.podcasts" : @(InspectorTitle),
            @"com.apple.TV" : @(InspectorTitle),
            @"com.apple.Dictionary" : @(DictionaryTitle),

            @"com.apple.Pages" : @(DocumentTitle),
            @"com.apple.Numbers" : @(DocumentTitle),
            @"com.apple.Keynote" : @(DocumentTitle),
            @"com.apple.ScriptEditor2" : @(DocumentTitle),
            @"com.apple.iMovieApp" : @(MovieTitle),
            @"com.microsoft.Word" : @(DocumentTitle),
            @"com.microsoft.Excel" : @(DocumentTitle),
            @"com.microsoft.Powerpoint" : @(DocumentTitle),
            @"TeXShop" : @(DocumentTitle),
            @"com.lemon.lvpro" : @(DocumentTitle),

            @"com.apple.Photos" : @(PhotosTitle),
            @"com.apple.iCal" : @(CalendarTitle),
            @"com.apple.clock" : @(ClockTitle),
            @"com.apple.ActivityMonitor" : @(ActivityTitle),
            @"com.apple.freeform" : @(CenterSelector),
            @"com.bambulab.bambu-studio" : @(UpperStripTitle),

            @"com.apple.Music" : @(MusicTitle),
            @"com.apple.dt.Xcode" : @(CenterSearch),
            @"com.netease.163music" : @(UpperStripTitle),
            @"com.baidu.netdisk" : @(NetdiskTitle),
            @"com.bytedance.macos.feishu" : @(CenterSearch),
            @"com.microsoft.Outlook" : @(OutlookTitle),
            @"com.google.android.studio" : @(CenterSearch),

            @"com.microsoft.edgemac" : @(BrowserTabs),
            @"com.brave.Browser" : @(BrowserTabs),
            @"org.mozilla.firefox" : @(BrowserTabs),
            @"org.zotero.zotero" : @(ZoteroTitle),
            @"com.kingsoft.wpsoffice.mac" : @(OfficeTabsTitle),
            @"com.goodnotesapp.x" : @(UpperStripTitle),
            @"com.gingerlabs.Notability" : @(UpperStripTitle),
            @"com.valvesoftware.steam" : @(EditorTabs),

            @"com.tencent.qq" : @(SidebarTitle),
            @"com.google.GeminiMacOS" : @(SidebarTitle),
            @"notion.id" : @(SidebarTitle),
            @"com.apple.MobileSMS" : @(SidebarTitle),
            @"com.apple.FaceTime" : @(SidebarTitle),
            @"com.apple.reminders" : @(SidebarTitle),
            @"com.apple.Passwords" : @(SidebarTitle),
            @"com.apple.VoiceMemos" : @(SidebarTitle),
            @"com.apple.journal" : @(SidebarTitle),
            @"com.apple.Home" : @(SidebarTitle),
            @"com.apple.news" : @(SidebarTitle),
            @"com.apple.stocks" : @(SidebarTitle),
            @"com.apple.weather" : @(SidebarTitle),
            @"com.apple.AppStore" : @(SidebarTitle),
            @"com.apple.TestFlight" : @(SidebarTitle),
            @"com.apple.FontBook" : @(SidebarTitle),
            @"com.apple.findmy" : @(SidebarTitle),
            @"com.apple.games" : @(SidebarTitle),
            @"com.apple.mobilephone" : @(SidebarTitle),
            @"com.bytedance.douyin.desktop" : @(SidebarTitle),
            @"com.gostraight.smallAccountBook" : @(SidebarTitle),
            @"io.github.clash-verge-rev.clash-verge-rev" : @(SidebarTitle)
        };
    });
    if ([bundle hasPrefix:@"com.google.Chrome.app."]) {
        return DocumentTitle;
    }
    if ([bundle isEqual:@"com.google.Chrome"]) {
        return ChromeTitle;
    }
    if ([bundle hasPrefix:@"com.google.Chrome"]) {
        return BrowserTabs;
    }
    if ([bundle hasPrefix:@"com.microsoft.VSCode"]) {
        return CodeTitle;
    }
    return [layouts[bundle] integerValue];
}

static BOOL blankSpace(ToolbarLayout layout, CGFloat x, CGFloat y, CGFloat width) {
    if (y > (layout == ChatTitle ? 44 : 38)) {
        return NO;
    }
    CGFloat right = width - x, edge = MIN(x, right);
    // Keep the continuous strip above the controls available even when
    // the window is too narrow for a gap between button groups.
    if (layout != RegularTitle && layout != SidebarTitle && layout != ChatTitle && layout != SafariTitle &&
        layout != WeChatTitle && y <= 7) {
        return edge >= MIN(180, width * .35);
    }
    if (width < 500) {
        return NO;
    }
    switch (layout) {
    case SafariTitle:
        return safariTitleSpace(x, y, width);
    case WeChatTitle:
        return weChatTitleSpace(x, width);
    // Activity Monitor groups its action buttons immediately to the left
    // of the category picker. The search field can occupy the entire right gap.
    case ActivityTitle:
        return (x >= 155 && x < width * .5 - 240) || (x > width * .5 + 180 && right >= 340);
    // Dictionary's type-size buttons are attached to its trailing search field.
    case DictionaryTitle:
        return x >= 178 && right >= MIN(426, MAX(350, width * .51));
    case FinderTitle:
        return x >= MIN(335, width * .39) && right >= MIN(480, MAX(380, width * .42));
    case ClockTitle:
        return edge >= 115 && fabs(x - width * .5) > 158;
    // Preview keeps zoom, markup and search in one trailing cluster.
    case PreviewTitle:
        return x >= 235 && right >= MIN(725, width * .59);
    case ShortcutsTitle:
        return x >= 245 && right >= MIN(475, width * .5);
    // Mail's compose/filter buttons stay beside the message list even
    // as the reader expands. Avoid the reply and delete groups as well.
    case MailTitle:
        return (x >= 230 && x < MIN(505, width * .39)) || (x >= 660 && x < width * .5 - 250);
    case PhotosTitle:
        return (x >= 230 && x < width * .5 - 108) || (x > width * .5 + 235 && right >= 610);
    // Search moves into the title bar and is centered on the content pane.
    case MusicTitle:
        return x >= 218 && x < width * .5 + 90 - MIN(415, width * .175);
    case ContactsTitle:
        return (x >= 150 && x <= 265) || (x >= 365 && right >= 120);
    case MovieTitle:
        return edge >= 135 && fabs(x - width * .5) > 65;
    case ConsoleTitle:
        return x >= 180 && right >= MIN(550, width * .57);
    case NotesTitle:
        return x >= 325 && right >= MIN(490, width * .5);
    case CalendarTitle:
        return x >= 230 && right >= 155 && fabs(x - width * .5) > 135;
    case CodeTitle:
        return y <= 30 && edge >= 155 && fabs(x - width * .5) > MIN(380, width * .21 + 62);
    case OutlookTitle:
        return edge >= 155 && fabs(x - width * .5) > width * .21;
    case BibDeskTitle:
        return x >= 160 && right >= MIN(710, width * .59);
    // These windows have a separate strip above the toolbar. The middle
    // of that strip remains draggable even above a row of controls.
    case UpperStripTitle:
        return edge >= 155 && y <= 28;
    case NetdiskTitle:
        return x >= MAX(285, width * .36) && right >= 260 && y <= 30;
    // Custom tab strips grow from the left and have a fixed trailing menu.
    case ZoteroTitle:
        return x >= MAX(550, width * .52) && right >= 100 && y <= 28;
    case OfficeTabsTitle:
        return x >= MAX(455, width * .50) && right >= 130 && y <= 28;
    case ChromeTitle:
        return x >= MAX(420, width * .72) && right >= 90 && y <= 30;

    case NavigationTitle:
        // Back/Forward on the left, view and action buttons on the right.
        return y <= 32 && x >= MIN(360, width * .43) && right >= MIN(480, width * .42);
    case InspectorTitle:
        return y <= 32 && x >= MIN(390, width * .53) && right >= MAX(180, MIN(width * .26, 300));
    case DocumentTitle:
        return y <= 28 && edge >= MAX(180, width * .38);
    case CenterSelector:
    case CenterSearch: {
        // Split the available space around a segmented control or a
        // wider search / playback field rather than using the center.
        CGFloat half = layout == CenterSearch ? MIN(300, width * .21) : MIN(185, width * .15);
        return y <= 30 && edge >= MIN(240, width * .24) && fabs(x - width * .5) > half;
    }
    case BrowserTabs:
        // Tabs grow from the left. Prefer the space before the tab menu.
        return y <= 30 && right >= 96 && right <= 192;
    case EditorTabs:
        return y <= 28 && right >= 180 && right <= MIN(320, width * .42);
    case SidebarTitle:
        return y <= 32 && x >= MAX(320, MIN(width * .44, 520)) && right >= MAX(180, MIN(width * .24, 300));
    case RegularTitle:
        return y <= 32 && edge >= MAX(180, width / 3);
    case ChatTitle:
        return x >= MAX(220, MIN(width - 690, 420)) && right >= MAX(180, MIN(width * .22, 290));
    }
}

BOOL firstClickSpace(NSString *bundle, NSString *owner, CGFloat x, CGFloat y, CGFloat width) {
    return blankSpace(layoutForApp(bundle, owner), x, y, width);
}

DDTitleHit titleHitForLayout(NSPoint point, NSRect frame, ToolbarLayout layout) {
    if (!titlePoint(point, frame)) {
        return DDNoTitle;
    }
    CGFloat x = point.x - NSMinX(frame), y = point.y - NSMinY(frame), width = NSWidth(frame);
    if (blankSpace(layout, x, y, width)) {
        return DDFirstRelease;
    }
    if (layout == WeChatTitle && y > 38 && weChatTitleSpace(x, width)) {
        return DDDoubleOnly;
    }
    return layout == RegularTitle ? DDDoubleOnly : DDNoTitle;
}

DDTitleHit titleHit(NSPoint point, NSRect frame, NSString *bundle, NSString *owner) {
    return titleHitForLayout(point, frame, layoutForApp(bundle, owner));
}
