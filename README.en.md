<div align="center">

<a href="README.md"><img src="docs/images/zh-off.svg" alt="中文"></a>&nbsp;<a href="README.en.md"><img src="docs/images/en-on.svg" alt="English"></a>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/icon-dark.png">
  <img src="docs/images/icon-light.png" width="128" alt="">
</picture>

# Pinch Remote

Control a Windows PC with one hand, from an Apple Watch

[Download](https://github.com/Applepinea/Pinch-Remote/releases/latest) · [Install](#install) · [FAQ](#faq)

</div>

Pinch your fingers and the PC clicks the mouse. Turn your wrist to move the pointer, turn the crown to scroll.

It is for the times your hands are not on the keyboard: reading comics in bed, leaning back with a visual novel, standing up to give a talk. You choose which key a pinch presses, from the keyboard, the mouse or an Xbox controller.

The watch talks to the PC directly over Bluetooth. There is no server, and the phone can stay in another room. It keeps working after the watch screen dims.

**The app itself is only in Chinese for now.** The Chinese labels you need are given in brackets below.

![The PC window. Whatever the watch presses lights up](docs/images/pc.png)

The PC program sits in the tray. Open its window to see whether the watch is connected and what it just pressed.

## On the watch

<table>
<tr>
<td align="center" valign="top" width="25%"><img src="docs/images/watch-main.png" width="200" alt="Main screen. A tap does the same as a pinch"><br>Main screen. A tap does the same as a pinch</td>
<td align="center" valign="top" width="25%"><img src="docs/images/watch-both.png" width="200" alt="With a second key for the double pinch"><br>With a second key for the double pinch</td>
<td align="center" valign="top" width="25%"><img src="docs/images/watch-settings.png" width="200" alt="Settings, right on the watch"><br>Settings, right on the watch</td>
<td align="center" valign="top" width="25%"><img src="docs/images/watch-crown.png" width="200" alt="The crown can do more than scroll"><br>The crown can do more than scroll</td>
</tr>
</table>

| You do | The PC gets |
| --- | --- |
| Pinch once | Left mouse button, unless you change it |
| Pinch twice, quickly | Nothing until you pick a key |
| Hold a key on the screen | The key stays down until you let go |
| Turn your wrist | Mouse movement, or the left or right stick. Off by default |
| Turn the crown | Scrolling, or sideways scrolling, zoom, volume, arrow keys, switching tabs |

Apple's own double tap only works while the screen is lit, and it arrives more than a second late. So Pinch Remote detects pinches itself, from the accelerometer and gyroscope. Watches without double tap work too.

## On the iPhone

<table>
<tr>
<td align="center" valign="top"><img src="docs/images/phone-light.png" width="240" alt="Light"><br>Light</td>
<td align="center" valign="top"><img src="docs/images/phone-dark.png" width="240" alt="Dark"><br>Dark</td>
</tr>
</table>

The phone is only for installing and for settings. Change them here if the watch is too small for you; the two stay in sync.

## What you need

- Apple Watch with watchOS 11 or later
- iPhone with iOS 18 or later
- A PC with Bluetooth and Windows 10 version 2004 or later
- To use it as a controller, the [ViGEmBus driver](https://github.com/nefarius/ViGEmBus/releases). It is no longer maintained, and you can skip it if you only need keyboard and mouse

## Install

**PC**

1. Download `PinchRemote.exe` from the [releases page](https://github.com/Applepinea/Pinch-Remote/releases/latest), put it in a folder you won't delete, and open it. It is not signed, so Windows may warn you.
2. It stays in the tray at the bottom right. To start it with Windows, turn on 开机自动启动 in the window's settings (设置).

**Watch and iPhone**

It is not on the App Store. You sign it with your own Apple ID. With a free account the app stops working after 7 days; install it again and your pairing and settings are still there.

1. Download `PinchRemote.ipa` from the [releases page](https://github.com/Applepinea/Pinch-Remote/releases/latest).
2. On Windows, sign in to [WatchBridge](https://github.com/AdminZachary/WatchBridge) with your Apple ID and install that file. The watch app is installed along with it.
3. If asked, turn on Developer Mode on the iPhone and the watch, then trust the certificate in Settings → General → VPN & Device Management on the iPhone.

**Pairing**

Open the program on the PC, then Pinch Remote on the watch. They pair by themselves, with no code to type. To pair another watch later, click 配对手表 (Pair a watch) in the PC window.

## Getting comfortable

- **The pointer goes the wrong way**: click 校准指针 (Calibrate pointer) at the top of the PC window and follow the dot for about half a minute.
- **You want to pinch fast**: set the haptics (震动) to 清脆 (Crisp) and give only the single pinch a key. With a double pinch set, every pinch waits a moment to see whether a second one follows.
- **Stray presses, or missed pinches**: adjust the sensitivity on the watch in 设置 → 捏合识别 (Settings → Pinch detection). Single and double have their own sliders. While typing or carrying things, click 暂停 (Pause) on the PC.
- **Bluetooth won't connect**: turn on Wi‑Fi 备用 (Wi‑Fi backup) in the PC window's settings. Both must be on the same local network.

## How accurate is it

On recordings that were kept out of training, it caught 202 of 223 single pinches, and pressed 62 times by mistake in about 68 minutes of everyday movement, or roughly once a minute. That is at the highest sensitivity, which is the default. Lower settings press less by mistake and miss a few more.

All the recordings come from one person, so it may do worse on your wrist. Double pinches are less reliable than single ones.

## Safety

- A device that was never paired cannot control the PC, and every command is encrypted.
- On disconnect, pause or exit, the PC releases every key and stick. Nothing stays stuck.
- Pairing does not ask you to compare a code, so someone nearby could get in first during the minutes it is open. Every paired device is listed in the PC window's settings, where you can remove it.

## FAQ

**WatchBridge can't sign in to my Apple ID**

Since late December 2026 Apple has been refusing some third-party signing tools with -29004, -22411 or 503, whether or not the password is right. Update WatchBridge, reset its Anisette state or switch to another Anisette server in its settings, restart it and try again. Don't keep retrying; wait a few hours. See [its issues](https://github.com/AdminZachary/WatchBridge/issues) for news.

**The iPhone icon doesn't follow dark mode**

Home Screen icons have their own setting: hold the Home Screen → Edit → Customize → Automatic or Dark. You can also fix the icon to light or dark inside Pinch Remote on the iPhone.

**The PC window is empty**

It needs Microsoft's [WebView2](https://developer.microsoft.com/microsoft-edge/webview2/), which comes with Windows 11. The remote works without it.

## Building it yourself

- PC: install .NET 10 and run `dotnet build windows/PinchRemote`. Tests: `dotnet test windows/PinchRemote.Tests`.
- Watch and iPhone: GitHub Actions builds an unsigned `.ipa`, so you don't need a Mac.
- The wire format is in [docs/PROTOCOL.md](docs/PROTOCOL.md) and the tests on a real watch are in [docs/PROBE_RESULTS.md](docs/PROBE_RESULTS.md), both in Chinese.

Questions and ideas are welcome in [Issues](https://github.com/Applepinea/Pinch-Remote/issues), in Chinese or English.

Author: [csacsa.cn](https://csacsa.cn) · License: [AGPL‑3.0](LICENSE)
