# armbian-custom-builds

自定义 RK 系列板卡的 Armbian 构建仓库：**按板卡目录隔离，调用官方 [armbian/build](https://github.com/armbian/build) 在线（GitHub Actions）或本地编译镜像**。

每块板卡一个独立目录，构建时同步脚本只把选中板卡的 `config/`、`patch/`、`userpatches/` 拷入全新 clone 的官方 build 树 —— **板卡之间零干扰**（目录结构对齐构建机 192.168.60.170 `/home/xiaobao/U24/build/userpatches/` 的板内布局）。跨板共用能力放 `common/`（如 `common/extensions/`），由同步脚本一并投放到 `userpatches/extensions/`。

## 板卡清单

| 板卡 | SoC | BOARDFAMILY | 默认 BRANCH/RELEASE | 关键定制 |
|---|---|---|---|---|
| `aio-3288c` | RK3288 | rockchip | edge / noble | add-board DTS、WK2124 SPI-UART（RS232+RS485）、dwc2 host 修复、wk2xxx extension。`build.env` 出厂是桌面向（xfce），出 **server / minimal** 时 workflow 会追加 `usb-automount` + `audio-friendly-names` —— 后者原先的家族门控会把它挡掉（`rockchip` 不在 `rk35xx|rockchip-rk3588` 里）从而 `exit_with_error` 终止构建，2026-11-29 已按档放开：无桌面向不限家族（见「板上运维」） |
| `h96s` | RK3576 | rk35xx | vendor / noble | 目录名 `h96s`，实际 `BOARD=h96-m9`。2026-08-29 golden 基线：9999 DTS 补丁、SAI TDM lanes 修复、`h96-m9-configure`（音频/蓝牙/VPU）经 .csc hook 部署。启用 `audio-friendly-names`：声卡按 `ID_PATH` 起中文名（ht5010 → 「3.5mm 耳机输出」）并补装 `libcanberra-pulse`（桌面「设置 → 声音 → 测试」的事件音后端） |
| `am60-sa12` | RK3588 | rockchip-rk3588 | vendor / bookworm | rk3588-am60-sa12 DTS（kernel+u-boot）、tcpci_et7303.ko、触控/HDMI/RT5616 全套 overlay。`audio-friendly-names` 在无头模式下只装 `audio-switch`：本板显示经 HDMI0 出 4K30，有出声能力的出口是 HDMI0/HDMI1/DP/IT6621 桥，ALSA 默认落到哪张卡取决于内核注册顺序，没声就 `sudo audio-switch hdmi`（或 `hdmi1` / `dp` / `it6621`）切一次，`audio-switch list` 看候选；出厂不预设默认出口。**`3.5` 目标在本板切不动也不该切**：3.5mm 那路是 MS4344，DTS 用 `rockchip,dummy-codec` 占位（声卡注册、PCM 也在，但不会真出声，2026-09-11 v6 起已知限制）。overlay 里原先那套 RT5616 件（init 脚本 + service、UCM2 `Rockchip/rk3588-rt5616/`、WirePlumber `51-rt5616-default.lua/.conf`）**抬头写的是 CM3588-NAS，是照 cm3588-nas 抄来的**，本板 DTS 没有 rt5616 节点 → 全是死件；其中仍在起作用的是把 hdmi*/dp* 改名并统一压低优先级那段，会盖过 `audio-friendly-names` 的显示名。2026-11-25 判定后删除，本板也不再启用 `rt5616-audio-route`（那颗芯片只有 cm3588-nas 有） |
| `neardi-lz120` | RK3568 | rk35xx | vendor / bookworm | Neardi LZ120 工业底板，**无头服务端**。上游 armbian 没有这块板：`config/boards/neardi-lz120.csc` 是厂商件（1-12 行逐字节照抄 + provenance 头），U-Boot 的 defconfig/dts 走 `userpatches/u-boot/legacy/u-boot-radxa-rk35xx/{defconfig,dt}`。四个内核补丁：`0001-lz120-dts`（厂商 DTS 全套；已把 `&pwm7` 红外接收器改 `disabled` —— 它和 4G 电源 `en_4G` 抢同一个 `gpio0_C6`，开机刷 `Error applying setting`；已把 `&vp0`/`&vp1` 的 `cursor-win-id` 从厂商的 `CLUSTER0`/`CLUSTER1` 改成 `ESMART0`/`ESMART1` —— rk3568 的 cluster 窗在驱动里 `format_modifiers_afbc_no_linear_mode` 只报 AFBC 不含 linear，而 GNOME/mutter 的光标缓冲是 GBM linear AR24，`drm_atomic_check_only` 报 `invalid pixel format AR24 ... modifier 0x0` 把 mutter 那笔「CRTC+主平面+游标」整笔拒掉，症状是「原生 HDMI 无信号 + 看不见光标」而另一路照常出桌面；厂商全系 rk3568/rk3566 板都这么写，但自家图形栈光标走 AFBC 且 SDK 默认只开 hdmitx1 单屏，所以从没踩到。2026-11-24 板上实测定根因）；同补丁另新增 `rk3568-neardi-lz120-linux-hdmi1.dts` —— 整份只是 `#include` 基础那份 + `route_dsi0`/`dsi0`/`lt8912` 三个 `status = "disabled"`，两份 dtb 反编译 diff 恰好只有这三行（源码机 dtc 核对），`dtb-y` 里两份都注册）、`0002-lz120-lt8912-driver`（DSI→HDMI 桥：1080p vtotal 必须 1125，panel 节点必须带 `dsi,no-dcs-backlight`）、`0003-lz120-hdmiin`（RK628 HDMI-IN；手上这块板 U1000 是**空 BGA 焊盘**没贴片，i2c3 全总线 NACK 属预期，贴片板若不通先把中断脚改回厂商 4.19 的 `&gpio0 RK_PB7`；`hdmiin-sound` 已置 `status = "disabled"` —— 采集卡是 `rockchip,trcm-sync-tx-only` 的 symmetric-rate dummy codec，`rockchip,capture-only` 属性 simple-card 根本不解析，PCM 仍带 playback 子流，任何播放侧 `hw_params` 都被拒成 -22 并无限刷屏（实测 card2 播放 write EIO、采集 read EIO）；视频采集走 `/dev/video*` + media0，与这条 i2s 通路无关，关掉只砍伴音）、`0004-lz120-lt8912-hpd`（把 Tx2 的实际插拔接进 DRM。链路性质：DSI→LT8912 在 DRM 里算「面板」而不是可探测连接器 —— `dw_mipi_dsi_connector_detect()` 只在 `next_bridge` 带 `DRM_BRIDGE_OP_DETECT` 时才往下问，而那颗桥是纯 i2c 器件、不在 bridge 链上，于是恒 `connected`。补丁打开 0002 里厂商留着没编的 `LT8912_HDP_CHECK`，1s 轮询桥寄存器 `0xC1` bit7 = 接收端 5V/HPD（207 板实测：插显示器 `0xfc`、拔线 `0x00`；dts 里那根 `irq-gpio` = gpio2_C5 两种状态都恒高，**不能**当判据；`i2c-4` 上 `0x50` 读不到 EDID，桥的 DDC 没透出，模式仍取 dts 那份 1080p timing）：插入 → 复位桥再起流，拔出 → 停输出，跳变后 `drm_kms_helper_hotplug_event()`；插入这一跳动哪几步由运行时档位 `/sys/module/lt8912/parameters/hpd_wake_action` 决定（`0`=不碰芯片只发事件 / `1`=出厂默认，rst 低 100ms → 释放 → 等满 1s → 补 `0x09=0xff`/`0x0b=0x7c` → `enable(1)` / `2`=再补一次断电重上电与 `get_chipid`），换档后完整拔插一次即生效。r29/r30 出厂镜像板上实测：不接 `disconnected`、接上自动 `connected` 并长出第二条，**冷启动两路都接不抖**；从插入到出图约 2~3s。遗留「热插唤醒后 Tx2 画面底部抖」到 r31 收口成已知问题、不再追：三档 0/1/2 各走一次完整拔插全抖、只接 Tx2 单屏冷启动不抖但同样拔插后抖、抖动时 KMS 状态里 vp1 与平面还是 1920x1080 1:1 —— 于是「唤醒线程动哪几步」「双屏并发时钟」「vp1 dclk」「桌面重排」「`standby_cfg` 那 6 笔寄存器残留」和更早的「复位后 0 等待 → 首笔 `0xb2` NACK」全部排除，站得住的只剩「Tx2 被关掉再重新起流之后才抖」；现场按开机前接好屏规避，已经抖了只能重启恢复（重新拔插不自愈），未试方向留档在 csc。r31 另记一条：登录界面落在 Tx2（进桌面后主屏回 Tx1）—— greeter 归 gdm3 自己的 mutter 管，hook 的 greeter 入口是 lightdm，没覆盖到；「系统设置 → 显示器」里 Tx2 顶着「内置显示器」排第一这条**本轮没改** —— 标签只由 connector_type 决定，把它报成 HDMIA 会让 VOP2 的 `vop2_crtc_mode_fixup()` 命中 DP/HDMI 分支、跳过 vp1 的 dclk 取整，属时序改动而非纯改名，单独一轮实测（评估见 csc「本地追加 6」）；同时让 `detect()` 改问新导出的 `lt8912_get_hpd()`、连接器补 `polled = POLL_CONNECT\|POLL_DISCONNECT` 兜「事件早于 DRM 绑定」那一档。两处都用 `IS_ENABLED(CONFIG_DRM_LONTIUM_LT8912)` 圈住，那颗 bool 只有本板 `lz120-kernel-config` 置 y，同 family 其它板编出来的代码与改动前逐字节相同；单屏 dtb 下整条补丁是惰性的（桥节点 disabled → 不 probe → `-ENODEV` → 走原分支）。细节见 csc「本地追加 6」）。板级扩展 `lz120-kernel-config` 置 `CONFIG_DRM_LONTIUM_LT8912=y`（0002 新增的 bool，Kconfig **无 default**，不置 y 就是 DSI 正常而 HDMI 全黑）与 `CONFIG_DRM_PANEL_SIMPLE=y`（上游 `=m`，模块探测晚于 DRM 初始化 → 首屏黑/花）；两者只作用于本板，不动全局 `linux-rk35xx-vendor.config`。串口 `console=ttyFIQ0` 由厂商 DTS 的 `chosen/bootargs` 提供，**不需要**别板那个 serialcon hook。M.2 槽 = PCIe3x2（`combphy2_psq`，与原生 `&sata2` 互斥，厂商 dtsi 已把后者 disabled），实测 ASM1166 六口 SATA HBA 跑满 Gen3 x2、ahci 正常枚举；WiFi/BT = RTL8852BS：WiFi 由内核 `rtl8852bs`（SDIO `024c:b852`）带起，固件 `armbian-firmware` 已含；**蓝牙不是**「固件到位就行」——它在 `&uart1` = `/dev/ttyS1`，设备树只有厂商 `bluetooth-platdata` 胶水节点、没有 `bluetooth` 子节点，且内核 `hci_uart` 没注册 Realtek 的 UART 协议（bluez `hciattach` 无 realtek 类型、`btrtl.ko` 只认 USB 的 `rtl8852cu`），所以没有工具就永远没有 `hci0`，GNOME 蓝牙开关点了只翻 rfkill 电源。出厂由 `post_family_tweaks__lz120_bluetooth` 部署 `userpatches/lz120-bt-attach/`（`rtk_hciattach` 二进制 —— **必须静态链接**：r27 出厂镜像上原先入库的是厂商外部预编译件，它按 Rockchip 构建机的新 glibc 链、要 `GLIBC_2.42`，而 noble 只有 2.39，结果是二进制根本 exec 不了，守护只能每轮报「attach 后 15s 内没等到 hci0」而看不出根因；重编命令与验真见 csc「本地追加 5」 + attach 脚本 + `lz120-bluetooth.service`）并 enable。attach 脚本是**常驻看门狗**而不是一次性动作，因为 patchram 下载到芯片 RAM、掉电即失效，而 UI 关开蓝牙 / `rfkill block` / suspend 回来走的都是 `bt_rfkill` 的断电重上电：之后 `hci0` 名字还挂着但芯片不回任何东西（`hciconfig hci0 up` → `Connection timed out (110)`、`power on` → `Failed`、`connect` → `br-connection-adapter-not-powered`），一次性 attach 既不会失败也不会重启进程，结果就是「开机能连、UI 关开一次之后永远连不上」。脚本按 `bt_default` 的 soft-block 边沿重 attach（用户正关着时一律不动，不抢开关），重 attach 成功后自己 `power on`（新注册的适配器 BlueZ 算未上电，而回连守护要等 `Powered: yes`）；开机第一步显式 `rfkill unblock`，因为 `bt_default` 出厂态就是 blocked，桌面版有人解、无头镜像没人解。脚本里 attach 前的 `rfkill block → 2s → unblock` 断电重上电同样是必需的，缺它整条 H5 握手超时（详见 csc「本地追加 5」）；源码留档 `userpatches/rtk-hciattach-src/`，不部署进镜像。**hci0 有了还不等于音箱会连上**：BlueZ 只对 HID 做 auto-connect，A2DP/HFP 必须有客户端主动 connect，所以本板 `build.env` 启用 `bluetooth-autoconnect`（`rk-bluetooth-autoconnect` 守护，20s 一轮补连 Paired 且音频类设备（授信不作默认门槛，`REQUIRE_TRUSTED=1` 可收紧））。板上端到端：冷启动 uptime 1 分钟内 attach → 上电 → `已自动回连 HUAWEI CM510`；UI 关开一次后 12s 内自愈并回连。CAN 侧另有 `post_family_tweaks__lz120_can_quiet`：`rk3568_can` 的 `rk3568_can_get_berr_counter` 是 netdev_dbg 且出厂内核默认给它开 dyndbg，can0/can1 即使 DOWN、总线空着，只要有人做 netlink 接口 dump 就每 ~8s 刷两行恒为 0 的计数；该模块没有 dyndbg 模块参数，只能加载后写 `dynamic_debug/control`，故走 modprobe `install` 钩子，接口与 CAN 功能都不动。**显示出厂默认双屏**：`BOOT_FDT_FILE` 保持厂商原值 `rockchip/rk3568-neardi-lz120-linux.dtb`（两只 HDMI 座都在）；单屏那份 `...-linux-hdmi1.dtb` 靠 `.csc` 的 `DTB_KEEP_EXTRA` 一起留在镜像里当兜底，两份切换都不用重烧。Tx2（DSI→LT8912）不是坏路，但桥没有 EDID 也没有 HPD，未打 `0004` 时 DRM 恒报 `DSI-1 connected 1920x1080`（驱动内部锁 720P，两边不一致），GNOME「显示器」里永远多一条点不动的幽灵屏 —— 解法是 `0004` 把插拔接进 detect/hotplug，**别在运行态关 DSI**（xrandr/GNOME 关会让 VOP2 软硬状态分叉、两屏全黑，2026-11-23 板上复现）。双屏那份 + `0004` 下：不接 Tx2 只有一条屏，接上自动多一条；要退回「内核根本不注册 Tx2」，`sudo sed -i 's\|^fdtfile=.*\|fdtfile=rockchip/rk3568-neardi-lz120-linux-hdmi1.dtb\|' /boot/armbianEnv.txt && sudo reboot`。**双屏那份下的主从**由 `post_family_tweaks__lz120_display_layout` 落盘（单屏那份或 Tx2 没接时，它按 `drm_status DSI-1` 自然早退）：开关文件 `/etc/default/lz120-display`（`LZ120_NATIVE_HDMI_PRIMARY=1`）+ `/usr/local/sbin/lz120-display-layout.sh`（GNOME 走 mutter `ApplyMonitorsConfig`、XFCE/X11 走 `xrandr`，都是「原生 HDMI 设 primary @(0,0)、LT8912 桥那路挪右侧扩展」并复核重放，因为会话起步时会被自己重排回出厂的重叠布局）+ autostart 与 lightdm `greeter-setup-script` 两个入口 |
| `neardi-lz200` | RK3576 | rk35xx | vendor / trixie | 自定义 defconfig/DTS 补丁 + `linux-neardi-lz200-rk3576.config`。RELEASE **必须** trixie（预编译 deb 钉死 trixie SONAME，如 `libplacebo349`；bookworm 的 libplacebo 5.229 编不出 mpv 0.41）。启用 `audio-friendly-names`：es8388 声卡起中文名并补装 `libcanberra-pulse`（桌面事件音后端） |
| `cm3588-nas` | RK3588 | rockchip-rk3588（vendor 时 `LINUXFAMILY=rk35xx`） | vendor / trixie | FriendlyElec CM3588 NAS，**无头服务端**。描述文件是上游副本（`main @ 19f1b229c686`，见文件头 provenance），本地只追加板级 hook：vendor 串口 `serialcon=ttyFIQ0`、journald 持久化、RTL8125B 网卡自检、风扇落地自检；另带一个 vendor 内核补丁 `userpatches/kernel/rk35xx-vendor-6.1/0001-cm3588-nas-enable-pwm-fan.patch`（FriendlyElec 的 DTS 把 `pwm-fan` 写成 `status = "disabled"`，裸镜像风扇口是死的：打开它，并把 `rockchip,temp-trips` 由 50..70 改 45..65 ℃，对齐社区方案；注意有 `temp-trips` 时档位走内核查表、**不生成** `cooling_device`，要跑社区守护进程就得删掉 `temp-trips`，二选一）。两个 2.5G 口 = **RTL8125B**（PCIe，非 RK3588 自带 GMAC），上游 udev 规则按 PCI 地址命名 `eth0`，`r8125`/`r8169` 通吃。rkmpp 栈在这块板是**硬件转码**用途（ffmpeg `*_rkmpp`），不是桌面播放；2026-11-26 起 `build.env` 不再列名 `rkmpp-mpv`（标准版=纯 armbian 构建），要转码栈请在板上跑 `common/extensions/rkmpp-mpv/rk35xx-rkmpp-mpv-build.sh`，或先修掉 resolute 上那处 apt 依赖死结（见「硬解栈组合」节）。`audio-friendly-names` 在无头模式下只装 `audio-switch`：**card0 是 hdmiin 纯采集卡（无 PCM）**，ALSA 默认落到它就没声，装机后 `sudo audio-switch hdmi`（或 `3.5` / `dp` / `hdmi1`）切一次，`audio-switch list` 看候选；出厂不预设默认出口。另启用 `rt5616-audio-route`：本板 3.5mm 接 RT5616（i2c7-001b），**出厂态 HPO 的两个输入源开关都不通**（`HPO MIX DAC1=off`、选了 HPVOL 那级但 `HPVOL Playback Switch=off`），所以声卡注册正常、`pw-play` 时 Sink 都进 running 了却完全没声；开机 oneshot 打开通路后左右声道正常（2026-11-25 在 103 板冷启动实测，服务开机 8 秒跑完；排障时注意 `HP Playback Switch` 空闲时读回 `off` 是 ACP 按端口上下电的正常行为，要看的两个 HPO 输入源冷启动后一直是 `on`） |
| `rock-5-itx` | RK3588 | rockchip-rk3588（vendor 时 `LINUXFAMILY=rk35xx`） | vendor / trixie | Radxa Rock 5 ITX，xfce + X11 硬解桌面（`build.env` 档位 `mid`；Build-All 批量版仍强制 `minimal`，见「维护约定」）。同样是上游副本 + 同款串口 hook + RTL8852BE 无线自检。无线 = **Radxa A8 模组 / RTL8852BE**：Wi-Fi 走 PCIe（`rtw88_8852be`）、蓝牙走 USB（`rtl_bt` 固件）→ 本板**没有 BT_UART**，不适用 am60/h96s 的 UART 蓝牙路子；`dtb-no-mac` / `ntp-boot-sync` / `bluetooth-autoconnect` / `audio-friendly-names` 全开 |

每个板卡目录结构（U24 构建机同构）：

```
boards/<board>/
├── build.env              # BOARD/BRANCH/RELEASE/BUILD_DESKTOP/BUILD_MINIMAL/ENABLE_EXTENSIONS 默认值
├── config/boards/*.csc    # 板卡配置（同步到 build/config/boards/）
├── patch/                 # in-tree 内核补丁（仅 aio-3288c rockchip-6.18 需要）
├── userpatches/           # U-Boot / kernel / overlay / extensions / customize-image.sh
└── reference/             # 参考源文件（不参与构建同步）

common/extensions/
├── rkmpp-mpv.sh           # 公共扩展：mpv 那半边 —— 自编译 RKMPP + mpv 硬解 + 全局非 Wayland (X11)
├── chromium-rkmpp.sh      # 公共扩展：网页那半边 —— 出厂即 chromium +rkmpp（PPA + pin1002）
│                          # （两者互不排斥，可同开 = 一块板两件事都要，详见「硬解栈组合」专节）
├── rk35xx-chinese-desktop.sh          # 公共扩展：RK35xx 中文桌面通用设置
│   └── chinese-desktop/               #   （用户/locale/时区/字体/输入法/Chromium/DTB 过滤,
│       └── rk35xx-chinese-desktop.sh  #    ENABLE_EXTENSIONS=rk35xx-chinese-desktop）
├── default-user.sh        # 公共扩展：构建期建默认用户 + 可选 DM 自动登录
│                          # （CI 用 userpatches/.default-user.env 文件传凭据，见下）
├── desktop-dm.sh          # 公共扩展：补 display-manager.service（chroot 里 gdm 缺这个 Alias
│                          #   → 烧卡停在文字控制台，187 实测；幂等，非桌面镜像自动跳过）
├── bluetooth-autoconnect.sh # 开机自动回连 A2DP/HFP 蓝牙音频（BlueZ 默认不主动连，188 板冷启动实测）；回连后自动把默认 sink 钉回音箱 + 随装 WirePlumber A2DP 钉档 conf（禁 HFP 自动切换）与蓝牙软件音量 conf（关 hw-volume 记账，音量滑块才有听感）（h96-m9 CM510 实测，2026-12-29）
├── ntp-boot-sync.sh       # 开机强制 NTP 校时（无 RTC 电池的板子上电时间归零，渐进同步不够）
├── cn-timezone.sh         # 出厂中国时区（默认 Asia/Shanghai，可用 CN_TZ 覆盖；不挑板/不挑桌面/
                           #   不限 vendor 内核，补上中文桌面扩展够不着的无头与 minimal 镜像）
├── audio-friendly-names.sh # 声卡友好命名：桌面镜像开机生成 udev + WirePlumber 规则（并补装 libcanberra-pulse，否则设置里的扬声器测试静默没声；HDMI-0/HDMI-1/
│                          #   DP/耳机 不再全叫 "Built-in Audio"；udev 的 SOUND_DESCRIPTION 只有
│                          #   PulseAudio 读，PipeWire 必须走 WirePlumber，且 0.4 Lua / 0.5 SPA-JSON
│                          #   两套语法不通用）；无桌面镜像改装 /usr/local/bin/audio-switch 切 ALSA 出口
│                          #   （顺带 best-effort 补装 alsa-utils，`aplay`/`amixer` 才在）。
│                          #   家族闸门按档分：桌面向仍限 rk35xx|rockchip-rk3588（命名表是按这些板 DTS
│                          #   整理的），无桌面向不限家族 —— audio-switch 是运行期探测 `/sys/class/sound`
│                          #   卡 id，跟板子无关，所以 RK3288 的 aio-3288c 出 server 也能用
├── usb-automount.sh       # 公共扩展：U 盘 / 移动硬盘插入自动挂载（无桌面镜像用）。udev add/remove
│                          #   规则 + /usr/local/bin/usb-automount 挂载助手 + 开机补挂 service；
│                          #   挂载点 /mnt/usb[-卷标]，日志 /var/log/usb-automount.log（见「板上运维」）
├── rt5616-audio-route.sh  # RT5616 耳机通路初始化（开机 oneshot，按卡名探测卡号）：这颗 codec
│                          #   复位后 HPO 的输入源开关全断 —— 声卡在、播放不报错、Sink 都进 running
│                          #   了，3.5mm 依旧完全无声（2026-11-25 cm3588-nas 冷启动实测，打开后左右正常）
├── dtb-no-mac/            # 构建时去除 DTB 里写死的 MAC，让厂商内核从 efuse/cpuid 派生每板唯一 MAC
│   └── rk-dtb-no-mac.sh   #   （量产克隆卡同一 MAC 互相冲撞的根因）
└── _archive/
    └── mesa-vpu.sh.obsolete           # 归档：上游 armbian/build 已于 2026-05-09 删除该扩展
                                       # （职责迁至 armbian-configng），本仓不再引用

docs/
├── Debian_X11_RKMPP_MPV_Guide.md   # RKMPP+mpv 完整原理/手册（扩展的上游参考）
└── cm3588-nas-hdmi-audio-guide.md  # CM3588 NAS Kit HDMI/音频完整指南（物理座↔连接器↔8K 映射、排查法、profile 固化配置）

scripts/
├── sync-board-to-build.sh          # 只把选中板卡的 config/patch/userpatches + common/extensions 投放进 build 树
│                          #   第 3 个参数 profile：full（默认，全量定制）| official（官方档：
│                          #   只投 config/ + patch/ + userpatches/{kernel,u-boot}/ + 四个白名单扩展，
│                          #   即中国化两件套 + 非桌面两件套；启用哪几条仍由 ENABLE_EXTENSIONS 决定）
├── check-build-args.sh             # 五条 CI 入口共用的参数守卫，三种模式：
│                          #   keys <目录名>  build.env 必备键自检（只 grep 不 source，
│                          #                  免得在 set -u 下只剩「BRANCH: unbound variable」）
│                          #   arch --tree --board  解析本板 ARCH（家族主文件没有就顺着
│                          #                        source 的 include/*.inc 再读，rk35xx/rockchip-rk3588 即如此）
│                          #   args --tree --board --branch --release
│                          #                  BRANCH ∈ KERNEL_TARGET、RELEASE 目录存在、
│                          #                  architectures 覆盖本板架构；support=eos 只提醒
└── fetch-prebuilt-rkmpp.sh         # 按【最终 RELEASE】选 rkmpp-stack 预编译 tag 拉到 build 树（四个 workflow 共用）
```

## 在线编译（GitHub Actions）

Actions 页面八个入口：

1. **Build Armbian Image (单板)** — 下拉式参数（参照 ophub/amlogic-s9xxx-armbian 的交互），跑完在 Artifacts 下载 `*.img.xz`（保留 90 天）。
2. **Build All Boards (矩阵)** — 全部已登记板卡并行矩阵构建（名单是 `build-all.yml` 里的 `ALL_LIST`，与 `boards/` 目录一一对应），可用 `boards` 输入筛选（如 `h96s,am60-sa12`）。该输入是自由文本，因此 matrix job 会拆逗号、去空格后**比对板卡白名单**：出现未知板卡名直接失败，不会带着它去拼 `boards/<x>/build.env` 路径。
3. **Build Armbian Image (X11 定制版)** / 4. **(Wayland 定制版)** — 固定策略的开箱即用路线，详见下一节「定制版工作流」。
5. **Build Armbian Official (最小定制)** — 官方档：只加中国时区 + 开机校时 + 中国源，其余按官方默认；非桌面向默认再带 USB 自动挂载 + `audio-switch`（`non_desktop_tools` 可关）；h96s 另有「板载硬件使能例外」——上游扩展 `radxa-aic8800` 补 WiFi 驱动 + 蓝牙自启两件套进镜像，详见「定制版工作流」表末行与其下的 🏛️ 说明。
6. **Build Kernel .deb (板卡 / 内核分支可选)** — 只编内核出 `.deb`，不做 rootfs、不出镜像（上游 `compile.sh kernel` 走 artifact 捷径）。板卡按 `boards` 输入筛选（白名单同 `build-all`），内核分支可选 `auto`（用各板 build.env 的 `BRANCH`）/ `vendor` / `edge` / `current`，另有 `dtb-only` 模式只重编 dtbs 出 `linux-dtb` 包。产物走 Artifacts，`publish_release` 可发 Release，板子上 `dpkg -i linux-image-*.deb linux-dtb-*.deb` 即可升内核、免重刷镜像。
7. **Build u-boot .deb (板卡可选)** — 只编 u-boot 出 `linux-u-boot-<BOARD>-<BRANCH>` 的 `.deb`（上游 `compile.sh uboot`，含 ATF/crust 依赖链），改 `userpatches/u-boot` 补丁或 BOOTCONFIG 后不必跑整条镜像线。BRANCH 固定取 build.env（进包名，与镜像一致）；RELEASE 不参与 uboot artifact 的版本哈希。板端升级：普通 `dpkg -i` 只铺文件不动引导，真正写启动区要 `FORCE_UBOOT_UPDATE=yes dpkg -i --reinstall`（postinst 门控），Release Notes 里带备份与变砖警告。
8. **Build rkmpp-stack prebuilt deb (出预编译包)** — 给某个发行版编一枚 `rkmpp-stack_<mpv>_arm64.deb`（`base_image` 输入选目标发行版容器，如 `ubuntu:resolute`），在 **ubuntu-24.04-arm 原生 arm64 runner** 上跑 `rk35xx-rkmpp-mpv-build.sh build` + `mkdeb-rkmpp-stack.sh`，免 qemu。核验只信 deb 本身：解包读 `build-info`，`ARCH`/`DISTRO_CODENAME` 与目标不符即拒发。发布 tag `rkmpp-stack-v<mpv>-<codename>-arm64`，与 `fetch-prebuilt-rkmpp.sh` 的映射命名一致。

单板手动触发的参数一览（全部为下拉，选 `default` 即回落该板 `build.env`）：

| 输入 | 取值 | 映射到 armbian |
|---|---|---|
| `board` | 见上文板卡清单 | `BOARD` |
| `edition` | `default` / `desktop` / `server` / `minimal` | `BUILD_DESKTOP` + `BUILD_MINIMAL` |
| `desktop_environment` | `default` / `gnome` / `xfce` / `kde-plasma` / `cinnamon` / `mate` / `lxqt` / `i3-wm` / `budgie` | `DESKTOP_ENVIRONMENT` |
| `desktop_tier` | `default` / `minimal` / `mid` / `full` | `DESKTOP_TIER` |
| `kernel_branch` | `default` / `vendor` / `current` / `edge` / `legacy` | `BRANCH` |
| `kernel_version` | 如 `6.1.172`（留空=跟随分支最新） | `KERNELBRANCH=tag:v<x.y.z>` |
| `release` | `default` / `noble` / `bookworm` / `trixie` / `jammy` / `resolute` / `forky` | `RELEASE` |
| `compress` | `xz` / `7z` / `none` | `COMPRESS_OUTPUTIMAGE` |
| `build_ref` | 默认 `main` | armbian/build 的 git 引用 |

组装后的参数串会在运行日志的「构建摘要」步骤里打印，便于核对。**架构守卫**会在构建前拦掉不可能的搭配（如 armhf 板选 `gnome`），直接给出可选清单而不是等到装包阶段才失败。

免费 runner 单次构建约 1.5–3 小时（限 6 小时）；构建前自动清理 runner 磁盘腾出 ~50GB。构建统一带 `DOWNLOAD_MIRROR=china`（国内镜像源，上游会据此把 Debian 指向清华 `mirrors.tuna.tsinghua.edu.cn/debian`、Ubuntu 非 amd64 指向 `…/ubuntu-ports`）——**2026-11-29 起才是真的**：此前这句话只写在文档里，四个 workflow 的 `compile.sh` 调用块一个都没传这个参数，全部补齐（`build-image.yml` / `build-wayland.yml` / `build-x11.yml` / `build-all.yml`；后续的 `build-kernel.yml` / `build-uboot.yml` 亦带）。

### 镜像发布（GitHub Releases）

构建成功后自动把镜像发布到 [Releases](../../releases) 页（类似 ophub/amlogic-s9xxx-armbian），**长期可下载，不随 Artifacts 过期**：

- 单板 / 矩阵 workflow 均有 `publish_release` 开关（默认开）
- tag 规则：`<board>-<yyyymmdd>-r<run>`（如 `h96s-20261023-r11`）；**每次构建独立 Release，所有版本镜像全部保留**，仅同 run 号 rerun 时覆盖自身资产
- 附件：`*.img.xz` + `.sha` 校验 + 构建参数/烧写命令写在 Release Notes
- ⚠️ GitHub Release **单文件上限 2GiB**；超限文件（如 compress=none 的 6GB 裸 img）自动跳过、仅留 Artifacts
- Actions Artifacts 并行保留 **90 天**，作为大文件/失败日志的兜底；长期历史版本一律走 Releases

> 🔴 **`build_ref` 必须用 `main`**（默认值已是 `main`）。armbian/build 的 `master` 是**旧分支**（老 CLI + 交互向导，CI 无 TTY 会直接退 255）；主线在 `main`。

> ⚠️ **aio-3288c 注意**：其内核补丁按 `rockchip-6.18` 目录组织，要求 armbian/build 的 edge 内核仍为 6.18.x。若上游 edge 已升级（如 6.19+），请在 `build_ref` 输入中固定一个 6.18 时代的 build 引用（tag/commit）。

### 定制版工作流（X11 / Wayland）

在标准版之外另有两条**开箱即用**的定制流程，与标准版并存、互不影响：

| Workflow | 文件 | 固定策略 | 典型用法 |
|---|---|---|---|
| Build Armbian Image (单板) | `build-image.yml` | 全部可调（标准版）；2026-11-29 起同样提供 `user_name`/`user_password`/`root_password`/`user_groups`/`sudo_nopasswd`/`desktop_autologin` 六项，并自动追加 `cn-timezone` + `ntp-boot-sync`（`default-user` 按凭据非空追加）；**选 `server` / `minimal` 时再追加 `usb-automount` + `audio-friendly-names`**（U 盘自动挂载 + `audio-switch` 命令行切音频出口，见「板上运维」）；**不带播放器硬解栈**，出的是纯 armbian 镜像 | 通用构建、server/NAS 镜像 |
| Build All Boards (矩阵) | `build-all.yml` | 各板 `build.env`；桌面向一律 `DESKTOP_TIER=minimal`（6h 预算下省装包时间）并自动追加 `desktop-dm`；无头向同样追加 `cn-timezone` + `ntp-boot-sync`，并按各板 `build.env` 的 `BUILD_DESKTOP` 再补 `usb-automount`（`audio-friendly-names` 多数 rk35xx 板已在 build.env 列名，`add_ext` 会去重） | 批量出图 |
| **Build Armbian Image (X11 定制版)** | `build-x11.yml` | 桌面强制 X11（xfce/cinnamon/mate/lxqt/i3-wm）+ `rkmpp-mpv`（mpv/ffmpeg-rockchip 零拷贝，默认会话模式）+ `chromium-rkmpp` + gdm3 `WaylandEnable=false` | neardi-lz200 / trixie 这类已验证的 X11 硬解板 |
| **Build Armbian Image (Wayland 定制版)** | `build-wayland.yml` | 桌面强制 Wayland（gnome/kde-plasma/budgie）+ `chromium-rkmpp`（rockchip-multimedia PPA + pin1002，出厂即 +rkmpp 版）+ gdm3 `WaylandEnable=true`；**同时启用 `rkmpp-mpv`**，但经 `.rkmpp-mpv.env` 声明 `RKMPP_MPV_SESSION=wayland`，扩展据此不写 `WaylandEnable=false` | h96s / noble 这类 Wayland 板 |
| **Build Kernel .deb** | `build-kernel.yml` | 只编内核（`compile.sh kernel` / `kernel-dtb`，artifact 捷径不进 rootfs），产 `linux-image` / `linux-dtb` / `linux-libc-dev` deb 落 `output/debs`。板卡白名单筛选逻辑与 build-all 逐字一致；`kernel_branch=auto` 取各板 `build.env` 的 `BRANCH`，强填不在该板 `KERNEL_TARGET` 里的分支会被 `check-build-args.sh` 中文报错拦下。缓存键只哈希内核相关输入（`userpatches/kernel/**` + `config/**` + `build.env`，不含 u-boot），前缀独立 `armbian-kernel-*` 不与 build-all 互顶。**不产 linux-headers 属正常**：需要家族置 `KERNEL_HAS_WORKING_HEADERS=yes`，rk35xx / rockchip-rk3588 / rockchip64 / rockchip 都没写 | 板上直接 `dpkg -i` 升内核；验证内核补丁 / defconfig 改动 |
| **Build u-boot .deb** | `build-uboot.yml` | 只编 u-boot（`compile.sh uboot`，artifact 输入仅 BOARD/BRANCH/BOOT*，不含 RELEASE），产 `linux-u-boot-<BOARD>-<BRANCH>` deb。板卡白名单筛选同 build-all；BRANCH 固定取 build.env（进包名）；缓存键哈希 `userpatches/u-boot/**` + `config/**` + `build.env`（不含内核补丁），上游版本哈希本身已含补丁目录与 git SHA。核验强制见着 `linux-u-boot` 包 | 改 u-boot 补丁 / BOOTCONFIG / ATF 后板上单独重刷引导 |
| **Build Armbian Official (最小定制)** | `build-official.yml` | 只做三件事：中国时区 + 每次开机强制 NTP 校时 + `DOWNLOAD_MIRROR=china`。选**系统类型（桌面 / 非桌面）**，其余全按官方默认：BRANCH/RELEASE 选 `default` 时由工作流解析成具体值再传（`default` 内核 = 板卡 `KERNEL_TARGET` 首项，`default` 发行版 = `trixie`；上游在 CI 里**没有**留空回落，空值会去弹交互菜单而直接 `exit 43`）、不建用户、不设口令、不配自动登录、不注入 overlay / `customize-image.sh` / 板级扩展 / 中文桌面 / 播放器硬解栈 / DTB 过滤，也**不读 `build.env`**。非桌面向默认多带 `usb-automount` + `audio-friendly-names` 两条**可用性**扩展（`non_desktop_tools` 开关，关掉后只剩中国化三件套，存储/音频全部交给官方默认行为）。唯一例外是 h96s 的**板载硬件使能**：上游扩展 `radxa-aic8800`（DKMS 补 AIC8800D80 WiFi 驱动）+ overlay 里的蓝牙自启两件套照常进镜像，否则官方档出不了能用的 WiFi/蓝牙 | 与官方下载站对表、排查「是不是我们的定制惹的」时的对照组 |

> 🏛️ **官方档（`build-official.yml`）的两点说明**：
> ① 它**仍然同步板级硬件定义**（`config/` + `patch/` + `userpatches/kernel/` + `userpatches/u-boot/`）——
> 这几样不是软件定制，而是这块板在构建树里存在且能启动的前提：am60-sa12 / h96s / neardi-lz120 / neardi-lz200
> 的 dtb 就是我们补丁加进去的，不带上刷进去直接黑屏。跳过哪些软件定制，同步脚本会逐条打印，
> workflow 里还有一步「核对注入范围」硬保证扩展树里只有中国化两件套 + 非桌面两件套共 4 个文件
> （`cn-timezone.sh` / `ntp-boot-sync.sh` / `usb-automount.sh` / `audio-friendly-names.sh`），
> 实际启用哪几条由 `ENABLE_EXTENSIONS` 决定（**未启用的扩展文件是惰性的**：框架只 source 进命名空间，
> hook 不会被 call，也不进镜像 —— 与另外四条入口「整棵 `common/extensions/` 拷进树」同一套语义），
> 且没有 overlay/customize-image.sh —— 唯一放行的是 h96s 的蓝牙两件套
> （`userpatches/h96-m9-configure/etc/systemd/system/h96-m9-bluetooth.service` +
> `usr/local/bin/h96-m9-bluetooth.sh`，sync official 白名单精确核对；WiFi 驱动本体
> 靠上游扩展 `radxa-aic8800`，由 args 步骤按板卡追加进 `ENABLE_EXTENSIONS`）。
> ② 因为不建用户也不设口令，**首启是官方 armbian 设置向导**（root 空口令进向导建用户），与官方镜像一致；
> 要口令/自动登录请走标准版。Release tag 带 `-official-` 段，避免与同板同日的标准版互相覆盖。

> 🀄 **中文环境默认开启**：两个定制版的 `chinese` 都是 `default: true`，且**对所有发行版生效**
> （jammy/noble 走 `language-pack-*`，trixie/bookworm 走 `locales-all` + 包自带翻译；逐包安装，
> 单包缺失不拖垮整条 apt 事务），并写 AccountsService `Language=zh_CN.UTF-8`
> （GNOME/GDM 只认这个，不认 `/etc/default/locale` —— 187 实测「系统中文、桌面英文」的根因）。
> 要纯英文镜像时把 `chinese` 取消勾选即可。

三个 workflow（标准版 + 两个定制版）都提供**默认用户设置**（2026-11-29 起标准版补齐；由公共扩展 `common/extensions/default-user.sh` 在构建期 chroot 内落盘，不依赖首启 rc.local 时序）：

| 输入 | 默认 | 说明 |
|---|---|---|
| `user_name` | `xiaobao` | 小写字母/数字/`_`/`-`，≤32；留空=不创建默认用户（**只填 `root_password` 时仍会改 root 口令**） |
| `user_password` | `123456` | 仅 `A-Za-z0-9 . _ + # = : @ % -`，4~64 位（含空格/引号的密码会污染 `compile.sh` 参数，CI 直接拒绝） |
| `root_password` | `123456789` | 留空=不改 root 密码；可**单独**填写（用户名留空即「只设 root 口令」） |
| `user_groups` | `sudo,adm,audio,video,plugdev,netdev,render,input,dialout,cdrom` | rootfs 里不存在的组自动跳过 |
| `sudo_nopasswd` | `true` | 写入 `/etc/sudoers.d/90-<user>`（`visudo -cf` 校验失败会自动删除） |
| `desktop_autologin` | `true` | lightdm / gdm3 / sddm 均支持；烧卡开机直接进桌面。⚠️ gdm3 + Wayland 落的是 `TimedLoginEnable/TimedLogin/TimedLoginDelay=0`（不是 `AutomaticLogin*`）：后者下 GDM 会把 tty1 的原 display 改跑 greeter 且永不回收，两个合成器共占 card0 → gnome-shell 刷 `Page flip failed`（207 板 lz120 实锤，见 `default-user.sh` gdm3 分支注释）。标准版选 server/minimal 档位时该项**自动失效**（扩展见 `BUILD_DESKTOP!=yes` 就跳过，不会配出一个没有 DM 却开着自动登录的镜像） |

> 🏠 **`INCLUDE_HOME_DIR=yes`**：`default-user` 在 chroot 里 `useradd -m` 建的家目录会被框架的
> `create_image_from_sdcard_rootfs` 用 `--exclude="/home/*"` 丢掉（`lib/functions/image/rootfs-to-image.sh:38`），
> 镜像里只剩空 `/home`——用户能登录但 `$HOME` 不存在（profile-sync-daemon、AccountsService 语言保存全失败，187 实测）。
> 两个桌面定制版无条件带这个参数（它们总是建用户）；标准版按「是否真的启用了 `default-user`」条件带。

> 👤 **三种组合都有明确语义，没有「填了却没生效」**（2026-11 收口）：
> 两者都留空 → 扩展零副作用，CI 连 `.default-user.env` 都不写（写了也没人读）；
> 只填 `root_password` → 仅 `chpasswd root`，**不建用户、不配自动登录、不清 `/root/.not_logged_in_yet`**
> （首启向导照常跑，因为镜像里确实还没有普通用户）；填了 `user_name` → 完整走建用户 + 组 + sudo + 家目录兜底。
> CI 的 `default-user` 扩展启用门与凭据文件的写入门用的是同一个条件（用户名**或** root 口令非空），
> 不会出现「文件写了但扩展没启用」。

> ❓ **「为什么我的镜像首次开机没有 Armbian 设置向导？」**（2026-11-26 的 cm3588-nas #43 就是这个现象）
> 向导的开关是镜像里的 `/root/.not_logged_in_yet` / `/var/lib/armbian/firstrun` 两个标记文件，谁建用户谁删它：
> ① 启用 `rk35xx-chinese-desktop` 时，它的执行器 `rk_cn_setup_user()` 会**主动删掉这两个标记**
> （注释原话「避免与我们的首启脚本抢用户创建」），代之以 `/usr/local/sbin/armbian-firstboot-user.sh` +
> `rc-local.service` 静默建用户 → 向导不会出现，首启直接进（中文）桌面，用户名默认 `xiaobao`；
> ② 启用 `default-user` 时在**构建期** chroot 内就把用户建好并清标记 → 同样没有向导；
> ③ 两者都没启用（标准版 #43 当时正是：既没有用户输入项、也没有口令文件通道）→ 镜像里 0 个普通用户、
> root 无口令，向导**本该**跑，但无头/串口场景看不见它，表现就是「出厂既没口令也没向导」。
> 现在 ③ 这条已经被补上（标准版有用户表单了），要拿回官方向导只剩「六项凭据全部留空」这一种走法。
> 注：`Build-All` / `Build-Image` 两个 workflow **没有任何用户凭据输入**，默认用户只在这两个定制版（或本地板卡 config）里生效。

落地痕迹（镜像内，**不含密码**）：`/etc/default-user.conf`（用户/组/免密/自动登录开关）、`/etc/default-user.autologin`（实际 DM 与会话名）、`/etc/desktop-dm.conf`（DM/unit/是否自愈过）。

> 🔐 **凭据怎么进构建（2026-11-02 更正）**：`compile.sh` 以非 root 启动时会
> `exec sudo --preserve-env <白名单> bash compile.sh ...` 重启自己（`lib/functions/cli/utils-cli.sh:355`），
> 白名单只含 `ARMBIAN_ORIGINAL_BUILD_UUID` / `ARMBIAN_HIDE_REPEAT_PARAMS` / `ARMBIAN_CLI_RELAUNCH_ENVS`
> —— **普通环境变量一律被 sudo 丢弃**。所以 CI 里 `env: DEFAULT_USER_NAME=...` 到扩展手上是空的，
> 扩展静默跳过 → 镜像零个普通用户（187 的「不进桌面」缺陷 B）。
> 现改为文件通道：args step 先校验 → 写 `armbian-build/userpatches/.default-user.env`（0600，不进命令行）→
> 扩展 source 一次后立刻删除 → 编译 step 后 `always()` 再兜底清理。密码既不进日志、也不留在构建目录。
> 本地构建仍可直接用环境变量 / 板卡 config，两者兼容。
>
> 由此推出两条纪律（2026-11 收口）：**① 编译 step 的 `env:` 里不再出现任何口令**——env 通道既然被
> sudo 白名单丢弃，留着它只有坏处：`SHARE_LOG=yes` 的构建日志与失败 artifact 不受 GitHub 掩码保护，
> 多一份 env 就多一份明文（非敏感的 `DEFAULT_USER_NAME` / 组 / 自动登录开关仍走 env，扩展另有文件通道）。
> **② 掩码步骤不许静默失效**：`add-mask` 那步若读不到 event JSON 或缺 `jq`，现在会打
> `::warning::` 而不是 `exit 0` 装作做过。扩展侧的输入校验同样补齐了 `DEFAULT_USER_SHELL`
> （它和别的变量一样被单引号拼进 chroot 命令行，一个 `'` 就能逃出引号在 chroot 里以 root 执行命令）。

> 🖥️ **display-manager 自愈（缺陷 A）**：chroot 里装 gdm3 时，`deb-systemd-helper` 只建 `.wants`，
> **不建** `/etc/systemd/system/display-manager.service` 这个 Alias（正常由 `systemctl enable` 在真机上创建）。
> 结果 `graphical.target → Wants=display-manager.service → 缺失`，开机会停在文字控制台；XFCE/lightdm 自带该链接，所以只有 GNOME/gdm 路线暴露。
> `common/extensions/desktop-dm.sh` 在定制链最后补这一环（`systemctl --root` 优先、手工链接兜底、幂等）。
> 两个定制版 workflow 显式启用；**Build All Boards (矩阵) 只要 `BUILD_DESKTOP=yes` 就自动追加它**——
> 同一块板卡换个 workflow 出图，不该在「能不能进桌面」上表现不一致（扩展幂等，lightdm 路线零副作用）。

> ⚠️ **Wayland 定制版的硬解前提**：`chromium-rkmpp` 用的 PPA 只发布 `jammy` / `noble`。选 `trixie` / `bookworm` 时该扩展会自动跳过（镜像无网页硬解），预检步骤默认**直接拦下**；确实只要桌面不要硬解时才勾 `allow_no_hwdec`（默认已开）。

> 📦 **预编译 rkmpp-stack deb**：由 `scripts/fetch-prebuilt-rkmpp.sh <RELEASE>` 统一拉取，
> **四个 workflow 都在 args 步骤解析出最终 `RELEASE` 之后调用**（原先无条件先下 noble 包的写法等于没下：
> 扩展读包内 `/usr/local/share/rkmpp-stack/build-info` 的 `DISTRO_CODENAME` 与本次 `RELEASE` 比对，
> 发行版或架构不匹配就把包丢弃、回退 chroot 源码编译，6h 超时风险原封不动回来）。
> 现有 tag 三条链：`noble → rkmpp-stack-v0.41.0-noble-arm64`、
> `trixie → rkmpp-stack-v0.41.0-2`（`-1` 从未发布，列出仅为兼容）、
> `resolute → rkmpp-stack-v0.41.0-resolute-arm64`（由「Build rkmpp-stack prebuilt deb」入口
> 在 arm64 runner + 目标发行版容器里产出；tag 未发布前该脚本找不到就自动回退源码编译）；
> `bookworm` / `jammy` / `forky`
> 没有预编译包 → 脚本直接 notice 返回 0，扩展走源码编译。脚本**任何失败都只告警、不返回非零**，
> 构建不会在下载环节中断。


## 硬解栈组合：rkmpp-mpv + chromium-rkmpp（互不排斥）

两块扩展解决两件不同的事，**可以同时启用，也可以单独启用**：

| 扩展 | 负责 | 生效条件 | 不生效时 |
|---|---|---|---|
| `rkmpp-mpv` | 本地播放：自编译 MPP+RGA+ffmpeg-rockchip+mpv 0.41（drm_prime 零拷贝）+ 会话基线（默认强制 X11）+ CMA 兜底 | vendor 内核 + rk35xx/rk3588 + 非 minimal + **非 jammy**（libplacebo 4.x 编不出 mpv 0.41） | 本地播放走发行版 mpv（软解） |
| `chromium-rkmpp` | 网页视频：PPA 的 chromium `+rkmpp`（noble=132 / jammy=126）+ pin1002 + `libv4l-rkmpp` + `/dev/video-dec0` | vendor 内核 + 桌面镜像 + arm64/armhf + **jammy 或 noble** | 网页视频走 `FFmpegVideoDecoder`（软解） |

**两条硬解链互不干扰**：`chromium-rkmpp` 只碰 apt 源与 chromium，不做整机 `dist-upgrade`，因此不会动 mpv 依赖的 `libplacebo/libass/libdav1d`。曾经存在的「二选一 / 双栈开关」机制已整体废弃 —— 那是为了绕开老 `mesa-vpu` 的整机降级动作。

**谁能拿到 `rkmpp-mpv`（2026-11-26 起）**：只有两个桌面定制版 workflow —— `build-x11.yml:405` 与 `build-wayland.yml:418` 各自**无条件** `add_ext rkmpp-mpv`。所有板卡的 `build.env` 一律不再列名它，所以**标准版（`build-image.yml`）与批量版（`build-all.yml`）出的是纯 armbian 镜像，不带播放器硬解栈**。直接诱因是 run 45739315796（cm3588-nas / resolute / server）：无头 NAS 上没有 mpv 可放却照编整套栈，卡在依赖安装第一步的 apt 死结 —— `libdrm-dev` 对 `libdrm2` 是精确等号依赖（`= 2.4.131-1`），chroot 里已装的 `libdrm2` 版本与之不符，命令又没带 `--allow-downgrades` → 判无解、整个镜像构建中止。要在这类无头板上做硬件转码，正路是修依赖安装（失败时带 `--allow-downgrades` 重试 + 放开 `-qq` 取证），不是把 build.env 那条塞回来。

组合矩阵（`X11 定制版` 与 `Wayland 定制版` **都启用两个扩展**；差别只在 `RKMPP_MPV_SESSION`：Wayland 版经 `userpatches/.rkmpp-mpv.env` 传 `wayland`，扩展因此**不写** `WaylandEnable=false`，同一份带 x11/wayland 双后端的 mpv 二进制在 Wayland 下照常走 rkmpp 硬解）：

| 发行版 | mpv 本地硬解 | 网页硬解 |
|---|---|---|
| `noble` | ✅ rkmpp-mpv | ✅ chromium 132+rkmpp |
| `trixie` | ✅ rkmpp-mpv | ❌ Debian 侧 chromium 无 V4L2 VDA patch（死路） |
| `jammy` | ❌ libplacebo 4.x | ✅ chromium 126+rkmpp |
| `bookworm` | ❌ libplacebo 5.229 | ❌ |
| `resolute` | ⚠️ 在 `SUPPORTED_DISTROS` 里（meson 用系统版），但**没出过预编译包** → chroot 源码编译（6h 预算紧）；libplacebo 够不够 6.338.2 由 `rkmpp-mpv.sh` 构建期实测，不足则跳过并告警 | ❌ PPA 只发 jammy/noble，`chromium-rkmpp` 自动跳过 |
| `forky` | ⚠️ Debian 14（上游 CSC）；**不在** `SUPPORTED_DISTROS` 里 —— 构建脚本只告警并按通用 Debian 路径继续编 mpp+rga+ffmpeg+mpv，未经该发行版实测；同样没有预编译包 | ❌ PPA 无 forky |

> ⚠️ **jammy 的现状**：上游 armbian/build 的 RELEASE 选择器已经不再列 jammy（`main-config.sh` 里也只认 `noble|resolute` 为 Ubuntu），本仓三个 workflow 仍保留这一项，唯一理由是 `chromium-rkmpp` 的 PPA 还发 jammy=126 的 `+rkmpp` chromium。哪天上游彻底不收，这个选项就会在 rootfs 阶段失败，届时摘掉即可。

可覆盖变量：

| 变量 | 作用 |
|---|---|
| `CHROMIUM_RKMPP=no` | 关掉网页硬解扩展（`trixie`/`bookworm` 本来就会自动跳过） |
| `RKMPP_MPV_SKIP_BUILD=yes` | 跳过自编译，只做 CMA/X11 兜底（软解基线排查） |
| `RKMPP_MPV_PREBUILT=no` | 不用预编译 deb，强制源码编译 |

> 📌 **为什么不再用上游的 mesa-vpu**：armbian/build 的 `extensions/mesa-vpu.sh` 已于 **2026-05-09 整文件删除**（commit `27c668343`，理由 "fully covered by armbian-config"），mesa 运行时 / `panthor-gpu` overlay / PPA 基础多媒体包在设计上改由 armbian-configng 的 `module_desktops` 接管。但两点让它不能直接依赖：① 删除提交自己写明 configng **不做**装机期的 `apt-get dist-upgrade --allow-downgrades`，**出厂镜像仍是 `apt.armbian.com` 的软解 chromium**，要等用户首次 `apt upgrade` 才换；② 本仓实测 `./compile.sh build` 里 configng 路径**并未运行**（实证见 `boards/h96s/config/boards/h96-m9.csc` 顶部第 2 条）。所以 `chromium-rkmpp.sh` 自己幂等补装 PPA/pin/`libv4l-rkmpp`/`rockchip-multimedia-config`，只补这个缺口；`panthor-gpu` overlay 默认不加（X11/panfrost 基线已验证，加 overlay 需 panthor-capable mesa，见扩展头注释）。旧的 293 行拷贝已归档到 `common/extensions/_archive/mesa-vpu.sh.obsolete`。

> ⚠️ `userpatches/extensions/*.sh` **不会**被自动加载：必须在 `build.env` / preset / 命令行里用 `ENABLE_EXTENSIONS=<名字>` 显式启用（`chromium-rkmpp`、`rkmpp-mpv` 皆然），且钩子函数必须是 `<hook>__<impl>` 双下划线形式（单写 `function <hook>()` 不会被调用）。`aio-3288c` 的 `wk2xxx-aio3288c` 曾因此完全失效（`CONFIG_SPI_WK2XXX` 从未被置 y → 板上没有任何 `ttyWK*`）。

## 公共扩展：rkmpp-mpv（RKMPP 硬解 + 全局非 Wayland）

所有 **vendor 内核**的 RK3566/RK3568/RK3576/RK3588 板卡默认启用（`ENABLE_EXTENSIONS` 里与 `chromium-rkmpp` 逗号连用；各自按发行版自动判定是否真正执行）。完整原理见 `docs/Debian_X11_RKMPP_MPV_Guide.md`。扩展按场景**自动选路**：

**路径一：jammy（不自编译，网页硬解由 chromium-rkmpp 提供）**

jammy 自带 libplacebo 4.x < 6.338.2，`rkmpp-mpv` 会直接跳过（否则构建脚本会 `exit 1` 中止镜像）。该发行版上：网页硬解走 `chromium-rkmpp`（PPA chromium 126+rkmpp），本地播放只能用发行版 mpv（软解）。PPA 里虽有 `mpv 0.36.0-1+j1`，但本仓**不安装**它（版本过旧、且会牵动 PPA 的 `libavcodec` 版本）—— 要 mpv 硬解请改 `noble` / `trixie`。

**路径二：bookworm / trixie / noble / server（预编译 deb 优先，否则自编译栈）**

`assets/rkmpp-mpv/prebuilt/` 里有与目标 **发行版 + 架构**都同名的 `rkmpp-stack_*.deb` 时直接 `apt install`（秒级，依赖由 deb 自己声明）；缺包、发行版/架构不符、或装完校验不到 `mpv --hwdec` 里的 rkmpp / ffmpeg 的 `*_rkmpp` 解码器 → 自动回落源码编译（CI 的 6 小时预算只装得下前者，板上原生编译一般走后者）。按指南方案 A 在 chroot 内源码编译：

1. **RKMPP 编解码栈**：MPP（jellyfin-mpp）+ RGA（jellyfin-rga）+ ffmpeg-rockchip，库隔离在 `/usr/local/lib/ffmpeg-rkmpp`，不污染系统 ffmpeg；
2. **mpv 本体**：官方主线 `v0.41.0` + 扩展自带 `mpp.patch`（rkmpp 解码后端），装在 `/usr/local/bin/mpv`，
   用 rpath 直链 `/usr/local/lib/ffmpeg-rkmpp` 的 libavcodec（`h264_rkmpp`/`hevc_rkmpp`/`vp9_rkmpp`/`av1_rkmpp`），不靠 `LD_LIBRARY_PATH`。

**两条路径共同落盘**：

3. **全局 `/etc/mpv/mpv.conf`**：`hwdec=rkmpp`（显式锁定——`hwdec=auto` 的探测白名单不含 rkmpp，会把它排在最后且随机序；rkmpp 初始化失败时 mpv 自动回退软解）+ `vo=gpu` + `gpu-api=opengl`（X11 渲染基线，Panfrost 无 Vulkan）+ 4K 性能优化（`profile=fast`）；
4. **全局非 Wayland**：GNOME/gdm3 写 `WaylandEnable=false`，KDE/sddm 写 `DisplayServer=x11`，另加 modesetting `TearFree` 防撕裂（`RKMPP_MPV_SESSION=wayland` 时整步跳过）；
5. **CMA 512M**（4K 流畅前提，重刷后默认为 256M 会卡）：写进 `/boot/armbianEnv.txt` 的**已有** `extraboardargs=` 行 —— 语义与板端 `set-cma.sh` 一致：已含 `cma=512M` 就不动；含 `cma=<其它>M` 就地替换；没有 `cma` 就追加到该行末尾；一行都没有才新写一行。**同时删掉 `extraargs=` 行里 family 模板自带的 `cma=256M`**（同行其它参数原样保留，逐条 `extraargs=` 行都处理）。
   ⚠️ 为什么两条不能并存：`config/bootscripts/boot-rk35xx.cmd` 拼的是 `${extraargs} ${extraboardargs}`，而 Linux 的 `cma=` **取最后一次出现**。cm3588-nas 实测 cmdline 即 `cma=256M cma=512M`、dmesg `Reserved 512 MiB` —— 生效值全靠模板拼接顺序，是巧合不是设计，顺序或模板一变就静默退回 256M。现在 cmdline 只有 `extraboardargs` 这一个来源。
   ⚠️ 旧实现是「全文 `grep cma=`（连注释行、`extraargs=` 里的都算命中）→ 没命中就 `sed -i '1i extraboardargs=cma=512M'` 无条件前插」，而 Armbian 出厂往往已经有一行 `extraboardargs=`（哪怕为空）→ 文件里出现**两个同名键**，boot 脚本按最后一次取值：前插那条要么被吃掉（CMA 根本没生效），要么把原有参数吃掉，两种都静默出错。
6. **不留编译残留**：装完删掉镜像里的 `/root/rkmpp-build`（源码树 + 中间对象，数 GB）、`/root/rkmpp-src`（投喂进去的 tarball / `mpp.patch` / deb 副本）和两个一次性脚本；`RKMPP_MPV_PACK_DEB=yes` 时保留 `/root/debs`（那是要在烧卡后取出的交付物）。删之前先确认 `SDCARD` 是非空绝对路径且 `/root` 存在 —— 变量被置空就会变成删构建机的 `~/`。

板上验证：

```bash
# PPA 路径: libavcodec 应为 PPA 版 (6.1.1-3ubuntu5+git240504...~noble); 自编译路径: 应指向 /usr/local/lib/ffmpeg-rkmpp/
ldd $(which mpv) | grep libavcodec
ffmpeg -decoders 2>/dev/null | grep rkmpp        # 应列出 h264_rkmpp/hevc_rkmpp 等
mpv --msg-level=vd=debug video.mp4 2>&1 | grep -iE "hwdec|rkmpp"   # 应显示 hwdec: rkmpp 生效
echo $XDG_SESSION_TYPE                  # 应为 x11
```

说明：
- 非条件板卡（edge/current 内核、minimal、非 rk35xx/rk3588 家族）自动跳过，零副作用；
- server 镜像（如 am60-sa12，noble/bookworm + `BUILD_DESKTOP=no`）走自编译路径（供 kiosk/无人值守播放直接 `mpv` 硬解），仅跳过显示管理器配置；
- ⚠️ **bookworm 自编译必失败**：自带 `libplacebo 5.229` < mpv 0.41 硬依赖 `6.338.2`，脚本会在检查处 `exit 1` 中止镜像构建（扩展已在 prepare 阶段先打 warn）。需要 mpv 硬解请用 `trixie`（7.349）或 `noble`（6.338.2）；只想先跑通、暂不要硬解栈时设 `RKMPP_MPV_SKIP_BUILD=yes`；
- 自编译路径约 +20–40 分钟（arm64 原生 runner），**建议 x86 runner 时选 `runner=ubuntu-24.04-arm`**，qemu 模拟下编译会慢数倍；PPA 路径无编译开销；
- 调试时可传 `RKMPP_MPV_SKIP_BUILD=yes` 跳过编译，只装 mpv + 写配置（软解基线排查用）。

## 公共扩展：rk35xx-chinese-desktop（中文桌面通用设置）

`common/extensions/rk35xx-chinese-desktop.sh` 为 **RK3566/3568/3576/3588 厂商内核**镜像补齐四类中文化能力，**跨板共享但多板编译互不影响**：

| 能力 | 落地 | 说明 |
|---|---|---|
| root 密码 + 首启建用户 | 构建期 `chpasswd`；用户口令只落散列到 0600 conf，`rc.local`→静态 `armbian-firstboot-user.sh` 消费后删除 | 幂等；首启**不重设口令**（不覆盖 default-user 构建期配好的凭据）；建用户早于显示管理器（`display-manager.service.d` After/Requires） |
| Locale / 时区 / 字体 | `/etc/locale.conf`、`/etc/timezone`、chrony 中国 NTP、Noto/WQY/文泉驿 | zh_CN.UTF-8；`Asia/Shanghai`；Debian 可选 `locales-all` |
| 输入法（雾凇拼音 rime-ice） | **GNOME→ibus-rime**；**X11/XFCE 等→fcitx5-rime** | rime-ice 多镜像回退下载；框架按 `DESKTOP_ENVIRONMENT` 自动选路 |
| Chromium 中文 + DTB 过滤 | `/etc/chromium.d`、policy、Local State；`$SDCARD/boot/dtb` 剪枝 | 只留本板 dtb 与本平台 dtbo。**匹配是确定性的、且只在命中唯一时才删**：先按 `*-<board>.dtb` 精确后缀，多于一个再按 SoC 前缀（`rk35xx` 家族从 BOARD 名反推芯片）收窄，最后才回退子串匹配；**命中 0 个或多个一律一个都不删**并打 warn（剪错 dtb = 开机黑屏/砖，不可逆）。旧写法 `grep -E "${board}"` 把板卡名当正则、`| head -n1` 又让多个候选随机收敛 —— 同一家芯片的多板变体（`rk3588s-rock-5b` vs `rk3588b-rock-5b`）会被误删；`ls … | head -1` 在无匹配时还会撞上全局 `set -o pipefail` 直接把整场构建炸掉。**一块板要出多份 dtb**（如 `neardi-lz120` 的单屏 / 双屏变体，靠 `armbianEnv.txt` 的 `fdtfile` 切换）时，板级 `DTB_KEEP_EXTRA` 列空格分隔的文件名：名单内的既**不参与**唯一性判定（否则命中 2 份 → 走「不删除」分支 → 几百份厂商 dtb 全留在镜像里），也一定不被删。命中仍不唯一时再用 `BOOT_FDT_FILE`（镜像真正启动的那份）收敛 —— 这条兜底只在旧逻辑本会「一个都不删」的场景生效，其它板子的路径一字不变。名单里写了镜像中不存在的名字会打 warn（拼错 = 第二份被当非本板删掉）。 |

**隔离保证**：守卫 `LINUXFAMILY=~^(rk35xx|rockchip-rk3588)$ && BRANCH=vendor` 且非 minimal；只写 `$SDCARD`；板级差异全走各板 `build.env`。

板级可调变量（写进 `boards/<board>/build.env` 或 `.csc`）：

```bash
RK_CN_USER=xiaobao          # 普通用户（默认 xiaobao）
RK_CN_USER_PASS=            # 普通用户密码；留空 = 不设口令（无默认口令兜底）
RK_CN_ROOT_PASS=            # root 密码；留空 = 不设口令（无默认口令兜底）
RK_CN_TZ=Asia/Shanghai      # 时区
RK_CN_IME=auto              # auto|fcitx5|ibus（auto: gnome→ibus，其余→fcitx5）
RK_CN_LOCALES_ALL=1         # Debian 是否装 locales-all（1/0，省约 200MB）
RK_CN_RIME_MIRROR=          # 可选：rime-ice 优先镜像前缀
```

> ⚠️ **口令必须走文件通道，不能只靠环境变量**：`compile.sh` 以非 root 启动时会
> `exec sudo --preserve-env <3 个 ARMBIAN 变量>` 重启自己，普通 env 全被丢弃，所以
> CI step 的 `env: RK_CN_ROOT_PASS=...` 到扩展手里是空的。`build-x11.yml` /
> `build-wayland.yml` 因此在构建前写 `userpatches/.rk-cn-pass.env`（0600，与
> default-user 的 `.default-user.env` 同一个套路），扩展 source 后立即删除；两个
> workflow 还各有 `if: always()` 的清理步骤兜底。口令字符集限
> `A-Za-z0-9 . _ + # = : @ % -`（4~64 位），非法值直接**中止构建**，不静默降级。
> 交付形态：root 口令构建期 `chpasswd`；普通用户口令构建期只留 `openssl passwd -6`
> 的**散列**（写进 0600 的 `/etc/armbian-firstboot-user.conf`，首启建完用户即删），
> 部署的首启脚本本身是纯静态、全局可读的，里面没有任何口令。

启用：`ENABLE_EXTENSIONS=...,rk35xx-chinese-desktop`。当前已接入 `h96s`（GNOME/Wayland→ibus-rime）、`neardi-lz200`（XFCE/X11→fcitx5-rime）、`am60-sa12`（server，仅 locale/字体/用户）与 `neardi-lz120`（`build-wayland.yml` / `build-x11.yml` 追加启用；本板 `build.env` 的无头构建不含它，所以那份的 DTB 过滤与中文设置只作用于桌面镜像）。

> ⚠️ 与 `rkmpp-mpv` 的会话取向关系：`rkmpp-mpv` 在**默认（X11）模式**下会把 GNOME 压成 X11（`WaylandEnable=false`）。
> **Wayland 定制版**同样启用它 —— 但先写 `userpatches/.rkmpp-mpv.env` 传 `RKMPP_MPV_SESSION=wayland`，
> 扩展据此**跳过**整段强制 X11 的逻辑，于是 h96s 仍是真正的 GNOME/Wayland + ibus-rime，同时白拿 rkmpp 本地硬解；
> **X11 定制版**（`build-x11.yml`）不设该变量 → 默认 `x11`，GNOME 被压成 X11（输入法走 ibus，X11 下同样可用），XFCE 走 fcitx5。
> 该文件通道与口令通道同理：`compile.sh` 的 sudo 白名单会丢弃普通 env，纯 env 传这个开关在 CI 里不可靠。

## 板上运维（非桌面镜像）：USB 自动挂载 与 音频出口切换

> 只有 **server / minimal** 镜像带这两套；桌面镜像不加 —— 存储归桌面卷管理器（thunar-volman / GNOME Files），
> 音频出口归 PipeWire/WirePlumber，用 `hw:` 直连反而会绕开它。

### U 盘 / 移动硬盘自动挂载（`usb-automount`）

| 事项 | 行为 |
|---|---|
| 挂载点 | `/mnt/usb[-卷标]`。卷标只保留 `字母数字 _ -`，其余丢弃；无卷标就是 `/mnt/usb`；两个分区撞同一挂载点时后者依次改 `-2`、`-3`…（上限 10，避免互相遮蔽） |
| 触发 | `/etc/udev/rules.d/99-usb-automount.rules` 监听 `SUBSYSTEM=="block"` 且 `ENV{ID_BUS}=="usb"` 的 add / remove —— **按总线判，不看设备名**（ARM 板内置 SATA 也叫 `sda`） |
| 装机时就插着 | 由 `usb-automount-boot.service`（oneshot，`TimeoutStartSec=6min`）开机补挂一遍，这类盘不会触发 udev `add` |
| 拔掉 | 先对这一块设备 `sync`（`timeout 5` 兜底，硬拔时 IO 会卡住，不能拖住 udev 回调）→ `umount -l` → 删挂载点。少了 sync，正在写的时候拔出会把页缓存留在内存里、日志却显示「已卸载」 |
| 残留回收 | 挂载助手每次进（add / remove 都算）先 `sweep_stale`：把 TARGET 在 `/mnt/usb*` 下但设备节点已消失的死挂载摘掉、空目录删掉，**只匹配 `/mnt/usb*` 前缀，绝不碰系统挂载**。硬拔时 remove 事件可能根本没派发，留下的记录会让下次插盘被「撞名让路」推到 `/mnt/usb-2`，看着像挂错了盘 |
| 权限 | 属主/属组取 `/home` 下第一个真实用户的 uid/gid（推导失败兜底 1000:1000），`umask=022`；vfat 带 `iocharset=utf8`；ntfs 走 `ntfs-3g` 并附 `remove_hiberfile,big_writes` |
| 不自动挂 | 系统根分区所在的**整块盘**（含 `fstab` 用 `UUID=` 时 `findmnt` 回给 `/dev/disk/by-uuid/…` 的情况，先 `readlink -f` 再比盘名）、`swap` / `crypto_LUKS` / `LVM2_member` / `isw_raid_member` 与未知文件系统 |
| 看日志 | `tail /var/log/usb-automount.log`（每次事件一行：`ADD` / `REMOVE` / `CLEAN` 补卸载 / `SKIP` / `FAIL` / `BOOT-TIMEOUT`） |
| 手动补挂 | `sudo usb-automount sdb1`（传**设备名**，不带 `/dev/`）；卸载 `sudo usb-automount --remove sdb1` |
| 可调项 | `/etc/default/usb-automount`：`USB_MOUNT_BASE=/mnt/usb`、`USB_MOUNT_WAIT=10`（等 blkid 认出文件系统的秒数）、注释掉的 `USB_MOUNT_UID` / `USB_MOUNT_GID`；开机补挂另有 `USB_MOUNT_BOOT_ROUNDS`（默认 60 轮）与 `USB_MOUNT_BOOT_INTERVAL`（默认 5 秒） |
| 附带装包 | `ntfs-3g`、`exfatprogs`、`usbutils`，**逐包 best-effort**：整批失败会 `apt-get update` 后逐包重试，最终没装上的只 warn 记录，不终止构建（切发行版时包名差异不该把整张镜像卡死） |

### 命令行切音频出口（`audio-switch`）

```bash
audio-switch list          # 列出候选声卡（卡名 + 是否有播放 PCM + 探测到的用途）
sudo audio-switch 3.5      # 3.5mm 耳机（codec 卡：rt5616/es8388/ht5010/…）
sudo audio-switch hdmi     # HDMI-0；另有 hdmi1 / it6621 / dp / spdif
audio-switch status        # 当前默认出口（读 /etc/asound.conf 里的 hw:卡名）
sudo audio-switch test     # 播 3 秒 1kHz 测试音（需要 mpv 或 speaker-test）
```

原理是把 `/etc/asound.conf` 写成 `pcm.!default type plug` + `slave.pcm "hw:<卡id>"`，卡 id 取
`/sys/class/sound/cardN/id`（**不解析 `/proc/asound/cards`**，那里的方括号经 15 字符截断会带出 `]:`），
卡的用途按 `udevadm` 的 `ID_PATH` 关键字现场探测。因此它只影响 **ALSA 直连**的程序（`mpv --ao=alsa`、
`aplay`、`speaker-test`…），不动 PulseAudio/PipeWire 会话；无桌面档顺带 best-effort 补装 `alsa-utils`。

> ⚠️ `3.5` 目标**故意不含 `ms4344`**：am60-sa12 的 ms4344 那路在 DTS 里是 `rockchip,dummy-codec` 占位，
> 声卡注册、PCM 也在，但不会真出声 —— 放进候选会让人切过去一片安静还以为切成功了。`list` 里仍显示其真实状态。

> 📄 PipeWire 侧的 profile 固化（3.5mm 不再退化成"仅输入"、HDMI/DP 三路常驻）与 **CM3588 NAS Kit 物理 HDMI 座 ↔ 连接器 ↔ 8K/4K 映射、排查法、完整配置**，见 [`docs/cm3588-nas-hdmi-audio-guide.md`](docs/cm3588-nas-hdmi-audio-guide.md)。

## 本地编译

```bash
git clone --depth=1 --branch main https://github.com/armbian/build armbian-build
bash scripts/sync-board-to-build.sh h96s armbian-build
cd armbian-build
source ../boards/h96s/build.env
# ⚠️ main 的参数任意顺序均可; 若用旧的 master 分支, KEY=VALUE 必须在目标命令之前
sudo ./compile.sh \
  BOARD=${BOARD} BRANCH=${BRANCH} RELEASE=${RELEASE} \
  BUILD_DESKTOP=${BUILD_DESKTOP} BUILD_MINIMAL=${BUILD_MINIMAL} \
  DESKTOP_ENVIRONMENT=${DESKTOP_ENVIRONMENT} DESKTOP_TIER=${DESKTOP_TIER} \
  ENABLE_EXTENSIONS=${ENABLE_EXTENSIONS} \
  KERNEL_CONFIGURE=no EXPERT=yes DOWNLOAD_MIRROR=china \
  COMPRESS_OUTPUTIMAGE=sha,img,xz \
  build
# 产物: output/images/*.img.xz
```

## 维护约定

- **`BUILD_DESKTOP=yes` 必须同时给 `DESKTOP_ENVIRONMENT` 和 `DESKTOP_TIER`**：新框架会在缺省时弹 `Choose a desktop environment` / `Choose desktop tier` 对话框，CI 无 TTY 直接以 `stdin is not a terminal. can't use dialog` 退 43。档位 `minimal`（仅 DE，~500MB）/ `mid`（+浏览器、文件管理器、媒体，~1GB）/ `full`（+办公、创作、开发，~2.5GB）。
  ⚠️ 合法值只有 `minimal|mid|full`，**没有 `base`** —— 矩阵 workflow 历史上写 `base`，三个桌面向板卡全部注定失败/弹框，现已统一为 `minimal`（6h 预算下省装包时间）。
- **CI 里 `BRANCH` / `RELEASE` 同样不能留空**：上游 `interactive_config_ask_branch()`（`interactive.sh:287`）与 `interactive_config_ask_release()`（`:348`）都只在变量非空时才 `return 0`，为空即落到 `dialog_if_terminal_set_vars`，而 `menu.sh:21-30` 开头就判定「stdin/stdout/stderr 不是 tty」或 `CI=true` → `exit_with_error`，与桌面缺 DE/tier 是同一类退 43（2026-11-29 官方档首次实跑就栽在 `kernel_branch=default` 不传 `BRANCH`）。上游全仓**不存在** `DEFAULT_RELEASE` 这个键，发行版没有回落可依赖。所以 `build-official.yml` 在 args 步骤里把 `default` 解析成具体值再传：内核取板卡 `KERNEL_TARGET` 首项（`interactive.sh:292` 按 `${KERNEL_TARGET//,/ }` 顺序入列、无 `--default-item`，首项即交互菜单第一项），发行版取 `trixie`（当前 Debian stable）。
- **参数校验统一走 `scripts/check-build-args.sh`，五条入口都调**（不要再往 workflow 里复制 sed/case 片段）：
  - `keys <boards 下目录名>` —— 在 `source build.env` **之前**跑（标准版/X11/Wayland 是独立步骤，矩阵版在 args 步骤内 source 前一行）。只 grep 不 source：这些步骤都开了 `set -u`，缺键只会得到 `BRANCH: unbound variable` 这种看不出根因的报错。必备键 `BOARD/BRANCH/RELEASE/BUILD_DESKTOP/BUILD_MINIMAL`，`BUILD_DESKTOP=yes` 时再加 `DESKTOP_ENVIRONMENT/DESKTOP_TIER`。
  - `args --tree <build树> --board <真实 id> --branch <已解析值> --release <已解析值>` —— 拦下空值（就是退 43 的根因）、`BRANCH ∉ KERNEL_TARGET`（如给 `aio-3288c` 选 `legacy`、给 `h96s` 选 `current`）、发行版目录不存在、`architectures` 不覆盖本板架构；`support=eos` 只 `::warning::`（显式选 eos 通常是为了对拍老镜像）。
  - `arch --tree --board` —— 解析本板 ARCH。家族主文件常常不直接写它（`rk35xx`、`rockchip-rk3588` 的 `ARCH=arm64` 在 `include/rockchip64_common.inc` 里），标准版与官方档原先都靠 `ARCH="${ARCH:-arm64}"` 兜底，现在改用该模式（诊断行走 stderr，stdout 只有架构值，可直接 `$(…)` 捕获）。
  校验用的是**已同步进构建树**的板卡定义，所以 `.csc` 里改 `KERNEL_TARGET` 立刻生效。新增板卡若 `KERNEL_TARGET` 与实际能编的分支不符，会在这里报出来而不是烧掉四分钟编译。
- 桌面可用性受**架构**限制：`gnome` / `kde-plasma` / `kde-neon` / `deepin` 只支持 `arm64`/`amd64`；**armhf 板（如 RK3288 的 aio-3288c）只能选 `xfce` / `cinnamon` / `mate` / `i3-wm` / `enlightenment`**。
- 新板卡 = `boards/<name>/` 建目录（至少 `config/boards/<name>.{csc,conf}` + `build.env`，需要补丁/overlay 再加 `patch/` `userpatches/`；`sync-board-to-build.sh` 对缺失子目录静默跳过），并在**五个** workflow 里登记：`build-image` / `build-x11` / `build-wayland` / `build-official` 的 `board` choice options + `build-all.yml`、`build-kernel.yml` 与 `build-uboot.yml` 的 `ALL_LIST` 白名单（漏谁就被谁的 `::error::未知板卡` 拒进 matrix）。`build.env` 里的 `BOARD=` 必须等于**板卡描述文件名**（`config/boards/<name>.{csc,conf}`）—— armbian 就是按文件名找板卡；目录名只是本仓别名，允许与它不同（`boards/h96s/` 里的描述文件是 `h96-m9.csc`，故 `BOARD=h96-m9`）。五个 workflow 的 `board` 下拉填的是**目录名**：四条读 build.env 的入口直接拿 `BOARD=`，不读 build.env 的官方档则从 `boards/<目录>/config/boards/` 的文件名反推真实 id。
- **扩展有两条启用路径，想让某扩展在「所有入口」生效必须写进 `build.env`**：① `build.env` 的 `ENABLE_EXTENSIONS`（板级，四个 workflow 都认）；② 各 workflow 自己的 `add_ext`（以 build.env 为基底去重叠加）。2026-11-29 起四个入口都有 `add_ext`：**三条单板/定制入口**（`build-image.yml` / `build-wayland.yml` / `build-x11.yml`）统一追加 `cn-timezone` + `ntp-boot-sync`，两个定制版另有 `rkmpp-mpv` / `chromium-rkmpp` / `desktop-dm` / `bluetooth-autoconnect` / `dtb-no-mac` / `audio-friendly-names`，标准版按凭据非空追加 `default-user`；**矩阵版**（`build-all.yml`）追加 `desktop-dm`（桌面向）与 `cn-timezone` / `ntp-boot-sync`（所有向）。矩阵版没有用户输入，故**不会**追加 `default-user`。**标准版与矩阵版对非桌面（`BUILD_DESKTOP != yes`）还各追加 `usb-automount` + `audio-friendly-names`** —— 前者补 server 档缺的卷管理器，后者只为拿 `audio-switch`（板级 build.env 已列名的靠 `add_ext` 去重，真正为的是把 `aio-3288c` 这类非 rk35xx 板也带上）。桌面档两条都不加：音频出口归 PipeWire/WirePlumber，存储归桌面卷管理器。**官方档**（`build-official.yml`）是例外：它不读 build.env、也不 `add_ext`，`ENABLE_EXTENSIONS` 在 args 步骤里直接拼 —— 恒定 `cn-timezone,ntp-boot-sync`，非桌面向再按 `non_desktop_tools`（默认开）追加 `usb-automount,audio-friendly-names`；同步脚本投进树的仍是这 4 个文件（未启用的扩展文件是惰性的）。反过来，已 `add_ext` 的扩展在 build.env 里重复列名也无害（去重）。
  rk35xx 新板建议默认列 `audio-friendly-names`：扩展按 `BUILD_DESKTOP` 自动分流（桌面装 boot oneshot，开机按 `ID_PATH` 现场生成 udev + WirePlumber 命名规则；无头只装 `audio-switch` 切 ALSA 默认出口），**一次列名同时覆盖桌面与 server 两种版本**。非 rk35xx 家族的门控**只卡桌面向**（`LINUXFAMILY =~ ^(rk35xx|rockchip-rk3588)$`，友好命名表是按这些板 DTS 的 sound 节点名整理的）；无桌面向 2026-11-29 起放开到任意家族 —— `audio-switch` 运行期读 `/sys/class/sound/cardN/id` + `udevadm` 探测，与板子无关。**门控是硬闸门**：写进 `ENABLE_EXTENSIONS` 的扩展若 `extension_prepare_config__*` 返回非 0，上游 `lib-extensions.sh` 是 `exit_with_error` 直接终止构建、不是跳过，所以往 workflow 里 `add_ext` 之前必须先确认对应档位能过闸门。
- **扩展的「落地终验」里禁止 `readlink -f`**（`cn-timezone` 曾因此打死整条构建）：终验是在**宿主机**上下文里检查 `${SDCARD}/...`，而镜像内的软链目标写的是**镜像内绝对路径**（如 `/etc/localtime -> /usr/share/zoneinfo/<TZ>`）。`-f` 会顺着它跳出 `${SDCARD}`、解析到构建机自己的同名文件，与 `${SDCARD}/usr/share/...` 永远不等 → 校验恒假 → hook 返回非 0 → `call_extension_method()` 直接 Error 1，几小时的编译白跑（run `46223674212` 即栽在此）。写终验时只用 `readlink`（不带 `-f`，拿链接原文）、`-L`、`-f`、`-x` 这类**不跨越 rootfs 边界**的判断；拼路径前先把 `${SDCARD}` 的尾斜杠去掉（上游部分位置传进来带 `/`，日志里会出现 `${SDCARD}//usr/bin/…`）。同类 `readlink -f` 出现在**板端脚本**（`usb-automount`、`rk-dtb-no-mac.sh`）里是另一回事 —— 那时根目录就是系统本身，解析正确。
- **不要在 `.csc` / family 配置里写 `ENABLE_EXTENSIONS=` 裸赋值**（本仓库唯一这么写过的 `neardi-lz120.csc` 已删除该行）：cmdline 的 `KEY=VALUE` 只在 `early` 阶段应用，板级文件在其后的 `config_source_board_file` 阶段被 source，裸赋值会把整串顶掉；而 `initialize_extension_manager` 只在 `do_main_configuration` 首次调用时读一次 `ENABLE_EXTENSIONS`，之后 `enable_extension()` 撞上「已初始化」直接 `exit 2`，被顶掉的项目毫无补救机会。板级兜底一律写进 `build.env`（四个 workflow 都读、都透传；`build-official.yml` 是官方档，**根本不读 build.env**）。`sync-board-to-build.sh` 已加守卫：板级 `config/boards/*.{csc,conf}` 里出现这些键（`ENABLE_EXTENSIONS` + 命令行会传的 12 个键）的行首裸赋值就拒绝同步并 `exit 1`，五条 CI 入口与本机同步都经过它。2026-11-22 的 lz120 X11/Wayland 两次构建就因此只剩 `.csc` 里的 3 项，桌面 workflow 追加的 8 项（`desktop-dm`、`default-user`、`rkmpp-mpv`、`chromium-rkmpp`、`rk35xx-chinese-desktop` 等）全丢 → 镜像没有 `display-manager.service`，首启向导走完重启就停在文字界面。
- **直接沿用上游板卡**（不为 DTS/U-Boot 造本地分叉）时：正文**逐字节照抄**上游，加 15 行 provenance 头（来源 commit + 原路径 + 「导入即分叉」告警 + 可复制的 `diff -u <(curl …)` 上游比对命令 + 本地改动清单），板级定制只**追加**在文件末尾的 `post_family_tweaks__*` 里并逐条登记进清单。从此以后上游对同板的改动不会自动生效，靠那个 diff 命令手动回合。
- 补丁一律放 `userpatches/kernel/<family-branch>/`（新式）或该板 `patch/kernel/archive/<dir>/`（旧式 in-tree，仅 AIO 使用）。
- 板级开机定制写在各自 .csc 的 `post_family_tweaks__*` hook 中（host 上下文、只对本板生效）；**不要**往 `customize-image.sh` 塞板级逻辑 —— 官方对所有板无条件 source 它，会互相污染（除非自行加 `$BOARD` 守卫）。
- **板级 hook 的「官方档跳过」口径（`RK_OFFICIAL=yes`）**：`build-official.yml` 同步的是**整份**板卡定义文件，所以文件末尾那些本仓 `post_family_tweaks__*` 在官方档里同样会跑 —— 首次实跑（2026-11-29）就在日志里看到了 cm3588-nas 的三条。为此 args 步骤固定往 `compile.sh` 追加 `RK_OFFICIAL=yes`（上游 `parse_cmdline_params()` 在 `lib/functions/cli/utils-cli.sh:17-37` 对 `KEY=VALUE` **不做键白名单**，合法键名经 `:146` 的 `declare -g` 落进环境，故板卡文件里读得到；**别**指望它是构建机的环境变量，只有走命令行传的那条入口有）。每份带本仓定制的文件顶部都有 `rk_official_skip <说明>` helper，在 hook **首行**写 `rk_official_skip "…" && return 0`。四类判定：
  - **硬件启动前提 → 不跳过**：装 DTB/overlay、u-boot 选择与补丁、`serialcon=`/`cma=`/`drm.edid_firmware=` 这类缺了就无串口输出或黑屏的启动参数、板载无线的固件与 `modules-load`。跳了产物直接变砖，不是「贴近官方」。（h96s 的 `install_dtbs`/`cma_reserve`/`xorg_panfrost`、am60 的 `bootenv`/`deploy_overlay`、cm3588 的 `serial_console`、lz200 的 `wireless`）
  - **只写日志的构建期自检 → 不跳过**：`rtl8125_check`、`fan_check`、`wireless_check`。不改镜像内容，留着对拍时更有用。
  - **上游正文自带的 hook → 不跳过**：官方下载站那份镜像也跑过它们（cm3588 的 `udev_naming_audios`/`udev_naming_network_interfaces`、rock-5-itx 的 `naming_audios`）。跳了反而与官方产物对拍不上。
  - **本仓新增的软件定制 → 跳过**：journald 持久化、声卡/网卡 udev 改名、禁用休眠、硬解软件栈、双屏显示布局、首启 hold 内核、CAN 静默、音频路由/VPU 栈。官方档因此**真正只剩中国化三件套**（时区 + 开机 NTP + U 盘挂载/`audio-switch`），与 armbian.com 的默认行为可比。
  - **板载硬件使能例外（软件定制壳里的硬件前提）→ 不跳过**：h96s 蓝牙自启。板载 WiFi 是 AIC8800D80 combo 芯片，Armbian rk35xx-vendor 内核 config 只有 bcmdhd-PCIE、驱不动 AIC（板上实测），官方档 args 步骤按板卡追加**上游**扩展 `radxa-aic8800`（DKMS 补驱动，非本仓定制）；BT 固件由 WiFi 驱动加载、hciattach 靠 overlay 的 `h96-m9-bluetooth.{service,sh}` 拉起，故 sync official 白名单只放行这两枚文件，`deploy_config_files` 的官方档分支只铺这两枚，`enable_bluetooth` 改按「service 文件在不在」判定、不再首行跳。缺这套官方档就没有可用的 WiFi/蓝牙 —— 属可用性前提，不算混入定制。
  ⚠️ 成组的 hook 要**同进同退**：上面那条例外就是成组开的（sync 白名单 ↔ deploy 铺文件 ↔ enable 按文件核），只跳/只留其中一环会在 `multi-user.target.wants` 里留一枚 dangling 链接。`rock-5-itx.conf` / `aio-3288c` 没有本仓软件定制 hook，故不带 helper（避免死代码）。
- **无桌面镜像 HDMI 有没有画面，判定项是【内核分支】，不是构建档位**（2026-11-29 两条路线各自实测得出，此前误判过一次）：上游 `config/bootenv/rk35xx.txt` 是 `verbosity=1 / bootlogo=false / console=both / extraargs=cma=256M`，`config/bootscripts/boot-rk35xx.cmd:34-35` 据此拼出 `console=tty1 console=${serialcon},1500000` —— **两条分支的 cmdline 都挂 tty1**，bootenv 层面没有差异，差异全在内核里。
  - `BRANCH=vendor`（BSP）：`config/kernel/linux-rk35xx-vendor.config:1909` 是 `CONFIG_DRM_ROCKCHIP=`**`y`**（内建）、`:2042` `CONFIG_FRAMEBUFFER_CONSOLE=y`，且 BSP 独有的 `drivers/gpu/drm/rockchip/rockchip_drm_logo.c` 在 `Makefile:7` 无条件编译。内核一 probe 就按 `display_subsystem` 把 HDMI 模式设好、fbcon 立刻绑上，`console=tty1` 于是真有东西可画 → **server 档也出画面**（本地 stock 构建 `Armbian-unofficial_26.11.0-trunk_Cm3588-nas_resolute_vendor_6.1.172.img` 实测）。
  - `BRANCH=current` / `edge`（主线）：`config/sources/families/include/rockchip64_common.inc:29-40` 把 `LINUXFAMILY` 改成 `rockchip64` 并显式 `LINUXCONFIG='linux-rockchip64-$BRANCH'`（vendor 走的是另一条：`config/sources/families/rockchip-rk3588.conf:25` 切 `LINUXFAMILY=rk35xx`、不设 `LINUXCONFIG`，于是按名字取 `linux-rk35xx-vendor.config`），而 `config/kernel/linux-rockchip64-current.config:2006` 是 `CONFIG_DRM_ROCKCHIP=`**`m`**，显示驱动要等 initramfs 之后 modprobe，主线也没有 BSP 那套开机 modeset → `console=tty1` 无人接管 → **HDMI「无信号」属预期**，跟线材、HDMI-IN/OUT 接错、EDK2（本板日志里 `edk2|uefi` 零命中，根本没装）、档位裁剪都无关（cm3588-nas 官方档 run `46232057739` 实板：串口正常、屏幕无信号）。
  要 HDMI 看到登录提示，最省事的是**官方档直接选 `BRANCH=vendor`**（`KERNEL_TARGET` 允许）。偏要在 `current` 上出图，光加 `extraargs=video=HDMI-A-1:1920x1080e` **不够** —— 还得把 `rockchipdrm` 写进 `/etc/initramfs-tools/modules` 再 `update-initramfs -u`，否则模块加载晚于控制台建立。
- **本机同步过的构建树不能当「纯净基线」用：`userpatches/` 残留会静默生效，而 `git status` 看不见它**。上游 armbian/build 的 `.gitignore` 第 18-19 行把整个 `/userpatches` 忽略，所以「working tree clean」不是干净证明。实证：2026-11-29 一次自认「官方原版」的本地构建，日志里 `Applying 6 patches` 打进了本仓 5 枚内核补丁（`0001-cm3588-nas-enable-pwm-fan` + lz120 的 `dts / lt8912-driver / hdmiin / lt8912-hpd`）、`userpatches/config-cn-mirror.conf` 被自动 source（除 `DOWNLOAD_MIRROR=china` 外还多吃了 aliyun ports、`MAINLINE_MIRROR=tuna`、`KERNEL_GIT=shallow`）、`userpatches/customize-image.sh` 被**无条件执行**（那次恰好是仓库外的老样例模板、`resolute` 分支空转才没出事 —— 见上文「板级开机定制写在各自 .csc 的 `post_family_tweaks__*` hook 中」那条关于无条件 source 的警告）。投放方就是本仓的 `scripts/sync-board-to-build.sh`（`userpatches/kernel/`、`userpatches/u-boot/`、`userpatches/overlay/`、板级 `customize-image.sh`）。**对拍官方下载站必须用没同步过的树**；已经同步过的，手工清掉这些目录，并把 `cache/patch/kernel-drivers/` 里命中过的驱动包一起删（日志 `CACHEHIT` 那行带 sha1，例如 `sha1_a0e08036…_rk35xx_vendor_…`）。CI 无此问题：每条 workflow 都在 runner 上现克隆上游。

- **vendor 内核（rk35xx）的调试串口是 `ttyFIQ0`，但镜像默认拿不到它**：`config/bootscripts/boot-rk35xx.cmd` 在 `env import armbianEnv.txt` **之前** 就 `setenv serialcon "ttyS2"`，而 `config/bootenv/rk35xx.txt` 模板里根本没有 `serialcon` 键 —— 上游 family 的 `SERIALCON` 只在 getty 那侧生效，进不了 bootargs。于是 vendor 镜像的 cmdline 永远挂着这块板上不存在的 `console=ttyS2,1500000`。修法：板级 hook 往 `/boot/armbianEnv.txt` **补 `serialcon=ttyFIQ0` 键**（先判存在再写，幂等）。⚠️ 别改用 `extraboardargs` 承载 —— 那是 rkmpp-mpv 扩展写 `cma=512M` 的键，boot 脚本对同名键取最后一次值，两处写等于互相吃参数。
- `build.env` 里的 `DESKTOP_TIER` **只对单版 workflow 生效**：`build-all.yml` 组装参数时不看它，桌面向一律强制 `DESKTOP_TIER=minimal`（6h runner 时限下的省时装包）。所以板卡 `build.env` 写 `mid` 是表达「本机推荐的完整形态」，批量版产物仍比它小 —— 换 workflow 得到不同体积是设计如此，不是配置漂移。
- `.DS_Store` / `._*` / `*.bak*` 不入库。
- **workflow 里 `${{ }}` 一律经 `env:` 落地，不直接写进 `run:`**：`run` 脚本里未加引号的
  `${{ inputs.* }}` / `${{ matrix.* }}` / `${{ github.ref_name }}` 都是**shell 代码**，一个空格或引号
  就能变成命令注入（板卡名、`boards` 输入、`build_ref`、Release Notes 里的参数串都算）。
  四个 workflow 的 run 块现已全部 env 化，唯一保留的内插是
  `${{ github.server_url }}/${{ github.repository }}/actions/runs/${{ github.run_id }}`（仓库自身标识，非用户输入）。
- **超时预算**：GitHub job 硬上限 360 分钟。workflow 用 `timeout-minutes: 340`（job）+
  `320`（编译步骤）留出 ~20 分钟给构件检查、产物与日志上传 —— 撞 360 会被杀在上传中途，
  几小时编译的成果直接丢失、Release 只剩半截。
- **手动触发参数里的默认口令是有意保留的便利默认**（`user_password=123456` / `root_password=123456789`，
  板卡出厂即用）。它们只作为 workflow 输入默认值存在，扩展侧**没有任何硬编码兜底**：
  留空即不设口令、不会悄悄落一个弱口令进镜像。自己发布公开镜像前请先改成强口令。
