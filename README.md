# PowerShot V1 BootDisk

通过 USB 在 Windows 或 macOS 上查看、启用或关闭 **Canon PowerShot V1** 的机身启动标志和 SD 卡 `BOOTDISK` 标记。写标志时，SD 卡可以留在相机里。

**仅适用于固件 1.2.0 · Windows 10/11 (.NET Framework 4.8) · macOS 12+ (Universal)**

> [!WARNING]
> **1.0.0-rc.1 是非官方实验版。** 两个标志都会持久保存，关机或取出电池不会撤销更改。写入中断可能导致相机无法启动或 SD 卡数据损坏。请先备份照片和原有启动文件，并给电池充满电。

![PowerShot V1 BootDisk 中文界面](docs/window.png)

## 快速开始

0. **装入固件。** 用读卡器连接 SD 卡，在根目录装入目标 `AUTOEXEC.BIN` 文件。
1. **准备相机。** 保持 USB 断开，在相机上装好 SD 卡，将相机的 USB 连接设为“照片导入/遥控”。退出电脑上可能占用相机的导入或遥控软件（macOS 上请关闭“照片”“图像捕捉”及 EOS Utility 等自动导入软件）。
2. **连接并读取。** 用 USB 数据线将一台 V1 直连电脑。Windows 运行 `V1BootDisk.exe`（macOS 运行 `V1BootDisk.app`），点击 **读取状态**。
3. **选择更改。** 两项默认均为“不更改”。按下表选择，点击 **确认更改**，核对弹窗中的变更清单。没有实际变化时，按钮保持灰色。
4. **等待回读。** 确认后请勿关机、拔线或换卡。等程序显示结果，再点 **读取状态**，分别核对机身和 SD 卡。
5. **重启相机。** 等待相机结束读写，断开 USB 后关机再开机。

> [!IMPORTANT]
> 同时更改两项时，程序先写 SD 卡并回读，确认无误后才写机身。两项不会自动一起回滚。若程序显示机身写入失败，SD 卡的更改可能已经生效。

## 两个开关怎么选

**机身启动标志**决定相机是否允许从启动卡加载程序。**SD 卡标志**只作用于当前这张卡。要从卡启动，两项都需要启用，卡根目录还要有与机型和固件匹配的 `AUTOEXEC.BIN`。

Bootdisk工具只管理标志，不复制或检查 `AUTOEXEC.BIN`。启用前，请先核对启动文件的来源和版本。**只打开两个开关不会解锁闪光同步或增加其他拍摄功能。**

| 你的目的 | 机身启动标志 | 机内 SD 卡 |
| --- | --- | --- |
| 只查看当前状态 | 不更改 | 不更改 |
| 首次启用，两个标志目前都关闭 | 启用 | 启用 |
| 机身已启用，换一张已备好启动文件的新卡 | 不更改 | 启用 |
| 让这张卡恢复为普通卡，保留机身设置 | 不更改 | 关闭 |
| 暂停从所有启动卡加载，保留卡上的标记 | 关闭 | 不更改 |
| 关闭机身和当前卡的两个标志 | 关闭 | 关闭 |

关闭标志不会删除卡上的文件。若准备移除 `AUTOEXEC.BIN`，需要先关闭当前卡的标志。否则可能会遇到开机黑屏卡死。

## 遇到问题

| 现象 | 建议操作 |
| --- | --- |
| 找不到相机 | 断开 USB 后检查连接模式，确认使用支持数据传输的线缆，并关闭占用相机的软件。 |
| SD 卡显示“不可用” | 查看界面中的具体原因。确认卡可写、布局受支持。遇到未知标记时请保留原始数据，不要反复尝试写入。 |
| 显示“写入状态待核实”或“操作未完成” | 先保留备份。待相机结束读写、连接恢复正常后重新读取两个标志。不要直接重复写入。 |
| 装入启动卡后无法正常启动 | 关机后拔出SD卡，尝试启动相机。之后连接USB，使用Bootdisk工具关闭启动机身启动标志。 |

