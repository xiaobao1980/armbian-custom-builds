#!/usr/bin/env bash
#
# SPDX-License-Identifier: GPL-2.0
# Armbian build framework extension
#
# xfce-audio-toolbar —— XFCE(X11) 桌面顶部面板默认挂「音量 + 一键切输出」applet。
#
# 背景:
#   RK 板卡常是多出口(3.5mm / HDMI / DP),默认镜像的 XFCE 面板只有 systray +
#   actions,没有音量图标,用户想切输出或看音量只能开 pavucontrol,不直观。
#
# 为什么只用 xfce4-pulseaudio-plugin(不叠 pasystray):
#   板端实测 xfce4-pulseaudio-plugin 0.4.9 的右键菜单**本身**就带「Output ▸」设备
#   列表(strings 里有 DeviceMenuItem / pa_context_set_default_sink /
#   pulseaudio_menu_default_output_changed),左键拖音量、右键切 3.5/HDMI/DP、
#   「Audio Mixer…」开 pavucontrol 全都有。再挂 pasystray 只是第二个重复图标。
#
# 实现方式(不改全局默认 profile,幂等,只补一个 applet):
#   XFCE 面板插件由 xfconf 运行时管理(首次登录才落盘),构建期直接写 XML 会被
#   会话覆盖。因此这里落一个 autostart oneshot 脚本:用户首次进桌面时,若面板上
#   还没有 pulseaudio 插件就补到第一个面板末尾,并设 mixer-command=pavucontrol;
#   已有则跳过。全程只对 xfce 会话生效(脚本内 XDG_CURRENT_DESKTOP 自守卫)。
# =============================================================================

function extension_prepare_config__xfce_audio_toolbar() {
	# 上游 lib-extensions.sh 对「写进 ENABLE_EXTENSIONS 但 prepare 判不可用」的扩展
	# 是 exit_with_error 直接终止构建,不是跳过。故这里一律 return 0,真正的
	# 「仅 xfce 桌面」判断放在 post 里做(非 xfce 时 post 直接 return 0 空转)。
	return 0
}

function post_armbian_repo_customize_image__xfce_audio_toolbar() {
	if [[ -z "${SDCARD:-}" || ! -d "${SDCARD}" ]]; then
		display_alert "Extension: ${EXTENSION}" "SDCARD 不可用,跳过 XFCE 音频面板" "warn"
		return 0
	fi

	# 只服务 xfce 桌面:mate/cinnamon/lxqt 面板机制不同,xfconf seed 不适用
	if [[ "${BUILD_DESKTOP:-no}" != "yes" || "${DESKTOP_ENVIRONMENT:-}" != "xfce" ]]; then
		display_alert "Extension: ${EXTENSION}" "非 xfce 桌面,跳过" "debug"
		return 0
	fi

	# 1. 确保音量面板插件与混音器在镜像里(best-effort;缺了只 warn,不阻断构建)
	local pkg
	for pkg in xfce4-pulseaudio-plugin pavucontrol; do
		if chroot_sdcard "dpkg -s ${pkg}" >/dev/null 2>&1; then
			display_alert "Extension: ${EXTENSION}" "${pkg} 已在镜像内" "debug"
		else
			chroot_sdcard "DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends ${pkg}" \
				|| display_alert "Extension: ${EXTENSION}" "${pkg} 没装上:装机后 sudo apt-get install -y ${pkg}" "warn"
		fi
	done

	# 2. 落幂等 seed 脚本 + autostart oneshot
	local sbindir="${SDCARD}/usr/local/sbin" adir="${SDCARD}/etc/xdg/autostart"
	mkdir -p "${sbindir}" "${adir}"

	cat >"${sbindir}/rk-xfce-audio-panel.sh" <<'SEEDER'
#!/usr/bin/env bash
# 幂等确保 XFCE 顶部面板挂着「音量 + 切输出」的 pulseaudio 插件(autostart 调用)。
# 由 xfce-audio-toolbar 扩展落盘;只改 xfconf 里的面板配置,不碰音频后端/profile。
set -u
# 仅 xfce 会话才动(避免在其它 DE 的 autostart 里跑)
case "${XDG_CURRENT_DESKTOP:-}" in *Xfce*|*XFCE*) ;; *) exit 0 ;; esac
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
export LC_ALL=C
command -v xfconf-query >/dev/null 2>&1 || exit 0
# 等面板进程起来(autostart 可能早于 xfce4-panel),最多 ~15s
for _ in $(seq 1 30); do pgrep -x xfce4-panel >/dev/null 2>&1 && break; sleep 0.5; done
pgrep -x xfce4-panel >/dev/null 2>&1 || exit 0

