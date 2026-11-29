# Revolution III ARM64 刷机说明

## 1. 适用平台

本包面向 **HiHope DAYU200 / RK3568 / ARM64**，系统为 **Revolution III（OpenHarmony 4.1 Release / API 11）**。

> **禁止刷入台电 P40HD / P4A6 / Unisoc Tiger T606。**  
> T606 与 RK3568 的 SoC、Bootloader、内核、设备树、GPU 和分区布局不同。当前没有经过验证的 T606 镜像，刷入可能导致设备无法启动。

## 2. 文件说明

优先使用单文件固件：

- `update.img`：Rockchip RKFW 整包，推荐用 RKDevTool 的“升级固件”功能烧录。

如果使用分区烧录，目录中还应包含：

- `config.cfg`：RKDevTool 分区配置。
- `parameter.txt`：分区表。
- `MiniLoaderAll.bin`：RK3568 Loader。
- `*.img`：系统、vendor、userdata、boot、resource、updater 等分区镜像。
- `SHA256SUMS`：所有发布文件的 SHA-256 校验清单。

## 3. 刷机前准备

- Windows 10/11 x64。
- RKDevTool（建议使用较新的 v3.x 版本）。
- Rockchip USB 驱动（DriverAssitant）。
- 可靠的数据线，连接到开发板的 **USB 3.0 OTG / 调试口**，不要接普通 USB Host 口。
- 开发板电源适配器。
- 显示器及开发板对应显示接口。
- 可选：串口工具，波特率 **1500000**。

刷机会擦除设备上的用户数据。请先备份原系统固件和重要数据，并确认手头有可恢复的原厂 DAYU200/RK3568 固件。

## 4. 校验刷机包

如果刷机包是在云端构建的，先把完整压缩包下载到连接开发板的那台 Windows 设备，校验压缩包自身的 SHA-256，再解压。不要试图让云端 Agent 直接操作你本地的 USB 开发板。

把 `update.img`、`SHA256SUMS` 和 `Verify-FlashPackage.ps1` 放在同一目录，例如：

```text
D:\RevolutionIII-RK3568\
├── update.img
├── SHA256SUMS
└── Verify-FlashPackage.ps1
```

在 PowerShell 中运行：

```powershell
powershell -ExecutionPolicy Bypass -File .\Verify-FlashPackage.ps1 -PackagePath .
```

只有输出 `VERIFIED ... files` 且 `update.img RKFW header` 为 `OK` 时才能继续。任何 SHA256 不匹配、文件缺失或固件头错误都必须停止刷机。

## 5. 使用 RKDevTool 刷机

1. 安装 Rockchip USB 驱动。
2. 打开 RKDevTool。
3. 推荐方式：选择“升级固件”，选中 `update.img`。
4. 分区方式：加载 `config.cfg`，确认其中镜像路径指向当前解压目录，且分区名与文件名一致。
5. 按住开发板 **RECOVERY** 键不放，给开发板上电。
6. 上电约 1–2 秒后松开 RECOVERY，使设备进入 Loader 或 Maskrom 模式。
7. 确认 RKDevTool 能识别设备。如果未识别，检查驱动、数据线和 USB 口，不要反复点击烧录。
8. 点击“升级”或“执行”，等待烧录完成。
9. 烧录成功后重启开发板，通过串口或显示器确认系统启动。

## 6. 启动检查

串口波特率使用 `1500000`。重点检查：

- 是否能进入 Revolution III 桌面。
- Dock、应用网格和搜索是否显示。
- 应用是否能枚举并启动。
- 一步台前调度面板是否能恢复真实任务。
- 闪念胶囊重启后是否保留。
- 右侧 AI 工具栏是否能滑出。
- 网络、显示、触摸、音频等硬件功能是否正常。

如果启动失败，保存完整串口日志和 RKDevTool 报错，不要重复盲目刷写。

## 7. 回滚

重新刷入事先备份的原厂 DAYU200/RK3568 固件。不要尝试用 RK3568 固件修复 T606 设备，也不要使用 Fastboot 命令刷写 RK3568 整包。

## 8. 参考

- [RK3568 OpenHarmony 编译与 Windows RKDevTool 烧录步骤](https://gitee.com/hbu-dragon/team_x/blob/master/homework/rk3568_quick_start/README.md)
- [Rockchip 固件打包格式说明](https://wiki.t-firefly.com/zh_CN/ROC-RK3328-PC/fw_pack_unpack.html)
- [RK3568 update.img 打包与烧录经验](https://m.elecfans.com/article/8907052.html)
