# 平板试用：Teclast P40HD（Unisoc T606）

## 结论

当前没有可刷入 P40HD 的 Revolution III 镜像，也无法从本仓库直接产出：

- OpenHarmony 官方源码覆盖 RK3568/RK3588/Hi3516 等平台，T606 需要独立 BSP
  （Bootloader、内核、设备树、显示/触摸/WiFi/GPU 驱动）；
- 台电消费级平板没有官方 Bootloader 解锁；
- RK3568 镜像禁止刷入 T606（见 [FLASHING.md](FLASHING.md)）。

适用于 ARM 真机的镜像目标是 HiHope DAYU200 / RK3568。

## 当天可用的试用路径：局域网 VNC 触摸屏

平板不装系统，仅作为触摸显示器连接 PC 上的 QEMU 桌面：

1. 平板与 PC 接入同一局域网。
2. PC 上运行 `scripts/run-tablet-vnc.sh`（默认 VNC 监听 `0.0.0.0:5901`，
   首次运行需在 Windows 防火墙中允许 `qemu-system-x86_64.exe`）。
3. 平板安装 VNC 客户端（AVNC / MultiVNC / RealVNC Viewer），连接
   `<PC 局域网 IP>:5901`。
4. 即可触摸操作 Dock、闪念胶囊、One Step 与 AI 助手（1920x1080，客户端可缩放）。

注意：VNC 无密码，仅限可信局域网；悬停效果依赖客户端是否发送指针移动事件。

## HAP 侧载（仅限已运行 OpenHarmony 4.1 的设备）

`Launcher-arm64.hap` 是系统桌面应用，需要设备信任其签名并具备系统应用权限；
Android 平板上无法安装。安装方法见仓库 Release 或 `dist/tablet/INSTALL.md`。