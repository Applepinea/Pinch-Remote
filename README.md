<div align="center">

<a href="README.md"><img src="docs/images/zh-on.svg" alt="中文"></a>&nbsp;<a href="README.en.md"><img src="docs/images/en-off.svg" alt="English"></a>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/icon-dark.png">
  <img src="docs/images/icon-light.png" width="128" alt="">
</picture>

# Pinch Remote

用 Apple Watch 单手控制电脑，支持 Windows，Linux 和 macOS 为测试版

[下载](https://github.com/Applepinea/Pinch-Remote/releases/latest) · [安装](#安装)

</div>

捏一下手指，电脑就点一下鼠标。转手腕移动指针，转表冠滚动页面。

适合手不想放在键盘鼠标上的时候：躺着看漫画、靠在椅子上推视觉小说、站着讲 PPT。捏一下对应哪个键可以自己选，键盘、鼠标和 Xbox 手柄的键都行。

手表和电脑直接用蓝牙连，不经过服务器，也不用带手机。屏幕变暗以后照样能用。

界面跟随系统语言，有简体中文、繁體中文、English 和日本語，其他语言显示英文。

![电脑端主窗口](docs/images/pc.png)

电脑程序平时待在托盘里。打开窗口能看到手表连没连上、刚才按了什么。

## 手表上

<table>
<tr>
<td align="center" valign="top" width="25%"><img src="docs/images/watch-main.png" width="200" alt="主界面"><br>主界面</td>
<td align="center" valign="top" width="25%"><img src="docs/images/watch-both.png" width="200" alt="主界面（双键）"><br>主界面（双键）</td>
<td align="center" valign="top" width="25%"><img src="docs/images/watch-second.png" width="200" alt="第二页"><br>第二页</td>
<td align="center" valign="top" width="25%"><img src="docs/images/watch-edit.png" width="200" alt="编辑第二页"><br>编辑第二页</td>
</tr>
<tr>
<td align="center" valign="top" width="25%"><img src="docs/images/watch-settings.png" width="200" alt="设置"><br>设置</td>
<td align="center" valign="top" width="25%"><img src="docs/images/watch-sensitivity.png" width="200" alt="灵敏度"><br>灵敏度</td>
<td align="center" valign="top" width="25%"><img src="docs/images/watch-crown.png" width="200" alt="表冠功能"><br>表冠功能</td>
</tr>
</table>

| 动作 | 效果 |
| --- | --- |
| 捏一下 | 默认是鼠标左键，可以换 |
| 捏两下 | 默认没有设，要连着捏 |
| 按住屏幕上的键 | 电脑一直按着，松手才放开 |
| 点屏幕上的键 | 按一下，不方便捏的时候用 |
| 转手腕 | 移动鼠标，或者当左摇杆、右摇杆，默认关闭 |
| 转表冠 | 滚轮，也能改成左右滚动、缩放、音量、方向键、切换标签页 |

苹果自带的“互点两下”要亮屏才有反应，而且会慢一秒多，所以捏合是自己识别的，用的是手表的加速计和陀螺仪。不支持互点两下的旧型号也能用。

**第二页**　在主界面向左滑。最多放 6 个用手指点的键，键盘、鼠标、手柄的都行，带圆圈的字母是手柄键。点右上角的铅笔，可以添加、删除、换键，拖动能换位置。在第二页捏合、转手腕、转表冠照样有用。

**组合键**　选键时先点 Ctrl、Shift、Alt、Win，再选要一起按的键，比如 Ctrl+Z。复制、粘贴、切换窗口这些常用的可以直接选。捏合和第二页的键都能设。

**熄屏防误触**　手表熄屏时，第一下只点亮屏幕，不按键，捏合和表冠照常。默认打开，可以在设置里关掉。

**灵敏度**　捏一下、捏两下、陀螺仪和表冠各有一个滑块，都在 设置 → 灵敏度 里。

## iPhone 上

<table>
<tr>
<td align="center" valign="top"><img src="docs/images/phone-light.png" width="240" alt="浅色"><br>浅色</td>
<td align="center" valign="top"><img src="docs/images/phone-dark.png" width="240" alt="深色"><br>深色</td>
</tr>
</table>

手机只用来安装和改设置。嫌手表屏幕小就在这里改，第二页的键也能在这里加，两边会同步。

## 需要什么

- Apple Watch，watchOS 11 或更新
- iPhone，iOS 18 或更新
- 带蓝牙的电脑，系统是下面任意一种：
  - Windows 10 2004 或更新
  - Linux，要有 BlueZ（测试版）
  - macOS 14 或更新（测试版）
- Windows 上，电脑窗口要用 [WebView2](https://developer.microsoft.com/microsoft-edge/webview2/) 显示，Windows 11 自带
- Windows 上想当手柄用，还要装 [ViGEmBus 驱动](https://github.com/nefarius/ViGEmBus/releases)。它已经停止更新，只用键盘鼠标就不用装。Linux 不用另装，macOS 不能当手柄用

## 安装

**Windows**

1. 在[发布页](https://github.com/Applepinea/Pinch-Remote/releases/latest)下载 `PinchRemote.exe`，放在一个不会删的文件夹里，双击打开。程序没有签名，Windows 可能会提醒。
2. 它会待在右下角托盘里。想开机自动启动，在窗口的“设置”里打开。

**Linux（测试版）**

连接和按键只用模拟的手表测过，还没用真手表试过。遇到问题请到 [Issues](https://github.com/Applepinea/Pinch-Remote/issues) 里说。

1. 在[发布页](https://github.com/Applepinea/Pinch-Remote/releases/latest)下载 `PinchRemote-linux-x64.tar.gz`，ARM 电脑下载 `arm64` 那个，解压。
2. 在解压出来的文件夹里打开终端，运行一次下面的命令，允许它模拟键盘和鼠标。想撤销就把 `setup` 换成 `unsetup`。

   ```bash
   sudo ./PinchRemote setup
   ```

3. 启动它，窗口会在浏览器里打开。

   ```bash
   ./PinchRemote
   ```

它会待在托盘里。桌面没有托盘时，再运行一次就能打开窗口。按键按美式键盘的位置发送，用其他键盘布局时，字母可能不一样。

**macOS（测试版）**

只在没有蓝牙的 Mac 上测过，还没用真手表试过。遇到问题请到 [Issues](https://github.com/Applepinea/Pinch-Remote/issues) 里说。

1. 在[发布页](https://github.com/Applepinea/Pinch-Remote/releases/latest)下载 `PinchRemote-mac.dmg`，打开后把 Pinch Remote 拖进“应用程序”文件夹。
2. 程序没有经过苹果公证，第一次打开会被拦下。到 系统设置 → 隐私与安全性 里点“仍要打开”，或者在终端运行下面的命令，再打开它。

   ```bash
   xattr -dr com.apple.quarantine "/Applications/Pinch Remote.app"
   ```

3. 按提示允许使用蓝牙，再到 系统设置 → 隐私与安全性 → 辅助功能 里打开 Pinch Remote，它才能按键。更新版本后可能要重新允许。

它会待在菜单栏里。组合键会换成 Mac 的，比如 Ctrl+C 会变成 Command+C。

**手表和 iPhone**

没有上架 App Store，要用自己的 Apple ID 签名安装。免费账号签的 App 7 天后失效，重新装一次就行，配对和设置都会保留。

1. 在[发布页](https://github.com/Applepinea/Pinch-Remote/releases/latest)下载 `PinchRemote.ipa`。
2. 在 Windows 上用 [WatchBridge](https://github.com/AdminZachary/WatchBridge) 登录 Apple ID，选这个文件安装。手表 App 会一起装上。
3. 如果系统要求，在 iPhone 和手表上打开开发者模式，再到 iPhone 的 设置 → 通用 → VPN 与设备管理 里信任证书。

**配对**

先打开电脑上的程序，再打开手表上的 Pinch Remote，会自动配对，不用输数字。以后要换手表，点电脑窗口上的“配对手表”。

## 用得顺手一点

- **指针方向不对**：点电脑窗口上方的“校准指针”，跟着圆点移动大约半分钟。
- **想连续快捏**：震动选“清脆”，只设“捏一下”。设了“捏两下”，每次都要多等一会儿来分辨。
- **老是误触，或者捏了没反应**：在手表的 设置 → 灵敏度 里调，捏一下和捏两下分开调。打字或者拿东西时，可以在电脑上点“暂停”。
- **蓝牙连不上**：在电脑窗口的“设置”里打开 Wi‑Fi 备用。手表和电脑要在同一个局域网。

## 安全

- 没配对过的设备不能控制电脑，所有命令都加密。
- 断线、暂停或退出时，电脑会松开所有按键和摇杆，不会卡键。
- 配对时不核对数字，所以配对打开的那几分钟里，附近的人有可能抢先连上。连上的设备都列在电脑窗口的“设置”里，可以随时移除。

## 自己编译

- Windows：装 .NET 10，运行 `dotnet build windows/PinchRemote`。测试是 `dotnet test windows/PinchRemote.Tests`。
- Linux：装 .NET 10，运行 `dotnet build desktop/Linux`。
- macOS：装 .NET 10 和 Xcode，运行 `dotnet workload install macos`，再运行 `dotnet build desktop/Mac`。
- 手表和 iPhone：GitHub Actions 会编译出未签名的 `.ipa`，不需要 Mac。
- 界面文字的翻译在 `apple/Shared/Localizable.xcstrings`、`apple/Watch/InfoPlist.xcstrings` 和 `windows/PinchRemote.Core/strings.json`，代码里的中文就是键。漏了翻译，测试会失败。
- 通信格式见 [docs/PROTOCOL.md](docs/PROTOCOL.md)，真机测试记录见 [docs/PROBE_RESULTS.md](docs/PROBE_RESULTS.md)。

有问题或者想法，到 [Issues](https://github.com/Applepinea/Pinch-Remote/issues) 里说。

## 许可证

代码以 [AGPL-3.0](LICENSE) 授权。除作者本人外，未授权任何人将本应用或其改版上架 App Store。

作者网站：[csacsa.cn](https://csacsa.cn)
