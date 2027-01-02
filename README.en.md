<div align="center">

<a href="README.md"><img src="docs/images/zh-off.svg" alt="中文"></a>&nbsp;<a href="README.en.md"><img src="docs/images/en-on.svg" alt="English"></a>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/icon-dark.png">
  <img src="docs/images/icon-light.png" width="128" alt="">
</picture>

# Pinch Remote

Control a Windows PC with one hand, from an Apple Watch

[Download](https://github.com/Applepinea/Pinch-Remote/releases/latest) · [Install](#install)

</div>

Pinch your fingers and the PC clicks the mouse. Turn your wrist to move the pointer, turn the crown to scroll.

It is for the times your hands are not on the keyboard: reading comics in bed, leaning back with a visual novel, standing up to give a talk. You choose which key a pinch presses, from the keyboard, the mouse or an Xbox controller.

The watch talks to the PC directly over Bluetooth. There is no server, and the phone can stay in another room. It keeps working after the watch screen dims.

It follows the language of your system: English, Simplified Chinese, Traditional Chinese or Japanese, and English for any other. The pictures below show it in Chinese.

![Main window on the PC](docs/images/pc.png)

The PC program sits in the tray. Open its window to see whether the watch is connected and what it just pressed.

## On the watch

<table>
<tr>
<td align="center" valign="top" width="25%"><img src="docs/images/watch-main.png" width="200" alt="Main screen"><br>Main screen</td>
<td align="center" valign="top" width="25%"><img src="docs/images/watch-both.png" width="200" alt="Main screen, two keys"><br>Main screen, two keys</td>
<td align="center" valign="top" width="25%"><img src="docs/images/watch-second.png" width="200" alt="Second page"><br>Second page</td>
<td align="center" valign="top" width="25%"><img src="docs/images/watch-edit.png" width="200" alt="Editing the second page"><br>Editing the second page</td>
</tr>
<tr>
<td align="center" valign="top" width="25%"><img src="docs/images/watch-settings.png" width="200" alt="Settings"><br>Settings</td>
<td align="center" valign="top" width="25%"><img src="docs/images/watch-sensitivity.png" width="200" alt="Sensitivity"><br>Sensitivity</td>
<td align="center" valign="top" width="25%"><img src="docs/images/watch-crown.png" width="200" alt="Crown functions"><br>Crown functions</td>
</tr>
</table>

| You do | The PC gets |
| --- | --- |
| Pinch once | Left mouse button, unless you change it |
| Pinch twice, quickly | Nothing until you pick a key |
| Hold a key on the screen | The key stays down until you let go |
| Tap a key on the screen | One press, for when pinching is awkward |
| Turn your wrist | Mouse movement, or the left or right stick. Off by default |
| Turn the crown | Scrolling, or sideways scrolling, zoom, volume, arrow keys, switching tabs |

Apple's own double tap only works while the screen is lit, and it arrives more than a second late. So Pinch Remote detects pinches itself, from the accelerometer and gyroscope. Watches without double tap work too.

**Second page.** Swipe left on the main screen. It holds up to six keys that you tap, from the keyboard, the mouse or the controller. Letters in a circle are controller buttons. The pencil at the top right lets you add, remove and change keys, and drag them into order. Pinches, the wrist and the crown keep working on this page.

**Key combinations.** When choosing a key, tap Ctrl, Shift, Alt or Win first, then the key to press with them, such as Ctrl+Z. Common ones like copy, paste and switching windows are ready to pick. They work for pinches and for the second page.

**Touch lock.** While the watch screen is dimmed, the first touch only lights it up and presses nothing. Pinches and the crown keep working. On by default; turn it off with **Touch lock** in the settings.

**Sensitivity.** Single pinch, double pinch, gyroscope and crown each have a slider in **Settings → Sensitivity**.

## On the iPhone

<table>
<tr>
<td align="center" valign="top"><img src="docs/images/phone-light.png" width="240" alt="Light"><br>Light</td>
<td align="center" valign="top"><img src="docs/images/phone-dark.png" width="240" alt="Dark"><br>Dark</td>
</tr>
</table>

The phone is only for installing and for settings. Change them here if the watch is too small for you, including the keys of the second page; the two stay in sync.

## What you need

- Apple Watch with watchOS 11 or later
- iPhone with iOS 18 or later
- A PC with Bluetooth and Windows 10 version 2004 or later
- [WebView2](https://developer.microsoft.com/microsoft-edge/webview2/) to show the PC window. Windows 11 includes it
- To use it as a controller, the [ViGEmBus driver](https://github.com/nefarius/ViGEmBus/releases). It is no longer maintained, and you can skip it if you only need keyboard and mouse

## Install

**PC**

1. Download `PinchRemote.exe` from the [releases page](https://github.com/Applepinea/Pinch-Remote/releases/latest), put it in a folder you won't delete, and open it. It is not signed, so Windows may warn you.
2. It stays in the tray at the bottom right. To start it with Windows, turn on **Start with Windows** in the window's settings.

**Watch and iPhone**

It is not on the App Store. You sign it with your own Apple ID. With a free account the app stops working after 7 days; install it again and your pairing and settings are still there.

1. Download `PinchRemote.ipa` from the [releases page](https://github.com/Applepinea/Pinch-Remote/releases/latest).
2. On Windows, sign in to [WatchBridge](https://github.com/AdminZachary/WatchBridge) with your Apple ID and install that file. The watch app is installed along with it.
3. If asked, turn on Developer Mode on the iPhone and the watch, then trust the certificate in Settings → General → VPN & Device Management on the iPhone.

**Pairing**

Open the program on the PC, then Pinch Remote on the watch. They pair by themselves, with no code to type. To pair another watch later, click **Pair watch** in the PC window.

## Getting comfortable

- **The pointer goes the wrong way**: click **Calibrate** at the top of the PC window and follow the dot for about half a minute.
- **You want to pinch fast**: set the haptics to **Crisp** and give only the single pinch a key. With a double pinch set, every pinch waits a moment to see whether a second one follows.
- **Stray presses, or missed pinches**: adjust the sensitivity on the watch in **Settings → Sensitivity**. Single and double have their own sliders. While typing or carrying things, click **Pause** on the PC.
- **Bluetooth won't connect**: turn on **Wi‑Fi fallback** in the PC window's settings. Both must be on the same local network.

## Safety

- A device that was never paired cannot control the PC, and every command is encrypted.
- On disconnect, pause or exit, the PC releases every key and stick. Nothing stays stuck.
- Pairing does not ask you to compare a code, so someone nearby could get in first during the minutes it is open. Every paired device is listed in the PC window's settings, where you can remove it.

## Building it yourself

- PC: install .NET 10 and run `dotnet build windows/PinchRemote`. Tests: `dotnet test windows/PinchRemote.Tests`.
- Watch and iPhone: GitHub Actions builds an unsigned `.ipa`, so you don't need a Mac.
- Translations are in `apple/Shared/Localizable.xcstrings`, `apple/Watch/InfoPlist.xcstrings` and `windows/PinchRemote.Core/strings.json`. The Chinese texts in the code are the keys, and the tests fail if a translation is missing.
- The wire format is in [docs/PROTOCOL.md](docs/PROTOCOL.md) and the tests on a real watch are in [docs/PROBE_RESULTS.md](docs/PROBE_RESULTS.md), both in Chinese.

Questions and ideas are welcome in [Issues](https://github.com/Applepinea/Pinch-Remote/issues), in Chinese or English.

## License

The code is licensed under [AGPL-3.0](LICENSE). No one other than the author is authorized to publish this app, or a modified version of it, on the App Store.

Author: [csacsa.cn](https://csacsa.cn)
