# CM3588 NAS Kit — HDMI 与音频完整指南

> 适用硬件:Radxa **CM3588 NAS Kit**(核心板 CM3588 / SoC **RK3588**,Debian/Armbian 桌面定制镜像)
> 最后实测:2026-12-30,板号 `cm3588-nas`
> 说明:本文所有"↔"映射均经设备树、sysfs、dmesg 换插热插拔事件与用户实物三方交叉验证,非推测。

---

## 1. 一图看懂:板边 HDMI 三座

板边红框一簇共 **3 个 HDMI 座**,从左到右:

```
[ HDMI Input ]  [ HDMI Output ① ]  [ HDMI Output ② ]
   采集输入         中间那颗            最右那颗
                 = hdmi0 = 8K        = hdmi1 = 4K
```

| 物理位置 | 功能 | DRM 连接器 | 控制器 | 别名 | ALSA 声卡 | HDMI 代际 | 上限 |
|---|---|---|---|---|---|---|---|
| 最左 | **HDMI Input** | — | `fdee0000` hdmirx | hdmirx0 | card0 `hdmiin-sound` | 采集 | 仅输入 |
| **中间** | **HDMI Output** | **HDMI-A-1** | **`fde80000`** | **hdmi0** | **card2 `platform-hdmi0-sound`** | **HDMI 2.1** | **8K**(带 CEC) |
| 最右 | HDMI Output | HDMI-A-2 | `fdea0000` | hdmi1 | card4 `platform-hdmi1-sound` | HDMI 2.0 | 4K@60 |
| (板载) | DP / USB-C | DP-1 | `fde50000` | dp0 | card3 `dp0-sound` | DP 1.4 | 8K@30 |

**要跑 8K:插中间那颗(HDMI Output ① = hdmi0)。** 最右那颗只到 4K@60。

> ⚠️ 关键教训:**DRM 连接器序号 `HDMI-A-N` 与 ALSA 卡名 `hdmiN` 不是一一对应**,别按序号直接猜。本板上 HDMI-A-1↔hdmi0、HDMI-A-2↔hdmi1 只是"恰好"同号,换内核/换 DT 可能变。判定一律靠下面的实测方法。

---

## 2. 音频硬件架构(5 张 ALSA 声卡)

`/proc/asound/cards` 实测:

| 卡号 | 驱动/名称 | 用途 | 说明 |
|---|---|---|---|
| card0 | `hdmiin-sound`(hdmirx) | **HDMI-IN 采集** | 只做输入(录音/采集卡),不是输出 |
| card1 | `realtek,rt5616-codec` | **板载 3.5mm** | 耳机输出 + 麦克风输入(双工 codec) |
| card2 | `platform-hdmi0-sound` | **HDMI-0 输出** | 对应中间那颗 HDMI 座 = 8K 那颗 |
| card3 | `dp0-sound` | **DP 输出** | 走 USB-C/DP |
| card4 | `platform-hdmi1-sound` | **HDMI-1 输出** | 对应最右那颗 HDMI 座 = 4K |

- 每路数字卡(card2/3/4)的 profile 完全相同:`[0] off` / `[1] output:stereo-fallback` / `[2] pro-audio`。
- 扩展坞自带 DAC 时,会额外出现一张 **USB 声卡**(见 §6)。

---

## 3. 软件栈版本

- **PipeWire 1.4.2** + **WirePlumber 0.5**
- 板子**没有** `pactl` / `pavucontrol-CLI` / sox;有 `wpctl`、`pw-dump`、`pw-play`、`python3`。
- 一切音频判定优先用**客观证据**:放音时看 `/proc/asound/cardN/pcm0p/sub0/status` 是否 `state: RUNNING`,而不是只看 `wpctl status` 的星标。

---

## 4. 已知坑与现象

