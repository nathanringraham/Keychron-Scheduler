<p align="center">
  <img src="Resources/README-Icon.png" width="144" height="144" alt="Keychron Scheduler app icon">
</p>
<h1 align="center">Keychron Scheduler</h1>
<p align="center">Put your Keychron keyboard lighting on a timer from the macOS menu bar.</p>
<p align="center">
  <a href="#features">Features</a> · <a href="#install">Install</a> · <a href="#where-to-change-settings">Settings icons</a> · <a href="#keyboard-compatibility">Compatibility</a>
</p>

## Features

| Control | What it does |
| --- | --- |
| **Shuffle on a timer** | Start or pause the rotation and set an interval from 1 minute to 24 hours. Each enabled preset gets a turn before the next shuffle. The timer pauses while your Mac sleeps. |
| **Pick your presets** | Check the presets you want under **Presets in Rotation** and see the remaining order under **Up Next**. |
| **Change lighting on demand** | Use **Next Preset** to advance the rotation or **Apply a Preset Now** to pick a specific look. |
| **Adjust RGB brightness** | Use each preset’s brightness, turn it up to maximum, or use your Mac’s ambient light sensor when a reading is available. |
| **Choose a keyboard** | The app detects a single connected Keychron automatically. Use **Choose Keyboard** when several are plugged in. |
| **Start at login** | Enable **Start at Login** from the menu. The app remembers your shuffle state, interval, preset selection, and brightness mode. |

## Install

### macOS

**[Download Keychron Scheduler 1.0.7 for macOS (ZIP)](https://github.com/nathanringraham/Keychron-Scheduler/releases/download/v1.0.7/Keychron-Scheduler-1.0.7-macOS.zip)**

Requires **macOS 13 or later** on an Apple silicon or Intel Mac and a compatible Keychron connected by USB in **Cable** mode. Unzip the download, move **Keychron Scheduler.app** into **Applications**, and open it. The app is ad hoc signed and has no Apple notarization, so Gatekeeper may show a first-launch warning. [Apple’s guide to opening downloaded apps](https://support.apple.com/en-us/102445)

Keychron Scheduler checks for new releases at launch and daily while running. Choose **Check for Updates…** in the menu bar to check immediately. Read the release notes and choose **Download and Install** to see the download progress. When the download finishes, choose **Relaunch and Install** or **Install Update on Next Launch**. The ZIP stays in temporary storage until installation and is cleaned up after the attempt. If macOS clears the temporary download first, check for updates again. **View Release** opens GitHub for manual installation.

#### Build from source

With the **Xcode Command Line Tools** installed, run `./install.sh` from this folder to install or update the app in `/Applications` and launch it. The installer carries over preferences from an existing **K10 Lighting** installation.

To build and run the app directly from this folder:

```sh
./build.sh
open "Keychron Scheduler.app"
```

### Windows · Proposed port

Windows has no build or installer yet. The proposed flow is to download a Windows installer from **Releases**, run it, and launch **Keychron Scheduler** from Start. Connect the keyboard in USB **Cable** mode and open the app’s taskbar icon.

### Linux · Proposed port

Linux has no build or package yet. The proposed flow is to download the package for your distribution from **Releases**, install it, and launch **Keychron Scheduler** from the application menu. Connect the keyboard in USB **Cable** mode and open the app’s panel or tray icon. Package formats and any USB access setup will depend on the supported distributions.

## Where to change settings

### macOS menu bar

<img width="290" height="352" alt="image" src="https://github.com/user-attachments/assets/2c835c3e-1e44-4249-ab2e-e8034609e4af" />


Click the keyboard symbol in the macOS menu bar. If several keyboards are plugged in, use **Choose Keyboard**. Pick **Presets in Rotation** and a shuffle interval, then select **Start Shuffle**. Use **Apply a Preset Now** for an immediate change.

Toggle **Start at Login** in the menu to control whether Keychron Scheduler opens at your next login. macOS may show the app’s login agent in **System Settings → General → Login Items & Extensions**.

The keyboard menu bar icon will turn grey when the keyboard is not plugged in.

### Windows taskbar · Proposed

<img src="Resources/README-Tray-Windows.png" width="560" alt="Proposed Windows taskbar guide highlighting the rainbow keyboard icon in the notification area beside the clock, with a settings menu above it">

Open the rainbow keyboard icon in the taskbar notification area beside the clock to change presets and timing. If it’s hidden, look under the up arrow for hidden icons. [Microsoft notification area documentation](https://learn.microsoft.com/en-us/windows/win32/shell/notification-area)

### Linux panel or system tray · Proposed

<img src="Resources/README-Tray-Linux.png" width="560" alt="Proposed Linux panel guide highlighting the rainbow keyboard icon in the tray, with a settings menu below it">

Open the rainbow keyboard icon in your desktop’s panel or system tray. Its location varies by desktop. GNOME setups without tray support can use the AppIndicator extension. [Freedesktop tray specification](https://www.freedesktop.org/specifications/statusnotifieritem/) · [GNOME AppIndicator extension](https://github.com/ubuntu/gnome-shell-extension-appindicator)

## Keyboard compatibility

| Keyboard and firmware | Available presets |
| --- | --- |
| **Keychron K10 HE** with VIA RGB Matrix firmware | Warm White and Amber solids, Ocean Blue and Violet breathing, Teal Spiral, and Rainbow Horizontal Wave |
| **Other Keychron RGB models** with a compatible VIA or Launcher lighting interface | Warm White, Amber, Ocean Blue, Violet, Teal, and Red solids |
| **Keychron single-color models** with a compatible lighting interface | Dim, Medium, and Bright |

The app detects the lighting interface exposed by the keyboard’s firmware. It supports compatible QMK and Keychron ZMK interfaces, including RGB Matrix, RGB Light, LED Matrix, basic backlight, and older VIA 2 lighting. Lighting changes are temporary and leave firmware and onboard settings intact.

**Hardware tested:** Keychron K10 HE ANSI over USB. Additional model coverage is based on firmware references and simulated reports. Compatibility can vary by model, lighting variant, and firmware version. USB Cable mode is required. Bluetooth and 2.4 GHz receivers are currently unsupported.

If the app reports a communication error, connect the keyboard directly by USB and close VIA or Keychron Launcher. Select **Retry Connection** if the menu offers it. When reporting a compatibility result, include the keyboard model, layout, lighting variant, firmware version, macOS version, and the message shown in the app.

## Development

Run the simulated firmware and update-check tests with `./Tests/run.sh`. The build creates an ad hoc-signed app for the current Mac’s architecture.

To make an update available to clients, increase `CFBundleShortVersionString` in `Info.plist`, build the app, and publish a stable GitHub release marked **Latest**. Use the same version in the tag and ZIP filename, for example `v1.0.3` and `Keychron-Scheduler-1.0.3-macOS.zip`. Attach the ZIP before publishing.

Firmware references are available in [Keychron QMK](https://github.com/Keychron/qmk_firmware/blob/2025q3/quantum/via.c), [Keychron ZMK](https://github.com/Keychron/zmk/blob/rtl8762g/app/src/launcher/launcher.c), and [legacy QMK VIA](https://github.com/qmk/qmk_firmware/blob/0.18.17/quantum/via.c).
