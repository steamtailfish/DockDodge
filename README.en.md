# DockDodge

Keep the built-in macOS Dock visible until a window overlaps it or fills the desktop. Move the window away and the Dock returns.

[Download the latest release](https://github.com/steamtailfish/DockDodge/releases/latest) · [简体中文](README.md) · [MIT license](LICENSE)

## Install

1. Download the asset ending in `-macOS-universal.zip`. Both Apple silicon and Intel Macs use this file.
2. Quit any older copy. Unzip, move `DockDodge.app` to Applications and open it.
3. Click the Dock icon in the menu bar. The interface is in Simplified Chinese. Use **登录时启动** to launch at login.

Requires macOS 13 or later. Tested on macOS 27.3 with Apple silicon. The Intel slice was cross-compiled and has not been tested on Intel hardware.

The app is ad hoc signed and has not been notarized by Apple. If macOS blocks it, verify the source and checksum before following [Apple’s guidance](https://support.apple.com/en-us/guide/mac-help/mh40616/mac) or building from source. To check the v1.3.7 download, place the ZIP and matching checksum file in the same directory and run the following command.

```sh
shasum -a 256 -c DockDodge-1.3.7-macOS-universal.zip.sha256
```

## Menu bar controls

| Menu item | What it does |
| --- | --- |
| 暂停智能隐藏 | Pause and restore the original auto-hide preference. |
| 双击标题栏时提前隐藏 | Make room for the native Fill animation when double-clicking the title bar. |
| 首次轻点标题栏就预先隐藏 | Start on the first short click. Disable this if clicks on tabs or the title bar briefly hide the Dock. |
| 仅 ChatGPT 首次轻点标题栏时提前隐藏 | Predict Fill on the first click in ChatGPT only. Available when global first-click prediction is off. |
| 绿色按钮菜单展开时提前隐藏 | Hide while the green window button’s menu is open, even before selecting Fill. |
| 退出并恢复原设置 | Quit and restore the original preference. |

First-click prediction is on by default. This gives the Dock time to hide before a double-click fills the desktop. If you prefer to keep the Dock visible on single clicks, turn this option off or use the ChatGPT-only option. Both options require **双击标题栏时提前隐藏**. Upgrades keep saved preferences.

When you drag a title bar toward the top edge to fill the desktop, DockDodge uses pointer speed to hide the Dock before release. Stopping short may briefly hide it, and releasing very quickly can still cause a second resize. The app filters transient overlaps during Genie animations and ignores system previews when tiling windows to the left or right. The Dock stays visible if all windows stop above it.

In WeChat, first-click prediction is limited to a central strip of the title bar to avoid the search field and action buttons. It is skipped in WeChat windows narrower than 720 points. DockDodge also filters clicks near Safari’s central search field. These are estimates based on window size and may vary with toolbar layouts.

DockDodge can detect a Fill animation from changes to window bounds without Accessibility permission. Very fast double-clicks or automated actions that omit global click events can still cause a second resize or a gap below the window. DockDodge never forces another app to resize.

Move the pointer to the Dock edge to reveal it temporarily. On multi-display setups, the utility checks the display hosting the Dock. Custom title bars and other window managers may affect detection.

## Privacy and compatibility

The app uses window geometry and left mouse button events locally. It takes no screenshots, records no keystrokes, saves no click logs and makes no network requests. It reduces full window scans during idle periods and pauses when displays sleep or the user session becomes inactive.

DockDodge toggles the system auto-hide preference through private CoreDock functions. Future macOS updates may change these functions or the green button menu. After a forced quit, you can restore the preference in System Settings → Desktop & Dock.

## Build and uninstall

With Xcode Command Line Tools installed, run `zsh build.sh` in the project root. The universal ZIP and SHA-256 file are written to `dist/`. There are no third-party dependencies.

To uninstall, turn off **登录时启动**, choose **退出并恢复原设置**, then move the app to the Trash.