| 现象 | 根因 | 影响 |
|---|---|---|
| **板载 3.5mm 只剩"麦克风输入",设置里看不到 3.5 出口** | WirePlumber 把 rt5616 活动 profile 选成 `input:stereo-fallback`(插孔检测把 output 判 `available=no`,自动逻辑退化) | 每次重启可能复发 |
| **空闲的 hdmi1/dp0 掉 `off`,默认跑到没插线的口** | WirePlumber 对无信号的数字口自动选 `off`;默认设备按优先级落到某个口 | 换口后无声 |
| **HDMI 音频分离器无声** | 分离器给板子的 **EDID 为空**(不透传显示器 EDID),板子不发有效音频 InfoFrame | 需拨分离器 EDID 档到 **2CH** |
| **运行时 `wpctl set-profile/set-default` 重启失效** | 这些是会话级、不写持久档;WirePlumber 重启按自动策略重选 | 必须固化到镜像 |

---

## 5. 排查方法(只读命令工具箱)

### 5.1 列出所有输出 sink 及其真实声卡
```bash
export XDG_RUNTIME_DIR="/run/user/$(id -u)"
export DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"
pw-dump | python3 -I -c '
import sys,json
for n in json.load(sys.stdin):
    p=n.get("info",{}).get("props",{})
    if p.get("media.class")=="Audio/Sink":
        print(n["id"], p.get("alsa.card_name"), "|", p.get("node.description"))
'
```

### 5.2 看每张数字卡的 profile 与可用性
```bash
pw-dump | python3 -I -c '
import sys,json
for n in json.load(sys.stdin):
    p=n.get("info",{}).get("props",{})
    if p.get("media.class")!="Audio/Device": continue
    nm=p.get("alsa.card_name") or ""
    if "hdmi" in nm or "dp0" in nm or "rt5616" in nm:
        pr=n["info"]["params"]; ap=pr.get("Profile"); ap=ap[0] if isinstance(ap,list) else ap
        print(nm,"active=",(ap or {}).get("name"))
        for pf in (pr.get("EnumProfile") or []):
            print("   [%s] %s avail=%s"%(pf.get("index"),pf.get("name"),pf.get("available")))
'
```

### 5.3 客观确认某路"真在放音"
```bash
pw-play /usr/share/sounds/freedesktop/stereo/bell.oga &
sleep 1
grep state: /proc/asound/card2/pcm0p/sub0/status   # RUNNING = 该路确有音频流输出
```

### 5.4 确定"物理座 ↔ 连接器 ↔ 控制器"(本板 vendor 内核唯一可靠法)
静态读不出(见 §7),用**换插热插拔 + dmesg**:
```bash
# 记录基线
cut -d. -f1 /proc/uptime; dmesg | wc -l
# 把显示器线换到另一个 HDMI 座后:
for c in /sys/class/drm/card0-HDMI-A-*; do echo "$(basename $c)=$(cat $c/status)"; done
dmesg | tail -30 | grep -iE 'fde80000|fdea0000|if:HDMI|tmdsclk'
# connected 的连接器 + 同刻打模式事件的控制器地址 = 一对
```
控制器地址对照:`fde80000`=hdmi0=8K,`fdea0000`=hdmi1=4K。

---

## 6. 扩展坞 / USB 声卡

- 实测坞:**JMTek `0c76:161f` "USB PnP Audio Device"**,枚举为独立 ALSA 卡(本板为 card5/6)。
- 接法:DP/USB-C → 坞 →(坞 HDMI 出视频)+(坞 3.5mm 出音频)。此时**音频走坞的 USB Audio Class,与 RK3588 片内 hdmi/dp 音频无关**。
- PipeWire 里设备名是 `alsa_card.usb-0c76_...`、节点 `alsa_output.usb-0c76_USB_PnP_Audio_Device-00.analog-stereo`——**注意它不等于 udev 的 `ID_PATH`**,所以按平台卡那套 `alsa_card.<ID_PATH>` 规则命中不了(见 §7 的 USB 命名分支处理)。

---

