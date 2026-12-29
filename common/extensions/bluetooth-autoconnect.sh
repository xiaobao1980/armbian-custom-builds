#!/usr/bin/env bash
#
# SPDX-License-Identifier: GPL-2.0
# Armbian build framework extension
#
# bluetooth-autoconnect —— 出厂即带「蓝牙音频设备自动回连」守护
#
# =============================================================================
#  为什么需要这个扩展（188 板 neardi-lz200 Wayland r12 实测，2026-11-05）
# -----------------------------------------------------------------------------
#  症状：音箱配对/连接/播放都正常，但**冷启动后不会自动连回来** —— 开机 180s
#        全程 `Connected: no`、无 bluez sink、默认 sink 回落板载 es8388；
#        `journalctl -b -u bluetooth` 里连一次自动连接尝试都没有。
#  根因：BlueZ 只对 HID 类设备做 auto-connect；A2DP/HFP 音频设备必须由客户端
#        主动发起 `bluetoothctl connect`。GNOME 蓝牙面板也不会替你连。
#        这是 BlueZ 的既定行为，不是驱动/固件故障，也不是 Trusted 标志失效。
#  第二个坑（决定必须"常驻重试"而不是 oneshot）：开机早期 WirePlumber 还没
#        注册 A2DP profile，bluetoothd 会报
#        `a2dp-sink/source profile connect failed ... Protocol not available`；
#        本板实测开机 09:55:13 报该错，09:55:47（守护第 2 轮）才连上。
#        所以 systemd oneshot / 单次 connect 必然失败。
#
#  第三个坑（2026-11-25 在 207 板 neardi-lz120 实测出来）：授信门槛。原先要求
#        `Trusted: yes` 才补连，而 **GNOME 配对音频设备时不写 Trusted**（只有键鼠这类
#        HID 才自动授信），/var/lib/bluetooth 里那台 CM510 的记录连 Trust 键都没有。
#        于是重刷镜像重新配对之后，守护把它静默跳过 —— 症状是「手动 `bluetoothctl
#        connect` 一次就成、音频栈全活，但关开蓝牙后永远不回连」。188 那次验证之所以
#        通过，是那台音箱当时被授信过，这个洞一直在。
#
#  做法：在 rootfs 里装一个 bash 守护 + systemd service，enable 到
#        multi-user.target.wants（chroot 里没有 PID1，不能用 systemctl enable）。
#        守护每 20s 枚举「Paired 且音频类（Audio Sink/Source/Headset/Handsfree）」设备，
#        未连接则 connect（12s 超时；授信门槛用 REQUIRE_TRUSTED=1 可收紧回旧行为），
#        成功写 logger；常驻以便音箱任何时候开机/从别的主机会释放后都能接上。
#        没有配对设备时循环空转，开销可忽略；没有 bluetooth.service 时 unit
#        因 Requires 不成立而不启动，非蓝牙板也安全。
#
#  板上验证（188，trixie / BlueZ 5.82 / PipeWire）：
#    - 手动启用服务后 1s 自动回连，sink 与默认 sink 自动切到蓝牙；
#    - 冷启动 09:55:03 → 服务 09:55:12 → 09:55:47 `已自动回连`，
#      开机后 35s 起 8/8 采样全 Connected: yes；
#    - 手动 disconnect → t=3s no → t=28s yes（守护自愈）。
#
#  可移植性：脚本对 BlueZ 版本做了兜底（`devices Paired` 不可用时退回全版本
#      通用的 `devices`，由循环里的 Paired/音频类检查过滤），因此
#      noble / jammy / bookworm / trixie 都适用。守护只走 BlueZ D-Bus，
#      不打开任何硬件节点，与 SoC、板型、蓝牙芯片、X11/Wayland 会话、
#      是否自动登录均无关；唯一硬要求是 systemd + bluez。
#
#  第四个坑（2026-12-28 h96-m9 板实测，Armbian resolute / WirePlumber 0.5.13 /
#      PipeWire 1.6.2）：回连与 A2DP 都正常，但开机后**默认 sink 不回音箱**。
#      WirePlumber 的 find-selected-default-node.lua 给状态文件显式记忆
#      `default.configured.audio.sink` 所指节点 `30000+priority`，压倒一切优先级
#      排序；开机早期蓝牙还没连回，默认已被内置声卡占据并写进状态，之后蓝牙
#      即便 priority 更高（bluez 2010 > alsa 1000）也抢不回。因此守护回连成功后
#      要以桌面会话用户身份把默认钉回蓝牙的**真实** sink —— 注意 wpctl status
#      的 Sinks 列表里蓝牙那行常显示为 `Audio/Sink/Internal` 代理节点，对它
#      `wpctl set-default` 报 "not a device node"，必须从 pw-dump 解析
#      media.class=Audio/Sink 的 bluez_output 节点 id。
#
#  第五个坑（同板）：华为 CM510 被 BlueZ 认作 audio-headset，profile 卡在
#      headset-head-unit（CVSD 单声道），表现是「连上了但无声/薄声」；且 HFP
#      状态下输出节点被 mic-loopback filter 搅成 Internal 类。对策是随扩展装一份
#      WirePlumber conf.d：禁 autoswitch-to-headset-profile + A2DP profile 优先级
#      钉档（sbc_xq → sbc → headset-head-unit 兜底）。仅在镜像装有 wireplumber 时写入。
#
#  第六个坑（同板，2026-12-29 实测）：A2DP 立体声连上了，但**面板/守护调蓝牙
#      输出音量不起作用**（0.8→0.15 全程一样响），而同板 3.5mm 音量滑块正常。
#      根因是 PipeWire bluez5 后端默认 `bluez5.enable-hw-volume = true`：它把音量
#      当成"设备音量"记账、通过 AVRCP 绝对音量下发，不做逐样本软件增益；而 CM510
#      这类音箱虽在 AVRCP 里声称支持绝对音量（UUID 110c 做 TG）却根本不执行，
#      于是软件侧改了、扬声器实际输出纹丝不动（设 0 会走静音分支所以"无声"，
#      中间值全按满量程推给设备 → 听感无区别）。判据即"设 0 有声断、中间值无感"。
#      注意：这个键**不是** PipeWire 模块参数，在 pipewire.conf.d 里对
#      libpipewire-module-bluez5 写 args 不仅无效，还会因该 .so 在 1.6 已不存在
#      （bluez5 后端整体移入 SPA 插件 libspa-bluez5.so）而让 pipewire 报
#      `could not load mandatory module` 直接起不来——实测把整套桌面音频栈干挂过；
#      唯一有效挂载点是 WirePlumber 的 bluez 监控 —— 它用
#      `Conf.get_section_as_properties("monitor.bluez.properties")` 建 SpaDevice，
#      故须写进 /etc/wireplumber/wireplumber.conf.d：`monitor.bluez.properties = {
#      bluez5.enable-hw-volume = false }`。关掉后音量改回纯软件增益，全量程线性生效。
#      仅在镜像装有 wireplumber 时随本扩展写入（与 51-bluez-a2dp.conf 同段同判据）。
#
#  h96-m9 复验（2026-12-28，GNOME Wayland）：
#    - 冷启动约 45s 守护自动回连（首轮 `br-connection-unknown` 失败属预期，
#      20s 轮询后续轮成功），codec=sbc 无 CVSD；
#    - journal 见「已自动回连 → sudo -u 桌面用户钉默认」完整链路；
#    - 全程零人工干预：mpv 立体声流 output_FL > HUAWEI CM510:playback_FL。
#    - 2026-12-29 加装 51-bluez-sw-volume.conf 后复验：GNOME 面板拖滑条有听感、
#      10s 正弦播放中 wpctl set-volume 0.8→0.15→0.8→0.35→0.8 呈"响→轻→响→中→响"，
#      且 codec=sbc 立体声（非 headset 单声道）。
# =============================================================================

