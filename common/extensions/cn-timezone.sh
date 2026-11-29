#!/usr/bin/env bash
#
# SPDX-License-Identifier: GPL-2.0
# Armbian build framework extension
#
# cn-timezone —— 出厂即中国时区（默认 Asia/Shanghai），与桌面/发行版/内核分支无关
#
# =============================================================================
#  为什么要单独成扩展
# -----------------------------------------------------------------------------
#  时区原先只由 rk35xx-chinese-desktop 顺手设置（执行器里的 `echo TZ > /etc/timezone`
#  + /etc/localtime 软链），而那个扩展自带三重闸门（见其 _rk_cn_should_run）：
#     · LINUXFAMILY 必须是 rk35xx | rockchip-rk3588
#     · BRANCH 必须是 vendor
#     · BUILD_MINIMAL=yes 时整体跳过
#  于是 aio-3288c、neardi-lz120 的无头 build.env，以及所有 minimal 镜像，出厂时区
#  都是 UTC —— `date` 差 8 小时，日志/录像/证书时间戳全错，而无人看得见。
#  用户要求「所有版本默认中国时区」，所以把它做成一个不挑板、不挑桌面的独立扩展，
#  由三条构建入口统一 add_ext，不再搭车中文桌面扩展。
#
#  做法：宿主侧直接写 ${SDCARD}/etc/timezone，并把 ${SDCARD}/etc/localtime 做成
#  指向 /usr/share/zoneinfo/<TZ> 的软链（Debian/Ubuntu 的惯例是绝对路径）。
#  chroot 里没有 PID 1，timedatectl 不可用，故不走它；tzdata 是 armbian rootfs 的
#  必备包，zoneinfo 文件不存在时只告警并保持原时区，绝不留下一个指向空文件的
#  /etc/localtime —— 那比 UTC 更难排查。
#
#  可移植性：只依赖 /usr/share/zoneinfo（tzdata），不碰任何硬件节点、不依赖 systemd
#  单元、与 X11/Wayland/是否中文桌面无关；Debian bookworm/trixie/forky、
#  Ubuntu jammy/noble/resolute 均适用。
#
#  配置：CN_TZ（默认 Asia/Shanghai），可在板卡 build.env 或命令行覆盖。
#  CN_TZ 未设时继承板级 RK_CN_TZ —— 本扩展的 hook 在 customize_image 阶段，比中文
#  桌面扩展（post_install_kernel_debs）更晚，不继承就会把 RK_CN_TZ 覆盖回上海。
#  与 ntp-boot-sync 的分工：本扩展只管【时区】这一静态值；每次开机强制 NTP 跳步
#  校时由 ntp-boot-sync 负责，两条一起装才等价于「时间既对又快」。
# =============================================================================

function post_armbian_repo_customize_image__cn_timezone() {
	local tz="${CN_TZ:-${RK_CN_TZ:-Asia/Shanghai}}"

	if [[ -z "${SDCARD:-}" || ! -d "${SDCARD}" ]]; then
		display_alert "Extension: ${EXTENSION}" "SDCARD 不可用，跳过时区设置" "warn"
		return 0
	fi

	# 值来自仓库内配置，但仍按白名单收一遍：这里要进 /etc/timezone 与软链目标，
	# 不接受空格、.. 与 glob（形如 Area/City 或 Area/Sub/Location）。
	if ! [[ "${tz}" =~ ^[A-Za-z][A-Za-z0-9_+-]*(/[A-Za-z][A-Za-z0-9_+-]*){1,2}$ ]]; then
		display_alert "Extension: ${EXTENSION}" \
			"CN_TZ/RK_CN_TZ='${tz}' 不像 Area/City 形式（拼错？），保持镜像原时区" "warn"
		return 0
	fi

	if [[ ! -f "${SDCARD}/usr/share/zoneinfo/${tz}" ]]; then
		display_alert "Extension: ${EXTENSION}" \
			"镜像里没有 /usr/share/zoneinfo/${tz}（tzdata 未装或拼错），保持原时区" "warn"
		return 0
	fi

	printf '%s\n' "${tz}" >"${SDCARD}/etc/timezone"
	ln -sfn "/usr/share/zoneinfo/${tz}" "${SDCARD}/etc/localtime"

	# 落地终验：两个文件都按预期就位才算成功
	if [[ "$(cat "${SDCARD}/etc/timezone")" == "${tz}" ]] &&
		[[ "$(readlink -f "${SDCARD}/etc/localtime")" == "${SDCARD}/usr/share/zoneinfo/${tz}" ]]; then
		display_alert "Extension: ${EXTENSION}" "时区已设为 ${tz}" "info"
		return 0
	fi

	display_alert "Extension: ${EXTENSION}" "时区落地校验失败（${tz}）" "err"
	return 1
}