## 7. 固化方案(写进镜像,重启不丢)

修复由两个扩展落地,开机服务 `rk-audio-names` 在**板子上现场**读声卡并生成 WirePlumber 配置:
- **`common/extensions/audio-friendly-names.sh`** → 生成 `/etc/wireplumber/wireplumber.conf.d/51-rk-audio-names.conf`(友好名)与 `52-rk-audio-profile.conf`(profile 固化)
- **`common/extensions/xfce-audio-toolbar.sh`** → 落 XFCE 面板音量/切输出 applet

### 7.1 profile 固化:`52-rk-audio-profile.conf`(核心修复)

对 cm3588-nas,开机生成的内容等价于(设备名已实测核对):

```ini
# 由 rk-audio-names 生成:3.5mm 双工 codec 与 HDMI/DP 数字口固定在含输出的 profile(WirePlumber 0.5)
device.profile.priority.rules = [
  { matches = [ { device.name = "alsa_card.platform-rt5616-sound" } ]
    actions = { update-props = { priorities = [ "output:stereo-fallback+input:stereo-fallback", "output:stereo-fallback" ] } } }
  { matches = [ { device.name = "alsa_card.platform-hdmi0-sound" } ]
    actions = { update-props = { priorities = [ "output:stereo-fallback" ] } } }
  { matches = [ { device.name = "alsa_card.platform-hdmi1-sound" } ]
    actions = { update-props = { priorities = [ "output:stereo-fallback" ] } } }
  { matches = [ { device.name = "alsa_card.platform-dp0-sound" } ]
    actions = { update-props = { priorities = [ "output:stereo-fallback" ] } } }
]
```

要点:
- **rt5616(3.5mm)**:优先双工 `output+input`,次选纯 `output`——即便插孔检测把 output 判 `available=no`,也强制停在含输出 profile,**杜绝退化成"仅输入"、面板看不到 3.5 出口**。
- **hdmi0 / hdmi1 / dp0**:钉 `output:stereo-fallback`,三路数字出口**开机即常驻一个 Sink**,不再掉 `off`。
- **`hdmiin`(card0)被排除**(`is_digital_out` 对 `*hdmiin*` 返回假),它是采集卡,不该被开成输出。
- 该 section 走 conf.d overlay 的**数组追加**语义,和 `bluetooth-autoconnect` 的 `51-bluez-a2dp.conf`(同用 `device.profile.priority.rules`)**互不覆盖**。
- **只固定 profile、不抢默认设备**:默认仍由系统按插拔选择,不越权顶掉用户正在用的口。

### 7.2 友好名:`51-rk-audio-names.conf`(节选)

```ini
monitor.alsa.rules = [
  { matches = [ { device.name = "alsa_card.platform-hdmi0-sound" } ] actions = { update-props = { device.description = "HDMI-0 音频输出" } } }
  { matches = [ { device.name = "alsa_card.platform-hdmi1-sound" } ] actions = { update-props = { device.description = "HDMI-1 音频输出" } } }
  { matches = [ { device.name = "alsa_card.platform-dp0-sound" } ] actions = { update-props = { device.description = "DP(USB-C) 音频输出" } } }
  { matches = [ { device.name = "alsa_card.platform-rt5616-sound" } ] actions = { update-props = { device.description = "3.5mm 耳机输出/麦克风输入" } } }
  # USB 声卡(扩展坞 DAC 等)按厂商 ID 前缀匹配,用 ID_MODEL 命名
  { matches = [ { device.name = "~alsa_card[.]usb-<vid>.*" } ] actions = { update-props = { device.description = "USB 音频:<型号>" } } }
]
```
> USB 声卡的 PipeWire 设备名是 `alsa_card.usb-<厂商ID>_…`,**与 udev 的 `ID_PATH` 不同**,所以不能用平台卡那套 `alsa_card.<ID_PATH>` 命中,必须单列按厂商 ID 正则匹配。

