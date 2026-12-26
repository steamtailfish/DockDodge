# DockDodge

Keep the built-in macOS Dock visible until a window overlaps it or fills the desktop. Move the window away and the Dock returns.

[Download the latest release](https://github.com/steamtailfish/DockDodge/releases/latest) · [简体中文](README.md) · [MIT license](LICENSE)

## Install

1. Download the asset ending in `-macOS-universal.zip`. Both Apple silicon and Intel Macs use this file.
2. Quit any older copy. Unzip, move `DockDodge.app` to Applications and open it.
3. Click the Dock icon in the menu bar. The interface is in Simplified Chinese. Use **登录时启动** to launch at login.

Requires macOS 13 or later. Tested on macOS 27.3 with Apple silicon. The Intel build passed tests under Rosetta and has yet to be verified on Intel hardware.

The app is ad hoc signed and has not been notarized by Apple. If macOS blocks it, verify the source and checksum before following [Apple’s guidance](https://support.apple.com/en-us/guide/mac-help/mh40616/mac) or building from source. To check the v1.5.0 download, place the ZIP and matching checksum file in the same directory and run the following command.

```sh
shasum -a 256 -c DockDodge-1.5.0-macOS-universal.zip.sha256
```

## Menu bar controls

| Menu item | What it does |
| --- | --- |
| 暂停智能隐藏 | Pause and restore the original auto-hide preference. |
| 单击预隐藏 | Toggle single-click prediction on the title bar. |
| 双击预隐藏 | Toggle double-click prediction on the title bar. |
| 单独设置 · 应用名 | Choose a rule for the frontmost app when both switches are on. Select 自动 to clear it. |
| 绿色按钮菜单展开时提前隐藏 | Hide while the green window button’s menu is open, even before selecting Fill. |
| 重新启动系统程序坞 | Restart the system Dock manually. This item appears only after repeated checks detect that the Dock is still reserving space. |
| 退出并恢复原设置 | Quit and restore the original preference. |

The two switches are independent. The section heading shows the current mode.

| Single | Double | Clicking a blank part of the title bar |
| --- | --- | --- |
| On | On | **Per-app rules (default).** Hide on the first short click’s release in supported areas, or on the second press elsewhere on a recognized title bar. Saved app choices apply. |
| On | Off | **Single clicks only, in all apps.** Wait for the system double-click interval to expire before briefly hiding. A second click cancels the pending action. |
| Off | On | **Double-clicks only, in all apps.** Hide on the second press. Some apps may already have calculated the smaller window size. |
| Off | Off | **No title-bar click prediction.** Window overlap, Fill, dragging to the top edge and green button actions still work. |

If double-clicking a title bar is set to Zoom in macOS, turn off double-click prediction. Actual window overlap or Fill still hides the Dock. DockDodge leaves your macOS double-click setting unchanged.

App profiles exclude known controls. DockDodge checks the pointer position on release and on the second press to avoid triggering when the pointer drifts onto a button.

- Finder and Preview use the space between navigation and action buttons. System Settings and Contacts use the title area to the right of the sidebar. Pages, Numbers and Keynote use the middle of the document title.
- Music uses the gap to the left of Search. Photos, Calendar, Activity Monitor and VS Code avoid the central controls. Notes excludes the view, share and search controls on the right.
- Goodnotes, Notability and NetEase Cloud Music use the narrow strip above the toolbar. Chrome, WPS and Zotero favor the right side of the tab bar. DockDodge estimates positions from the window size. Many open tabs, custom toolbars or changes to sidebar widths can still cause false triggers.
- In ChatGPT, QQ, Messages and similar apps, DockDodge avoids the sidebar and right-hand controls. For unlisted apps it accepts single clicks near the top of the middle third of the window and waits for a double-click in windows narrower than 500 points.
- While DockDodge is active, Option-clicking the green button always hides the Dock on mouse-down so the app can choose its zoom size on release. This works independently of the title-bar and hover menu switches. Drag off the button to cancel. WeChat has a separate button position. Other clicks with Control, Option, Command or Shift skip prediction. When macOS identifies the window receiving the click, DockDodge checks that window first. This lets a click pass through a noninteractive overlay while respecting menus and panels that receive clicks.

Switch to the app before opening the DockDodge menu to change its setting. Per-app choices are available only with both switches on. Other combinations temporarily ignore these choices without deleting them.

When you drag a title bar toward the top edge to fill the desktop, DockDodge uses pointer speed to hide the Dock before release. Stopping short may briefly hide it, and releasing very quickly can still cause a second resize. The app filters transient overlaps during Genie animations and ignores system previews when tiling windows to the left or right. The Dock stays visible if all windows stop above it.

You can double-click a blank title bar area to fill a window again immediately after restoring it. DockDodge follows your click mode and checks whether the window actually expands. If the app ignores the gesture and nothing else covers the Dock, the Dock returns after a brief check.

Dragging a window across the Dock edge hides the Dock. While you hold the mouse button down, DockDodge tolerates a gap of less than three points to prevent flicker near the edge. It checks for actual overlap again on release.

In WeChat, Fill prediction is limited to a central strip of the title bar to avoid the search field and action buttons. It is skipped in WeChat windows narrower than 720 points.

In Safari, DockDodge predicts Fill only in the gaps between the address field and the buttons on either side. It filters single and repeated clicks in the Back, Forward, Share and tab button areas. These positions are estimates based on window size. With a narrow window or a customized toolbar, the Dock may wait until the window starts expanding.

DockDodge works without Accessibility permission and estimates control locations from the app and window size. Different toolbar layouts can produce false positives. With double-click prediction on, DockDodge can also detect a Fill animation from changes to window bounds. Very fast double-clicks or automated actions that omit global click events can still cause a second resize or a gap below the window. DockDodge never forces another app to resize.

Move the pointer to the Dock edge to reveal it temporarily. On multi-display setups, the utility checks the display hosting the Dock. Custom title bars and other window managers may affect detection.

## If the Dock hides but leaves a gap

When auto-hide is on, DockDodge checks whether macOS still reserves space matching the measured Dock thickness. After three consecutive failed checks, the menu bar icon changes to a warning triangle. Click it and choose **重新启动系统程序坞** (Restart the system Dock). The Dock disappears briefly. If an enlarged window keeps its old size, restore it and use Fill again.

These checks reuse the existing timer. DockDodge never restarts the Dock automatically. The warning clears when macOS releases the space. If you restore the window first, the action stays available for up to a minute. A window margin alone cannot trigger this warning.

## Privacy and compatibility

The app uses window geometry and left mouse button events locally. It takes no screenshots, records no keystrokes, saves no click logs and makes no network requests.

DockDodge tracks up to eight candidate windows between full scans. With double-click prediction enabled, the interval between animation checks increases from 70 to 140 ms after several quiet seconds. Mouse presses trigger a check immediately. When the Dock is hidden, the app checks the blocking window first. It samples more frequently while a window moves and reduces full scans during stationary presses or interaction on another display. Monitoring pauses when displays sleep or the user session becomes inactive.

DockDodge toggles the system auto-hide preference through private CoreDock functions. Future macOS updates may change these functions or the green button menu. After a forced quit, you can restore the preference in System Settings → Desktop & Dock.

## Build and test

Version 1.5.0 is the first Rust release. It uses native AppKit and Core Graphics bindings and keeps the existing app identifier and preferences. The prebuilt app runs without a Rust installation.

On a Mac with Xcode Command Line Tools and Rust 1.85 or newer, run these commands from the project root with rustup installed.

```sh
rustup target add aarch64-apple-darwin x86_64-apple-darwin
zsh test.sh
zsh build.sh
```

Cargo downloads the dependencies pinned in `Cargo.lock` on the first build. The build script writes the ad hoc signed Universal 2 ZIP and its SHA-256 file to `target/packages/`. Use `zsh build.sh ../local-build` to choose another directory. The separate `Tools/draw_icon.rs` binary draws the application icon and menu bar templates at build time.

### Verification

- `cargo test --locked --bin DockDodge` uses a virtual clock and in-memory windows to exercise title-bar clicks, Option zoom, fast drags, tiling previews, Genie animations, display changes and recovery. On macOS it also tests native mouse event decoding in process. Tests never post clicks to the desktop or change the system Dock.
- On macOS, `cargo run --locked --bin DockDodge -- --check` reports the Dock display, auto-hide state, reserved space and window query status once. This read-only check skips event monitoring and omits window titles.
- Use `cargo fmt --check` and `cargo clippy --locked --all-targets --all-features -- -D warnings` for formatting and lint checks.

### Source layout

| Path | Responsibility |
| --- | --- |
| `src/monitor/` | Click and drag handling, adaptive scheduling and reservation checks |
| `src/geometry.rs`, `src/motion.rs` | Display coordinates, window movement, resizing and Fill detection |
| `src/tracker.rs`, `src/toolbar.rs` | Bounded window tracking and draggable title bar regions |
| `src/macos/` | AppKit menus and events, preferences, login items, CoreDock and WindowServer bindings |
| `src/tests/`, `Tests/` | Interaction replays and toolbar calibration data |

When adjusting an app profile, add its width, a draggable point and control coordinates to `Tests/TitleBars.tsv`. Tests check the 44 profiles in `Tests/ToolbarApps.txt` at 11 widths and exercise all four global modes and per-app choices.

## Uninstall

To uninstall, turn off **登录时启动**, choose **退出并恢复原设置**, then move the app to the Trash.