点击 **打开备份目录** 可查看每次操作的记录。Windows 默认位置为 `%LOCALAPPDATA%\PowerShotV1BootDisk\Backups\`，macOS 默认位置为 `~/Library/Application Support/PowerShotV1BootDisk/Backups/`。

程序会在写入前保存所选目标的原始扇区，成功回读后保存对应快照。这些备份不包含照片。工具不提供整块恢复功能。

提交 Issue 时，请提供固件版本、Windows 版本、卡容量和文件系统、操作步骤及脱敏后的错误提示。请勿上传原始扇区、完整日志、相机序列号或固件文件。

## 兼容性与验证范围

- **设备** 仅接受 PowerShot V1 固件 1.2.0。程序会复核设备身份和相关固件函数的摘要。
- **存储卡** 仅处理单分区 MBR、512 字节扇区、分区起始扇区号为 2 至 65535 的部分 FAT16、FAT32 和大容量 exFAT 布局。GPT、多分区或标志位置含未知数据时会拒绝写卡。
- **写后校验** 机身逐字节比对整个 4096 字节启动区。SD 卡比对 MBR、分区首扇区及其前一个扇区，只允许预期的 8 字节标记变化。

## 注意事项/免责声明
使用第三方固件可能会导致您的设备产生不可预期的后果，下载并安装即代表您清楚这样做的后果，原作者不承担用户自行操作所造成的损失。

本项目仅作学习参考，不可将原版或改版用于任何形式的商业目的。

Use at your own risk.

## 从源码构建

### Windows

在 Windows 上安装 .NET SDK 和 .NET Framework 4.8 Developer Pack。在仓库根目录打开 PowerShell，运行以下命令即可编译并执行离线测试。

```powershell
.\build.ps1 -Test
```

生成的程序位于 `bin\Release\net48\V1BootDisk.exe`。项目使用 C#、WPF 和 Windows WPD。请保留 x86 构建目标，WPD 互操作结构依赖 32 位布局。

### macOS

在 macOS 上安装 Xcode Command Line Tools (`xcode-select --install`)。在仓库根目录打开终端，运行以下命令即可编译 Universal (`arm64` + `x86_64`) 应用包并执行离线测试。

```zsh
./macos/build.sh --test
```

生成的应用程序位于 `macos/build/Release/V1BootDisk.app`。macOS 版本使用原生 Swift、AppKit 与系统内置 `ImageCaptureCore` 框架实现 PTP 通信，无第三方依赖。


<details>
<summary>源码导航</summary>

| 文件 | 用途 |
| --- | --- |
| [MainWindow.xaml](src/MainWindow.xaml) · [App.cs](src/App.cs) | Windows 界面、确认弹窗与异步操作 |
| [Controller.cs](src/Controller.cs) | 写入顺序、备份和结果核验 |
| [Model.cs](src/Model.cs) | 机身标志、卡布局和本地记录 |
| [CameraSession.cs](src/CameraSession.cs) · [Fingerprints.cs](src/Fingerprints.cs) | V1 会话与版本检查 |
| [WpdPtp.cs](src/WpdPtp.cs) · [WpdInterop.cs](src/WpdInterop.cs) · [MtpTransfer.cs](src/MtpTransfer.cs) | Windows USB 通信 |
| [macos/src/App.swift](macos/src/App.swift) · [macos/src/MacPtp.swift](macos/src/MacPtp.swift) | macOS AppKit 界面与 ImageCaptureCore USB 通信 |
| [macos/src/Controller.swift](macos/src/Controller.swift) · [macos/src/Model.swift](macos/src/Model.swift) · [macos/src/CameraSession.swift](macos/src/CameraSession.swift) | macOS 核心校验、备份与 V1 会话逻辑 |

</details>
