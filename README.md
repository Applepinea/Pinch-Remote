# Pinch Remote

把 Apple Watch 变成 Windows 电脑的单手遥控器：捏一下手指翻页、推进剧情，转动手腕移动鼠标，转动表冠滚动页面。

手表和电脑直接用蓝牙连接，不经过服务器，也不需要手机在旁边。

## 需要什么

- Apple Watch：watchOS 11 或更新。不支持双指互点的型号也能用，识别是自己做的；也可以点屏幕。
- iPhone：iOS 18 或更新，只用来安装和改设置。
- 电脑：Windows 10 2004 或更新，带蓝牙。
- 想当手柄用，还要装 [ViGEmBus 驱动](https://github.com/nefarius/ViGEmBus/releases)。它已停止更新，只用键盘鼠标的话不用装。

## 安装

**电脑**

1. 在[发布页](https://github.com/Applepinea/Pinch-Remote/releases/latest)下载 `PinchRemote.exe`，放在一个不会删的文件夹里，双击打开。程序没有签名，Windows 可能会提醒。
2. 它会待在右下角托盘里。想开机自动启动，在窗口的"设置"里打开。

**手表和 iPhone**

没有上架 App Store，要用自己的 Apple ID 签名安装。免费账号签的 App 7 天后失效，重新装一次即可，配对和设置会保留。

1. 在[发布页](https://github.com/Applepinea/Pinch-Remote/releases/latest)下载 `PinchRemote.ipa`。
2. 用 [WatchBridge](https://github.com/AdminZachary/WatchBridge)（Windows）登录 Apple ID，选这个文件安装。手表 App 会一起装上。
3. 如果系统要求，在 iPhone 和手表上打开开发者模式，并在 iPhone 的 设置 → 通用 → VPN 与设备管理 里信任证书。

**配对**：打开电脑上的程序，再打开手表上的 Pinch Remote，会自动配对，不用输数字。第一次打开时电脑会自动等待配对，以后换手表点"配对手表"。

## 怎么用

| 动作 | 效果 |
| --- | --- |
| 捏一下 / 捏两下 | 按一次对应的键。默认捏一下是鼠标左键，捏两下没有设 |
| 按住屏幕上的键 | 电脑一直按着，松手才放开 |
| 转动表冠 | 滚轮 |
| 转动手腕 | 关闭、鼠标、左摇杆或右摇杆 |

按键、灵敏度、震动都能在手表的设置里改，也能在 iPhone App 里改，两边同步。

界面跟随系统语言：简体中文、繁體中文、English、日本語，其他语言显示英文。

- **指针方向不顺手**：点电脑窗口上方的"校准指针"，跟着圆点移动约半分钟。不校准也能用，手表的"陀螺仪"页和电脑的"设置"里都能重置。
- **想连续快捏**：震动选"清脆"，并且只设"捏一下"。设了"捏两下"就要多等一会儿来分辨。
- **蓝牙连不上**：在电脑窗口的"设置"里打开 Wi‑Fi 备用，手表和电脑要在同一个局域网。

断线、暂停或退出时，电脑会松开所有按键和摇杆。没有配对过的设备不能控制电脑。

## 常见问题

**WatchBridge 登录不上 Apple ID**
从 2026 年 12 月下旬起，苹果会拒绝一部分第三方签名工具的登录，报 -29004、-22411 或 503，和密码对不对没关系。先更新到最新版，在它的设置里重置 Anisette 状态或换一个 Anisette 服务器，重启后再试。别连续反复试，隔几小时再来。进展看[它的问题页](https://github.com/AdminZachary/WatchBridge/issues)。

**iPhone 图标不跟着深色模式变**
主屏幕图标的颜色是单独的设置：长按主屏幕 → 编辑 → 自定 → 选"自动"或"深色"。也可以在 iPhone 的 Pinch Remote 最下面固定选浅色或深色。

**电脑窗口是空的**
需要微软的 [WebView2](https://developer.microsoft.com/microsoft-edge/webview2/)，Windows 11 自带。没有它遥控也照常能用。

## 自己编译

- 电脑：装 .NET 10，运行 `dotnet build windows/PinchRemote`。测试是 `dotnet test windows/PinchRemote.Tests`。
- 手表和 iPhone：GitHub Actions 会编译出未签名的 `.ipa`，不需要 Mac。
- 翻译在 `apple/Shared/Localizable.xcstrings`、`apple/Watch/InfoPlist.xcstrings` 和 `windows/PinchRemote.Core/strings.json`，代码里的中文就是键。加了新文字没有翻译，测试会失败。
- 通信格式见 [docs/PROTOCOL.md](docs/PROTOCOL.md)。

许可证：AGPL‑3.0
