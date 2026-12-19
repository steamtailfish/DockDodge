# DockDodge

Keep the built-in macOS Dock visible until a window overlaps it or fills the desktop. Move the window away and the Dock returns.

[Download the latest release](https://github.com/steamtailfish/DockDodge/releases/latest) · [简体中文](README.md) · [MIT license](LICENSE)

## Install

1. Download the asset ending in `-macOS-universal.zip`. Both Apple silicon and Intel Macs use this file.
2. Quit any older copy. Unzip, move `DockDodge.app` to Applications and open it.
3. Click the Dock icon in the menu bar. The interface is in Simplified Chinese. Use **登录时启动** to launch at login.

Requires macOS 13 or later. Tested on macOS 27.3 with Apple silicon. The Intel slice was cross-compiled and has not been tested on Intel hardware.

The app is ad hoc signed and has not been notarized by Apple. If macOS blocks it, verify the source and checksum before following [Apple’s guidance](https://support.apple.com/en-us/guide/mac-help/mh40616/mac) or building from source. To check the v1.4.2 download, place the ZIP and matching checksum file in the same directory and run the following command.

```sh
shasum -a 256 -c DockDodge-1.4.2-macOS-universal.zip.sha256
```

## Menu bar controls

| Menu item | What it does |
| --- | --- |
| 暂停智能隐藏 | Pause and restore the original auto-hide preference. |
| 单击预隐藏（默认） | Hide on release of the first short title-bar click. A single click can briefly hide the Dock. |
| 仅双击预隐藏 | Wait for the second mouse-down. Some apps may already have chosen the smaller window size by then. |
| 关闭点击预隐藏 | Disable click prediction for all apps. Window overlap detection and the green button menu work independently. |
| 单独设置 · 应用名 | Choose a mode for the frontmost app. Select 自动 to return to the automatic rule. |
| 绿色按钮菜单展开时提前隐藏 | Hide while the green window button’s menu is open, even before selecting Fill. |
| 退出并恢复原设置 | Quit and restore the original preference. |

First-click prediction is the global default. In automatic mode every app follows the global choice. App profiles exclude known control areas on both single and repeated clicks. DockDodge checks the pointer position again on release and on the second press in case it has drifted onto a button.

- Finder and Preview use the space between navigation and action buttons. System Settings and Contacts use the title area to the right of the sidebar. Pages, Numbers and Keynote use the middle of the document title.
- Music uses the gap to the left of Search. Photos, Calendar, Activity Monitor and VS Code avoid the central controls. Notes excludes the view, share and search controls on the right.
- Goodnotes, Notability and NetEase Cloud Music use the narrow strip above the toolbar. Chrome, WPS and Zotero favor the right side of the tab bar. DockDodge estimates positions from the window size. Many open tabs, custom toolbars or changes to sidebar widths can still cause false triggers.
- In ChatGPT, QQ, Messages and similar apps, DockDodge avoids the sidebar and right-hand controls. For unlisted apps it accepts single clicks near the top of the middle third of the window and waits for a double-click in windows narrower than 500 points.
- In either title-bar click mode, Option-clicking the green button hides the Dock on mouse-down so the app can choose its zoom size on release. Drag off the button to cancel. WeChat has a separate button position. Other clicks with Control, Option, Command or Shift skip prediction. When macOS identifies the window receiving the click, DockDodge checks that window first. This lets a click pass through a noninteractive overlay while respecting menus and panels that receive clicks.

Switch to the app before opening the DockDodge menu to change its setting. An explicit app choice overrides either global click mode, unless click prediction is turned off entirely. Upgrades preserve saved preferences, including the old ChatGPT-only setting.

When you drag a title bar toward the top edge to fill the desktop, DockDodge uses pointer speed to hide the Dock before release. Stopping short may briefly hide it, and releasing very quickly can still cause a second resize. The app filters transient overlaps during Genie animations and ignores system previews when tiling windows to the left or right. The Dock stays visible if all windows stop above it.

You can double-click a blank title bar area to fill a window again immediately after restoring it. DockDodge follows your click mode and checks whether the window actually expands. If the app ignores the gesture and nothing else covers the Dock, the Dock returns after a brief check.

Dragging a window across the Dock edge hides the Dock. While you hold the mouse button down, DockDodge tolerates a gap of less than three points to prevent flicker near the edge. It checks for actual overlap again on release.

In WeChat, Fill prediction is limited to a central strip of the title bar to avoid the search field and action buttons. It is skipped in WeChat windows narrower than 720 points.

In Safari, DockDodge predicts Fill only in the gaps between the address field and the buttons on either side. It filters single and repeated clicks in the Back, Forward, Share and tab button areas. These positions are estimates based on window size. With a narrow window or a customized toolbar, the Dock may wait until the window starts expanding.

DockDodge works without Accessibility permission and estimates control locations from the app and window size. Different toolbar layouts can produce false positives. When click prediction is skipped, DockDodge can still detect a Fill animation from changes to window bounds. Very fast double-clicks or automated actions that omit global click events can still cause a second resize or a gap below the window. DockDodge never forces another app to resize.

Move the pointer to the Dock edge to reveal it temporarily. On multi-display setups, the utility checks the display hosting the Dock. Custom title bars and other window managers may affect detection.

## Privacy and compatibility

The app uses window geometry and left mouse button events locally. It takes no screenshots, records no keystrokes, saves no click logs and makes no network requests. It tracks up to eight candidate windows between full scans. When the Dock is hidden, it checks the blocking window first. It samples more frequently while a window moves and reduces full scans during stationary presses or interaction on another display. Monitoring pauses when displays sleep or the user session becomes inactive.

DockDodge toggles the system auto-hide preference through private CoreDock functions. Future macOS updates may change these functions or the green button menu. After a forced quit, you can restore the preference in System Settings → Desktop & Dock.

## Development and tests

`DockDodge.m` starts the app. `DDAppDelegate` manages the menu and login item. `DDMonitor` schedules checks, `DDWindowTracker` reads window geometry, and `DDDock` isolates the system interfaces and display coordinates. `DDGesture` and `DDMotion` handle pointer gestures and window motion. Title bar rules live in `DDTitleBar` and settings in `DDPreferences`.

Run `zsh test.sh` to check compilation and title bar positions. The tests use a virtual clock to replay rapid restore and Fill sequences, repeated clicks on controls, dragging, resizing, Option-click zoom, the green button menu and display changes. They use in-memory window fixtures and leave the system Dock untouched.

When adjusting an app profile, add the window width, a draggable point and control coordinates to `Tests/TitleBars.tsv`. The profiles listed in `Tests/ToolbarApps.txt` have a draggable strip above the toolbar. Tests check their layout at 11 widths and exercise five combinations of global and per-app settings.

## Build and uninstall

With Xcode Command Line Tools installed, run `zsh build.sh` in the project root. The universal ZIP and SHA-256 file are written to `dist/`. To keep a local build separate from existing release archives, run `zsh build.sh ../local-build`. There are no third-party dependencies.

To uninstall, turn off **登录时启动**, choose **退出并恢复原设置**, then move the app to the Trash.
