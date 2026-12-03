# Vitals — 菜单栏系统仪表盘

![macOS](https://img.shields.io/badge/macOS-13%2B-black?logo=apple&logoColor=white)
![Swift](https://img.shields.io/badge/Swift-native-F05138?logo=swift&logoColor=white)
![Version](https://img.shields.io/badge/version-1.0.0-blue)
![License](https://img.shields.io/badge/license-MIT-green)

Vitals 是一个原生 macOS 菜单栏监控工具，类似 iStat Menus：常驻菜单栏显示 CPU、内存、网络、磁盘、温度/风扇/功耗等实时指标，点击展开液态玻璃仪表面板，**605 KB、零第三方依赖、无需任何系统权限**。

**纯 Swift + SwiftUI 编写，通过 swiftc 直接编译，不需要 Xcode 工程。**

| 面板 | 传感器 | 菜单栏 |
|:---:|:---:|:---:|
| ![](docs/screenshots/panel-cpu.png) | ![](docs/screenshots/panel-sensors.png) | ![](docs/screenshots/menubar.png) |

## 功能

| 模块 | 内容 |
|------|------|
| 处理器 | 总占用、用户/系统、每核负载（P/E 核分组）、负载均值、进程 CPU 排行 |
| 内存 | 已用/联动/应用/压缩/可回收、内存压力、交换空间、进程内存排行 |
| 网络 | 实时上下行速率、主接口/IP/网关/DNS、每接口速率、累计流量 |
| 磁盘 | 读写速率、卷容量、按进程的磁盘 I/O 排行、累计读写 |
| 传感器 | CPU（P/E 核）、GPU、SSD 温度、风扇转速、整机功耗（SMC） |
| 电池 | 电量、充电状态、剩余时间、健康度、循环次数、电压/电流（笔记本自动出现） |

菜单栏特性：

- 每个指标：彩色 SF Symbol + 三字母标签 + 等宽数字
- **固定宽度排版**：所有数值固定位数（真等宽字体），数据更新时菜单栏整体宽度不变，不会引起相邻图标跳动
- 可选 22×11 实时迷你走势曲线（sparkline）
- 自动适配深色/浅色菜单栏
- **指标顺序可调**：设置中用 ↑/↓ 调整，列表自上而下即菜单栏自左向右的排列
- 右键菜单：刷新频率、设置、退出

面板特性：

- **液态玻璃材质**：macOS 26+ 使用系统 `NSGlassEffectView`（运行时探测，真实模糊透出桌面），旧系统自动降级为系统弹出层毛玻璃
- **浅色主题**：白底黑字，与 macOS 系统观感一致；强调色按白底对比度加深
- 面板使用**自绘无边框面板**（non-activating NSPanel）而非 NSPopover——后者自带不透明底衬会遮住玻璃；玻璃内衬可读性渐变纱层保证亮色桌面上文字依然清晰
- 示波器风格走势图：真实时间轴（−60s → 现在）、自适应量程、右端实时亮点
- 全部数字使用等宽字体，读数不抖动
- 图表数据保留 60 个采样点（默认 1 秒一个）

## 数据来源（全部系统原生接口，无需额外权限）

- **CPU/内存**：Mach `host_statistics` / `host_statistics64`
- **网络**：`getifaddrs` 计数器 + `SCDynamicStore`（接口/网关/DNS）
- **磁盘**：IOKit `IOBlockStorageDriver` 注册表统计 + `URLResourceValues`（卷容量）
- **进程**：`proc_listallpids` + `proc_pid_rusage`（CPU 时间、内存足迹、磁盘 I/O）
- **传感器**：AppleSMC user client（温度 `flt/sp78`、风扇 `F0Ac`、功耗 `PSTR`）
- **电池**：`IOPowerSources` + IOKit `AppleSmartBattery`

SMC 温度键按机型自动发现并缓存（`~/Library/Preferences` 中按 `hw.model` 存储），Intel 与 Apple Silicon 均可运行（`UNIVERSAL=1 ./build.sh` 可编译通用二进制）。

## 构建与安装

直接下载预编译包：[`dist/Vitals-1.0.0.zip`](dist/Vitals-1.0.0.zip)，解压拖入 `/Applications` 即可。

从源码构建：

```bash
cd Vitals
./build.sh              # 编译 Vitals.app（当前架构）
UNIVERSAL=1 ./build.sh  # arm64 + x86_64 通用二进制

open build/Vitals.app   # 直接运行
```

安装到应用程序目录：

```bash
cp -R build/Vitals.app /Applications/
open /Applications/Vitals.app
```

首次运行如果被 Gatekeeper 提示（ad-hoc 签名），右键 Vitals.app → 打开，或：

```bash
xattr -dr com.apple.quarantine /Applications/Vitals.app
```

## 使用

- 菜单栏图标左键：展开/收起仪表面板
- 右键（或按住 ⌃ 点击）：刷新频率 / 设置… / 退出
- 面板底部：立即刷新、设置、退出
- 面板与设置窗口均为**失焦即关闭**（点击其他应用/桌面立即收起），无红绿灯按钮
- 设置窗口：选择菜单栏显示哪些指标、用 ↑/↓ 调整菜单栏排列顺序、是否显示标签与迷你曲线、刷新频率、登录自启（按住窗口空白处可拖动）

## 卸载

1. 菜单栏右键 → 退出 Vitals
2. 删除 `/Applications/Vitals.app`
3. 如开启过登录自启：删除 `~/Library/LaunchAgents/com.hepeng.vitals.plist`
4. 偏好数据：`defaults delete com.hepeng.vitals`（可选）

## 已知限制

- 沙箱化分发（App Store）无法读取 SMC 与全部进程信息；Vitals 定位为自用工具，不做沙箱
- 部分机型的部分 SMC 键有访问限制，读取失败的键会自动跳过；整机无电池时电池页自动隐藏
- 菜单栏宽度随启用指标数量增长，建议同时启用 2–4 个

## 工程结构

```
Vitals/
├── Sources/Vitals/
│   ├── main.swift            程序入口
│   ├── AppDelegate.swift     状态项/弹出面板/右键菜单/设置窗口
│   ├── AppState.swift        采样调度 + 发布状态 + 预览数据
│   ├── SystemSampler.swift   Mach/sysctl/IOKit/电池/进程采集
│   ├── SMC.swift             AppleSMC 直连（温度/风扇/功耗）
│   ├── StatusBar.swift       菜单栏图像手工绘制（AppKit）
│   ├── PopoverView.swift     面板外壳（标题/标签栏/页脚）
│   ├── Modules.swift         六个仪表模块
│   ├── Charts.swift          走势图/时间轴/核心条/量表/进程表
│   ├── SettingsView.swift    设置界面 + LaunchAgent 自启
│   ├── Theme.swift           配色/字体/格式化
│   └── Preview.swift         离屏渲染自查（--preview）与数据自检（--dump）
├── Resources/Info.plist
├── Resources/AppIcon.icns
└── build.sh
```

## 自检命令

```bash
# 打印一次全量实时数据（用于验证采集是否正常）
./build/Vitals.app/Contents/MacOS/Vitals --dump

# 离屏渲染全部界面截图（无需屏幕录制权限）
./build/Vitals.app/Contents/MacOS/Vitals --preview "$PWD/preview"
```