function post_armbian_repo_customize_image__bluetooth_autoconnect() {
	if [[ -z "${SDCARD:-}" || ! -d "${SDCARD}" ]]; then
		display_alert "Extension: ${EXTENSION}" "SDCARD 不可用，跳过蓝牙自动回连" "warn"
		return 0
	fi

	local bindir="${SDCARD}/usr/local/bin"
	local libdir="${SDCARD}/usr/local/lib"
	local unitdir="${SDCARD}/etc/systemd/system"
	local wantsdir="${unitdir}/multi-user.target.wants"
	mkdir -p "${bindir}" "${libdir}" "${unitdir}" "${wantsdir}"

	cat >"${bindir}/rk-bluetooth-autoconnect.sh" <<'BTAUTOCONNECT'
#!/usr/bin/env bash
# rk-bluetooth-autoconnect —— 自动回连已配对的蓝牙音频设备
#
# 背景：BlueZ 对 A2DP/HFP 音频设备不会主动回连（只有 HID 类有 auto-connect），
#       开机后必须由客户端发起 bluetoothctl connect。GNOME 面板也不会自动连。
# 策略：每 INTERVAL 秒枚举一次 Paired 且音频类的设备，未连接则尝试 connect；
#       常驻以便音箱任何时候开机、或从别的主机释放后都能自动接上（展厅/大屏场景）。
#       只碰音频类：HID（键鼠）BlueZ 自己会回连，交给它，免得守护抢着连非音频设备。
#       授信（Trusted）默认不作门槛 —— GNOME 配对音频设备不写 Trusted，见扩展头注释。
# 可选配置 /etc/rk-bluetooth-autoconnect.conf：
#       MACS="AA:BB:CC:DD:EE:FF"   # 限定设备，空=全部配对的音频设备
#       REQUIRE_TRUSTED=1          # 置 1 = 只连授信(Trusted)设备，退回旧行为
#       FAIL_LOG_INTERVAL=120      # 同一台设备回连失败最多这么多秒记一次
#       INTERVAL=20                # 轮询间隔（秒）
#       CONNECT_TIMEOUT=12         # 单次 connect 超时（秒）
#       SET_DEFAULT=0              # 置 0 = 回连后不再把默认 sink 钉回蓝牙
set -u
CONF=/etc/rk-bluetooth-autoconnect.conf
[ -r "$CONF" ] && . "$CONF"
INTERVAL=${INTERVAL:-20}
CONNECT_TIMEOUT=${CONNECT_TIMEOUT:-12}
REQUIRE_TRUSTED=${REQUIRE_TRUSTED:-0}
FAIL_LOG_INTERVAL=${FAIL_LOG_INTERVAL:-120}
SET_DEFAULT=${SET_DEFAULT:-1}
log() { logger -t rk-bt-autoconnect -- "$*"; }
declare -A LASTFAIL   # 各设备上次「回连失败」的时间戳，用于限频记日志

# 等 bluetoothd 就绪（最多 60s）
for _ in $(seq 1 30); do
    bluetoothctl show 2>/dev/null | grep -q 'Powered: yes' && break
    sleep 2
done
log "守护启动 interval=${INTERVAL}s timeout=${CONNECT_TIMEOUT}s"

while :; do
    if [ -n "${MACS:-}" ]; then
        DEVS="$MACS"
    else
        # `devices Paired` 过滤参数是较新 BlueZ 才有；老版本返回空/报错时
        # 退回全版本通用的 `devices`（循环里的 Paired+音频类检查会过滤）。
        # 这样同一份脚本在 noble / jammy / bookworm / trixie 都能用。
        DEVS=$(bluetoothctl devices Paired 2>/dev/null | awk '/^Device /{print $2}')
        [ -z "$DEVS" ] && DEVS=$(bluetoothctl devices 2>/dev/null | awk '/^Device /{print $2}')
    fi
    for mac in $DEVS; do
        st=$(bluetoothctl info "$mac" 2>/dev/null)
        printf '%s\n' "$st" | grep -q 'Paired: yes' || continue
        if [ "$REQUIRE_TRUSTED" = "1" ]; then
            printf '%s\n' "$st" | grep -q 'Trusted: yes' || continue
        fi
        printf '%s\n' "$st" | grep -qaE 'Audio Sink|Audio Source|Headset|Handsfree' || continue
        printf '%s\n' "$st" | grep -q 'Connected: yes' && continue
        out=$(timeout "$CONNECT_TIMEOUT" bluetoothctl connect "$mac" 2>&1)
        if printf '%s\n' "$out" | grep -aq 'Connection successful\|Connected: yes'; then
            log "已自动回连 $mac ($(printf '%s\n' "$st" | grep -a 'Name:' | head -1 | sed 's/^[[:space:]]*Name: //'))"
            # 回连后把默认 sink 钉回蓝牙：WirePlumber 的显式记忆（30000+priority）
            # 会压过优先级排序，蓝牙迟连时默认已被内置占据（见扩展头注释第四坑）。
            # 以桌面会话用户身份执行；无会话/无 PipeWire 时静默失败，无副作用。
            if [ "$SET_DEFAULT" = "1" ] && [ -x /usr/local/lib/rk-bt-setdefault.sh ] &&
                command -v sudo >/dev/null 2>&1; then
                for d in /run/user/*; do
                    u=$(basename "$d")
                    case "$u" in ''|*[!0-9]*) continue ;; esac
                    [ "$u" -ge 1000 ] || continue
                    sudo -u "#$u" XDG_RUNTIME_DIR="$d" DBUS_SESSION_BUS_ADDRESS="unix:path=$d/bus" \
                        bash /usr/local/lib/rk-bt-setdefault.sh >/dev/null 2>&1 && break
                done
            fi
        else
            # 音箱关着机时这行会反复触发，故按设备限频；不限频的话现场翻日志只看到一片失败
            now=$(date +%s)
            if (( now - ${LASTFAIL[$mac]:-0} >= FAIL_LOG_INTERVAL )); then
                LASTFAIL[$mac]=$now
                log "回连 $mac 未成功：$(printf '%s' "$out" | tr '\n\r' '  ' | tail -c 120)"
            fi
        fi
    done
    sleep "$INTERVAL"
done
BTAUTOCONNECT
	chmod 755 "${bindir}/rk-bluetooth-autoconnect.sh"

	# 回连成功后的「钉默认 sink」辅助脚本：由守护以桌面会话用户身份调用，
	# 需外部提供 XDG_RUNTIME_DIR。注意只认 media.class=Audio/Sink 的真实节点，
	# wpctl status 里显示的蓝牙行多为 Audio/Sink/Internal 代理，set-default 会被拒。
	cat >"${libdir}/rk-bt-setdefault.sh" <<'BTSETDEFAULT'
#!/bin/bash
# rk-bt-setdefault —— 把默认 sink 钉到蓝牙的真实输出节点（Audio/Sink 类）
: "${XDG_RUNTIME_DIR:?需要桌面会话环境}"
export XDG_RUNTIME_DIR
export DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"
ID=""
for _ in $(seq 1 15); do
  ID=$(pw-dump 2>/dev/null | python3 -c "
import sys, json
for o in json.load(sys.stdin):
    p = o.get('info', {}).get('props', {})
    if p.get('media.class') == 'Audio/Sink' and str(p.get('node.name','')).startswith('bluez_output'):
        print(o['id'])
        break
")
  [ -n "$ID" ] && break
  sleep 2
done
[ -n "$ID" ] && wpctl set-default "$ID"
BTSETDEFAULT
	chmod 755 "${libdir}/rk-bt-setdefault.sh"

	# A2DP 钉档：禁 HFP 自动切换 + profile 优先级（针对被 BlueZ 认作 audio-headset
	# 的音箱卡在 CVSD 单声道 profile 的场景，见扩展头注释第五坑）。
	# 未装 wireplumber 的镜像（server 档）不写，免得留无主配置。
	if [[ -d "${SDCARD}/usr/share/wireplumber" ]]; then
		local wpconf="${SDCARD}/etc/wireplumber/wireplumber.conf.d"
		mkdir -p "${wpconf}"
		cat >"${wpconf}/51-bluez-a2dp.conf" <<'BTA2DPCONF'
# 蓝牙音频钉档（bluetooth-autoconnect 扩展随装）：
#  1. 禁「通话活动自动切 HFP」—— headset-head-unit 是 CVSD 单声道，切过去就无声/薄声；
#  2. profile 优先级：A2DP 立体声（首选 LDAC 类 sbc_xq 命名位，实际按设备支持的
#     A2DP profile 命中），headset-head-unit 仅作兜底。
policy.bluetooth.autoswitch-to-headset-profile = false
device.profile.priority.rules = [
  {
    matches = [
      { "device.api" = "bluez5" },
    ]
    actions = {
      "update-props" = {
        priorities = [ "a2dp-sink-sbc_xq", "a2dp-sink", "headset-head-unit" ]
      }
    }
  },
]
BTA2DPCONF
		chmod 644 "${wpconf}/51-bluez-a2dp.conf"

		# 蓝牙软件音量（第六坑）：关 bluez5 硬件音量记账，音量改动变回软件增益。
		# 必须写在 WirePlumber 的 monitor.bluez.properties 节（bluez.lua 建 SpaDevice
		# 时读取）；写进 pipewire.conf.d 会让 pipewire 因加载不到模块直接起不来。
		cat >"${wpconf}/51-bluez-sw-volume.conf" <<'BTSWVOLUMECONF'
# 蓝牙软件音量（bluetooth-autoconnect 扩展随装）：
# PipeWire 1.6 的 bluez5 后端默认把蓝牙音量当设备(AVRCP)音量记账，不做软件增益；
# 遇声称支持 AVRCP 绝对音量却不执行的音箱（如华为 CM510），表现是调音量无听感。
# 关掉后全量程走软件增益，与 3.5mm 行为一致。
monitor.bluez.properties = {
  bluez5.enable-hw-volume = false
}
BTSWVOLUMECONF
		chmod 644 "${wpconf}/51-bluez-sw-volume.conf"
	fi

	cat >"${unitdir}/rk-bluetooth-autoconnect.service" <<'BTAUTOUNIT'
[Unit]
Description=Auto-reconnect paired Bluetooth audio devices
Documentation=https://github.com/xiaobao1980/armbian-custom-builds
After=bluetooth.service
Requires=bluetooth.service

[Service]
Type=simple
ExecStart=/usr/local/bin/rk-bluetooth-autoconnect.sh
Restart=always
RestartSec=10
Nice=10

[Install]
WantedBy=multi-user.target
BTAUTOUNIT
	chmod 644 "${unitdir}/rk-bluetooth-autoconnect.service"

	# chroot 里没有 PID 1，systemctl enable 不可用 → 直接建 wants 软链
	ln -sfn "/etc/systemd/system/rk-bluetooth-autoconnect.service" \
		"${wantsdir}/rk-bluetooth-autoconnect.service"

	# 可选配置模板：默认注释掉，守护用内置默认值
	if [[ ! -f "${SDCARD}/etc/rk-bluetooth-autoconnect.conf" ]]; then
		cat >"${SDCARD}/etc/rk-bluetooth-autoconnect.conf" <<'BTAUTOCONF'
# rk-bluetooth-autoconnect 可选配置（留空即用默认值）
# MACS="AA:BB:CC:DD:EE:FF"   # 只自动连指定设备；不填=所有已配对的音频设备
# REQUIRE_TRUSTED=0          # 置 1 = 只连授信(Trusted)设备（旧行为；GNOME 配对音频不写授信）
# INTERVAL=20                # 轮询间隔（秒）
# CONNECT_TIMEOUT=12         # 单次 connect 超时（秒）
# SET_DEFAULT=1              # 置 0 = 回连后不把默认 sink 钉回蓝牙
BTAUTOCONF
		chmod 644 "${SDCARD}/etc/rk-bluetooth-autoconnect.conf"
	fi

	# 落地终验：脚本可执行、unit 存在、enable 链接指向正确、钉默认脚本就位、
	# wireplumber 在场时两份 conf.d（A2DP 钉档 + 软件音量）都已写出
	if [[ -x "${bindir}/rk-bluetooth-autoconnect.sh" ]] &&
		[[ -x "${libdir}/rk-bt-setdefault.sh" ]] &&
		[[ -f "${unitdir}/rk-bluetooth-autoconnect.service" ]] &&
		[[ -L "${wantsdir}/rk-bluetooth-autoconnect.service" ]] &&
		[[ ! -d "${SDCARD}/usr/share/wireplumber" ||
			( -f "${wpconf}/51-bluez-a2dp.conf" && -f "${wpconf}/51-bluez-sw-volume.conf" ) ]] &&
		bash -n "${bindir}/rk-bluetooth-autoconnect.sh"; then
		display_alert "Extension: ${EXTENSION}" "蓝牙自动回连守护已装并 enable（开机自启，回连后自动钉默认 sink）" "info"
	else
		display_alert "Extension: ${EXTENSION}" "蓝牙自动回连守护落地校验失败" "err"
		return 1
	fi
	return 0
}