### 7.3 XFCE 面板音量/切输出 applet

`xfce-audio-toolbar.sh` 装 `xfce4-pulseaudio-plugin` + `pavucontrol`,并落一个 autostart 幂等脚本 `/usr/local/sbin/rk-xfce-audio-panel.sh`,首次进桌面时若面板没有音量插件就补上:

```bash
CHAN=xfce4-panel
# 读现有 plugin-ids,判断是否已挂 pulseaudio / systray 位置
ids="$(xfconf-query -c "$CHAN" -p "/panels/panel-$panel/plugin-ids" ...)"
# 新建插件并把它插在 systray 之前(没有 systray 放末尾),再整体写回
xfconf-query -c "$CHAN" -p "/plugins/plugin-$pid" -s pulseaudio -t string --create
# ⚠️ 关键:xfconf-query 的 -a 是 --force-array(整体替换),不是 append!
#    必须把"原有全部 id + 新 id"逐个 -t int -s 一起写回,否则会把其它 applet 抹掉
argw=(); for v in $newids; do argw+=(-t int -s "$v"); done
xfconf-query -c "$CHAN" -p "/panels/panel-$panel/plugin-ids" -n -a "${argw[@]}"
xfconf-query -c "$CHAN" -p "/plugins/plugin-$pid/mixer-command" -s pavucontrol -t string --create
```
> 已修致命 bug:早期版本误用单值 `-a -s`,把面板 `plugin-ids` 整个替换成只剩音量插件,**抹掉了其它 applet**;修复后先读现有列表、重建完整数组再写回。
> 该插件右键菜单**自带「Output ▸」设备子菜单**,左键拖音量、右键切 3.5/HDMI/DP,不需要额外 pasystray。

### 7.4 运行时手动修复(临时,重启失效,仅供救急/验证)

```bash
export XDG_RUNTIME_DIR="/run/user/$(id -u)"
export DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"
# 打开某路数字口(先查 device id)
wpctl set-profile <dev_id> 1          # 1 = output:stereo-fallback
# 打开 3.5mm 双工
wpctl set-profile <rt5616_dev_id> 1   # 1 = output+input
# 设默认出口
wpctl set-default <sink_id>
# 验证真在放音
pw-play /usr/share/sounds/freedesktop/stereo/bell.oga & sleep 1
grep state: /proc/asound/card2/pcm0p/sub0/status   # RUNNING = 有输出
```
> 这些都是会话级的,**必须刷入含 §7.1–7.3 的新镜像才长期生效**。

---

## 8. 快速决策表

| 我想要… | 怎么做 |
|---|---|
| 8K 视频 | 插**中间那颗 HDMI 座**(hdmi0)+ HDMI2.1 显示器 + 合格线 |
| 4K@60 视频 | 最右那颗 HDMI 座(hdmi1)或 DP/USB-C |
| 板载 3.5mm 出声 | 音箱插板子 3.5mm;确保镜像含 §7.1(否则重启可能只剩输入) |
| HDMI 分离器 + 3.5 音箱 | 分离器 EDID 档拨 **2CH**;确认分离器独立供电;板子侧对应 hdmi 卡开 `output` profile |
| 扩展坞出声 | 走坞 USB 声卡,和片内 hdmi/dp 音频无关 |
| 面板快速切输出 | XFCE 音量 applet 右键 → Output device |

---

## 9. 相关提交 / 运行记录

- `b14842f` feat(audio-friendly-names): 固化 HDMI/DP 数字口 output profile + 新增 USB 声卡友好名
- `401ca50` fix(xfce-audio-toolbar): 修 seeder 抹掉面板其它 applet 的致命 bug
- `8e436a4` 音频友好名 step3(双工 codec profile 固化)
- `5f44394` feat(ext): 新增 xfce-audio-toolbar

> 运行时 `wpctl` 手改(profile/默认)都是临时的;**要长期生效必须刷入含上述扩展的新镜像**。