CHAN=xfce4-panel
# 第一个面板 id(/panels 是数组;只取纯数字行,避开表头里的数字)
panel="$(xfconf-query -c "$CHAN" -p /panels 2>/dev/null \
	| sed -n 's/^[[:space:]]*\([0-9]\{1,\}\)[[:space:]]*$/\1/p' | head -1)"
panel="${panel:-1}"

# 读现有 plugin-ids(纯数字行),判断是否已挂 pulseaudio、systray 在哪
ids="$(xfconf-query -c "$CHAN" -p "/panels/panel-$panel/plugin-ids" 2>/dev/null \
	| sed -n 's/^[[:space:]]*\([0-9]\{1,\}\)[[:space:]]*$/\1/p')"
pid=""; systray=""
for id in $ids; do
	t="$(xfconf-query -c "$CHAN" -p "/plugins/plugin-$id" 2>/dev/null)"
	[ "$t" = "pulseaudio" ] && pid="$id"
	[ "$t" = "systray" ] && systray="$id"
done

if [ -z "$pid" ]; then
	# 新 id = 现有最大 plugin id + 1
	maxid="$(xfconf-query -c "$CHAN" -l 2>/dev/null | grep -oE '/plugins/plugin-[0-9]+' \
		| grep -oE '[0-9]+' | sort -n | tail -1)"
	pid="$(( ${maxid:-0} + 1 ))"
	xfconf-query -c "$CHAN" -p "/plugins/plugin-$pid" -s pulseaudio -t string --create 2>/dev/null
	# 音量插在 systray 之前(没有 systray 就放末尾),再整体写回 plugin-ids。
	# 关键:xfconf-query 的 -a 是 --force-array(强制成数组)不是 append!单值 -s
	# 会覆盖整个数组、抹掉其它 applet(板子实测踩过)。要「追加」只能拼出完整
	# 元素列表,每个元素配一组 -t int -s,一次覆盖成完整数组。
	newids=""; inserted=0
	for id in $ids; do
		[ -n "$systray" ] && [ "$id" = "$systray" ] && [ "$inserted" = 0 ] && { newids="$newids $pid"; inserted=1; }
		newids="$newids $id"
	done
	[ "$inserted" = 0 ] && newids="$newids $pid"
	argw=(); for v in $newids; do argw+=(-t int -s "$v"); done
	[ ${#argw[@]} -gt 0 ] && xfconf-query -c "$CHAN" -p "/panels/panel-$panel/plugin-ids" -n -a "${argw[@]}" 2>/dev/null
fi

# 无论新旧都补齐(幂等):mixer 走 pavucontrol、开多媒体键
xfconf-query -c "$CHAN" -p "/plugins/plugin-$pid/mixer-command" -s pavucontrol -t string --create 2>/dev/null
xfconf-query -c "$CHAN" -p "/plugins/plugin-$pid/enable-keyboard-shortcuts" -s true -t bool --create 2>/dev/null
exit 0
SEEDER
	chmod 755 "${sbindir}/rk-xfce-audio-panel.sh"

	cat >"${adir}/rk-xfce-audio-panel.desktop" <<'DESK'
[Desktop Entry]
Type=Application
Name=RK XFCE Audio Toolbar
Comment=Ensure the panel volume / output-switcher applet is present (idempotent)
Exec=/usr/local/sbin/rk-xfce-audio-panel.sh
Terminal=false
NoDisplay=true
X-GNOME-Autostart-Phase=Applications
X-GNOME-Autostart-enabled=true
Hidden=false
DESK
	chmod 644 "${adir}/rk-xfce-audio-panel.desktop"

	# 3. 落地校验
	local ok=1
	bash -n "${sbindir}/rk-xfce-audio-panel.sh" || ok=0
	[[ -x "${sbindir}/rk-xfce-audio-panel.sh" && -f "${adir}/rk-xfce-audio-panel.desktop" ]] || ok=0
	if [[ "${ok}" == 1 ]]; then
		display_alert "Extension: ${EXTENSION}" "XFCE 音频面板已装:首次登录自动挂音量/切输出 applet" "info"
	else
		display_alert "Extension: ${EXTENSION}" "XFCE 音频面板落地校验失败" "err"
		return 1
	fi
	return 0
}
