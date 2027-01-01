<div align="center">

<a href="README.md"><img src="docs/images/zh-on.svg" alt="中文"></a>&nbsp;<a href="README.en.md"><img src="docs/images/en-off.svg" alt="English"></a>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/icon-dark.png">
  <img src="docs/images/icon-light.png" width="128" alt="">
</picture>

# Pinch Remote

用 Apple Watch 单手控制 Windows 电脑

[下载](https://github.com/Applepinea/Pinch-Remote/releases/latest) · [安装](#安装) · [常见问题](#常见问题)

</div>

捏一下手指，电脑就点一下鼠标。转手腕移动指针，转表冠滚动页面。

适合手不想放在键盘鼠标上的时候：躺着看漫画、靠在椅子上推视觉小说、站着讲 PPT。捏一下对应哪个键可以自己选，键盘、鼠标和 Xbox 手柄的键都行。

手表和电脑直接用蓝牙连，不经过服务器，也不用带手机。屏幕变暗以后照样能用。

![电脑端窗口，手表按了什么，对应的键就会亮](docs/images/pc.png)

电脑程序平时待在托盘里。打开窗口能看到手表连没连上、刚才按了什么。

## 手表上

<table>
<tr>
<td align="center" valign="top" width="25%"><img src="docs/images/watch-main.png" width="200" alt="主界面，点屏幕和捏手指一样"><br>主界面，点屏幕和捏手指一样</td>
<td align="center" valign="top" width="25%"><img src="docs/images/watch-both.png" width="200" alt="再给“捏两下”设一个键"><br>再给“捏两下”设一个键</td>
<td align="center" valign="top" width="25%"><img src="docs/images/watch-settings.png" width="200" alt="在手表上就能改设置"><br>在手表上就能改设置</td>
<td align="center" valign="top" width="25%"><img src="docs/images/watch-crown.png" width="200" alt="表冠不止能滚动"><br>表冠不止能滚动</td>
</tr>
</table>

| 动作 | 效果 |
| --- | --- |
| 捏一下 | 默认是鼠标左键，可以换 |
| 捏两下 | 默认没有设，要连着捏 |
| 按住屏幕上的键 | 电脑一直按着，松手才放开 |
| 转手腕 | 移动鼠标，或者当左摇杆、右摇杆，默认关闭 |
| 转表冠 | 滚轮，也能改成左右滚动、缩放、音量、方向键、切换标签页 |

苹果自带的“互点两下”要亮屏才有反应，而且会慢一秒多，所以捏合是自己识别的，用的是手表的加速计和陀螺仪。不支持互点两下的旧型号也能用。

## iPhone 上

<table>
<tr>
<td align="center" valign="top"><img src="docs/images/phone-light.png" width="240" alt="浅色"><br>浅色</td>
<td align="center" valign="top"><img src="docs/images/phone-dark.png" width="240" alt="深色"><br>深色</td>
</tr>
</table>

手机只用来安装和改设置。嫌手表屏幕小就在这里改，两边会同步。

## 需要什么

- Apple Watch，watchOS 11 或更新
- iPhone，iOS 18 或更新
- Windows 10 2004 或更新的电脑，带蓝牙
- 想当手柄用，还要装 [ViGEmBus 驱动](https://github.com/nefarius/ViGEmBus/releases)。它已经停止更新，只用键盘鼠标就不用装

## 安装

**电脑**

1. 在[发布页](https://github.com/Applepinea/Pinch-Remote/releases/latest)下载 `PinchRemote.exe`，放在一个不会删的文件夹里，双击打开。程序没有签名，Windows 可能会提醒。
2. 它会待在右下角托盘里。想开机自动启动，在窗口的“设置”里打开。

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
- **老是误触，或者捏了没反应**：在手表的 设置 → 捏合识别 里调灵敏度，捏一下和捏两下分开调。打字或者拿东西时，可以在电脑上点“暂停”。
- **蓝牙连不上**：在电脑窗口的“设置”里打开 Wi‑Fi 备用。手表和电脑要在同一个局域网。

## 识别有多准

拿没参与训练的录音测，捏一下 223 次认出 202 次，约 68 分钟的日常活动里误触 62 次，大约一分钟一次。这是灵敏度调到最高（默认）的结果，调低会少误触，也会多漏几次。

录音全部来自同一个人，换个人戴可能没这么准。捏两下比捏一下差一些。

## 安全

- 没配对过的设备不能控制电脑，所有命令都加密。
- 断线、暂停或退出时，电脑会松开所有按键和摇杆，不会卡键。
- 配对时不核对数字，所以配对打开的那几分钟里，附近的人有可能抢先连上。连上的设备都列在电脑窗口的“设置”里，可以随时移除。

## 常见问题

**WatchBridge 登录不上 Apple ID**

从 2026 年 12 月下旬起，苹果会拒绝一部分第三方签名工具的登录，报 -29004、-22411 或 503，和密码对不对没关系。先更新到最新版，在它的设置里重置 Anisette 状态或换一个 Anisette 服务器，重启后再试。别连续反复试，隔几小时再来。进展看[它的问题页](https://github.com/AdminZachary/WatchBridge/issues)。

**iPhone 图标不跟着深色模式变**

主屏幕图标的颜色是单独的设置：长按主屏幕 → 编辑 → 自定 → 选“自动”或“深色”。也可以在 iPhone 的 Pinch Remote 里固定选浅色或深色。

**电脑窗口是空的**

需要微软的 [WebView2](https://developer.microsoft.com/microsoft-edge/webview2/)，Windows 11 自带。没有它，遥控也照常能用。

## 自己编译

- 电脑：装 .NET 10，运行 `dotnet build windows/PinchRemote`。测试是 `dotnet test windows/PinchRemote.Tests`。
- 手表和 iPhone：GitHub Actions 会编译出未签名的 `.ipa`，不需要 Mac。
- 通信格式见 [docs/PROTOCOL.md](docs/PROTOCOL.md)，真机测试记录见 [docs/PROBE_RESULTS.md](docs/PROBE_RESULTS.md)。

有问题或者想法，到 [Issues](https://github.com/Applepinea/Pinch-Remote/issues) 里说。

作者网站 [csacsa.cn](https://csacsa.cn) · 许可证 [AGPL‑3.0](LICENSE)
