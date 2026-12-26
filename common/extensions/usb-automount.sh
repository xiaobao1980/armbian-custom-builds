#!/usr/bin/env bash
#
# SPDX-License-Identifier: GPL-2.0
# Armbian build framework extension
#
# usb-automount —— U盘/移动硬盘插上就挂载，拔掉自动卸载（面向无桌面镜像）
#
# =============================================================================
#  为什么需要这个扩展
# -----------------------------------------------------------------------------
#  服务器/NAS 档镜像没有桌面环境的卷管理器：GNOME Files、thunar-volman、KDE
#  Device Notifier 全都不存在，而 armbian 的 server/minimal rootfs 通常连 udisks2
#  的 D-Bus 会话都不跑。结果就是「U 盘插进板子完全没反应」——设备节点出现了
#  （/dev/sdb1），但没有任何东西去 mount 它。用户只能自己敲 mount，还要先判断
#  文件系统类型；exFAT/NTFS 更是连驱动都没装，硬 mount 只会报 unknown filesystem。
#  导数据、拷录像、离线备份是这类板子的日常动作，所以做成一条通用扩展。
#
#  移植自 openEuler/Armbian/Deepin 通用脚本 setup-usb-automount.sh，三处按构建期
#  现实改写：
#   1) 原脚本 `systemctl daemon-reload && systemctl enable` —— chroot 里没有 PID 1，
#      systemctl 直接失败。改为建 /etc/systemd/system/multi-user.target.wants/ 软链
#      （和 ntp-boot-sync / rk-audio-names 同一套路，本仓库既有做法）。
#   2) 原脚本把 uid=1000 写死。minimal 镜像可能根本没有 1000 这个用户（不建默认用户
#      时 /home 是空的），vfat 挂成一个不存在的属主 = 用户照样写不进去。改成运行期
#      现取 /home 下第一个真实用户的 uid/gid，取不到才退回 1000；也可用
#      /etc/default/usb-automount 显式指定。
#   3) 原脚本一条 `apt-get install ntfs-3g exfatprogs` 事务装全部：任一包在某个发行版
#      里改名/缺包（如 exfatprogs 在 jammy 之前叫 exfat-utils）就会整条失败 → 三个能力
#      一起没。改成先整批试、失败再逐包重试，装不上只 warn 不阻断构建。
#
#  落地内容（全部由本扩展写入镜像）：
#    · /usr/local/bin/usb-automount        —— udev 回调：挂载 / --remove 卸载
#    · /usr/local/bin/usb-automount-boot   —— 开机轮询补挂已插着的盘
#    · /etc/udev/rules.d/99-usb-automount.rules
#    · /etc/systemd/system/usb-automount-boot.service（+ multi-user.target.wants 软链）
#    · /etc/default/usb-automount          —— 挂载基路径/属主/等待秒数，装机后可改
#
#  行为：
#    · 挂载点 /mnt/usb[-标签]（标签经白名单清洗，只留字母数字 _ -，防注入路径）；
#      无标签时用 /mnt/usb；同盘多分区按各自标签自然分开；两个都没标签（或清洗后同名）
#      则自动改成 /mnt/usb-2、-3…，不让后挂的把先挂的遮在同一个挂载点下面。
#    · 分区就绪等待：慢盘/大移动硬盘 blkid 要转一会儿，最长等 USB_MOUNT_WAIT 秒
#      （默认 10，0.5s 一轮），超时只记日志不报错。
#    · 幂等：已挂载的分区再调一次直接退出 —— udev 冷插拔、开机服务、手工补挂
#      三条路径可以同时跑，不会互相踩。
#    · 系统盘保护：根分区所在整块盘（从 USB / SATA 启动的板子）不参与自动挂载，
#      避免把 / 或 /boot 再挂一遍、或把系统盘的其它分区当成数据盘。
#    · 只认物理挂在 USB 总线下的盘（sysfs 上溯找 bMaxPower，不看 ID_BUS）；eMMC/SD 卡
#      （mmcblk*）与内置 SATA/NVMe 一律不动 —— 那是系统盘常见的载体。
#    · 残留回收：每次进挂载助手（add / remove 两条路径）先 sweep_stale 一遍 —— 把 TARGET
#      在 /mnt/usb* 下但设备节点已消失的死挂载摘掉、空目录删掉。硬拔时 remove 事件可能
#      根本没派发，留下的记录会让下次插盘被「撞名让路」推到 /mnt/usb-2，看着像挂错了盘。
#    · 挂载/卸载实际发生在 pid1 的上下文：udev 规则只负责 `systemd-run --no-block` 把活儿
#      交给 systemd。systemd ≥ v254 的 udevd worker 带 PrivateMounts=yes + syscall 沙箱，
#      在 worker 里 mount() 直接 EPERM（resolute / systemd 259 板上实测），直调脚本会退化成
#      「日志说挂了、盘其实没挂」。详见第 3 步规则里的注释与实测记录。
#    · 队列限流：整盘 add 事件顺手把 blk-mq 的 nr_requests 压到 USB_MOUNT_QUEUE_DEPTH（默认 4）。
#      这条是为了绕 JMS583 一类 USB 桥片的深队列挂死，与挂载无关但同源同生命周期，故落在本扩展，
#      详见「已知坑：深队列会把桥片打进错误恢复循环」。
#
#  已知坑：深队列会把桥片打进错误恢复循环（cm3588-nas + JMS583 盒 + ADATA SX8200PNP 2TB 实测）
#  ---------------------------------------------------------------------------
#  同一块盘、同样的 P1~P9 压测，只改 blk-mq 在途命令数，结论完全相反：
#    · nr_requests=60（内核默认）走 hub：P3 持续写累计约 8GiB 处 30 条命令集体 DID_TIME_OUT，
#      内核反复 reset 整条链路，盘最后容量读成 0B，**必须物理断电**才恢复（authorized=0/1 和
#      软重启都不断 Vbus，试过全部无效）。
#    · nr_requests=60 直插板口：从第一个大直读就崩（O_DIRECT 读 4GiB 只用 11.3s→144.9s，
#      361.1 → 28.3 MB/s），`uas_eh_abort_handler` ×44、`Sense Key: Hardware Error`
#      `ASC=0x44`+厂商 `ASCQ=0x81`、块层真 I/O 错误 64 次，落在 sda2 起始的元数据区；
#      同期间 `uas_eh_device_reset_handler success` ×11 —— USB 侧能复位、命令仍报硬件错，
#      说明失败点在桥片↔NVMe 那一跳，不是板口供电不足（枚举、SuperSpeed、直写 183.5 MB/s 全正常）。
#    · nr_requests=4（盘经外接供电 hub）：P1~P9 全程零异常 dmesg，3000 个小文件 md5 与 1GiB
#      随机文件 sha256 在 5 轮模拟插拔后逐字节一致，SMART 媒体错误仍为 0。
#  代价很小：O_DIRECT 顺序写 178.8 vs 183.5 MB/s（2.5%）、顺序读 361.1 vs 377.8 MB/s（4.4%）。
#  所以默认开启限流；不想要就在 /etc/default/usb-automount 里把 USB_MOUNT_QUEUE_DEPTH 设 0。
#
#  安全：卸载先对单个设备 sync（限时 5 秒，卡住的 IO 不能拖住 udev 回调）再 `umount -l`
#  （懒卸载，占用时不阻断拔出流程）—— 少了 sync 这一步，正在写的时候拔出会把页缓存
#  留在内存里而日志仍显示「已卸载」。挂载带 nosuid,nodev，
#  不让 U 盘里的 setuid 程序或设备节点在板上生效。NTFS 用 remove_hiberfile 是因为
#  Windows 快速启动留下的休眠标志会让只读挂载/拒绝挂载，这是切系统的常态场景。
#
#  可移植性：只依赖 systemd + udev + util-linux(blkid/findmnt)，与 SoC/板型/内核分支/
#  发行版（Debian bookworm·trixie、Ubuntu jammy·noble·resolute）无关；与是否启用
#  中文桌面、是否启用 audio-friendly-names 也无关。桌面上同时跑 thunar-volman 时
#  会各挂各的（互不冲突，只是多一个挂载点），所以桌面入口默认不启用本扩展。
# =============================================================================

function post_armbian_repo_customize_image__usb_automount() {
	if [[ -z "${SDCARD:-}" || ! -d "${SDCARD}" ]]; then
		display_alert "Extension: ${EXTENSION}" "SDCARD 不可用，跳过 USB 自动挂载" "warn"
		return 0
	fi

	local unitdir="${SDCARD}/etc/systemd/system"
	local wantsdir="${unitdir}/multi-user.target.wants"
	local rulesdir="${SDCARD}/etc/udev/rules.d"
	mkdir -p "${SDCARD}/usr/local/bin" "${unitdir}" "${wantsdir}" "${rulesdir}" \
		"${SDCARD}/etc/default"

	# ---------------------------------------------------------------------
	# 1) 文件系统驱动 + 工具（best-effort，装不上只 warn）
	#    ntfs-3g   —— NTFS 读写（内核 ntfs3 在部分厂商内核里没编进来或只读）
	#    exfatprogs—— exFAT 的 fsck/mkfs；挂载多数靠内核 in-tree exfat（≥5.4）
	#    usbutils  —— lsusb，排查「插了没反应」时第一个要看的命令
	#    先整批装（快、依赖解算一次搞定），整批失败再逐包重试，这样日志能指出
	#    到底是哪个包在哪个发行版上缺失，而不是三条能力一起静默消失。
	# ---------------------------------------------------------------------
	local usb_pkgs=(ntfs-3g exfatprogs usbutils)
	local -a missing=()
	if ! chroot_sdcard "DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends ${usb_pkgs[*]}"; then
		display_alert "Extension: ${EXTENSION}" "整批安装 ${usb_pkgs[*]} 失败，改逐包安装并重试 apt-get update" "warn"
		chroot_sdcard "apt-get update -qq" || display_alert "Extension: ${EXTENSION}" "apt-get update 失败（源不通？），继续尝试已缓存的包" "warn"
		local one
		for one in "${usb_pkgs[@]}"; do
			if chroot_sdcard "dpkg -s ${one}" >/dev/null 2>&1; then continue; fi
			if ! chroot_sdcard "DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends ${one}"; then
				missing+=("${one}")
			fi
		done
	else
		# 整批成功也要按实际 dpkg 结果记 missing：镜像里已带的包不会重复装，缺的仍是缺
		local one
		for one in "${usb_pkgs[@]}"; do
			chroot_sdcard "dpkg -s ${one}" >/dev/null 2>&1 || missing+=("${one}")
		done
	fi
	if [[ "${#missing[@]}" -gt 0 ]]; then
		display_alert "Extension: ${EXTENSION}" "未装上的文件系统工具：${missing[*]} —— 对应格式会记 SKIP，装机后可 sudo apt-get install -y ${missing[*]} 补齐" "warn"
	fi

	# ---------------------------------------------------------------------
	# 2) 挂载助手（udev 回调）
	#    heredoc 用引号包住 = 构建期不展开，$dev/$mp 等留在镜像里运行期求值；
	#    构建期变量一律通过 /etc/default/usb-automount 落盘（见第 5 步）。
	# ---------------------------------------------------------------------
	cat >"${SDCARD}/usr/local/bin/usb-automount" <<'USBMOUNT'
#!/usr/bin/env bash
# usb-automount —— U盘/移动硬盘自动挂载助手（由 udev 规则 99-usb-automount.rules 调用）
#   usb-automount <内核设备名>        挂载（已挂载则直接退出 = 幂等）
#   usb-automount --remove <内核名>   卸载并清目录
# 任何失败都只写日志并以 0 退出：非 0 会把 systemd-run 起的临时 unit 标成 failed，
# 在 journal 里刷一片红字，而拔插本来不是用户能控制的事，不该污染开机日志。
set -u
LOG=/var/log/usb-automount.log
CONF=/etc/default/usb-automount
say() { printf '%s %s\n' "$(date '+%F %T')" "$*" >>"$LOG" 2>/dev/null || printf 'usb-automount: %s\n' "$*"; }

[ -r "$CONF" ] && . "$CONF"
BASE=${USB_MOUNT_BASE:-/mnt/usb}
WAIT=${USB_MOUNT_WAIT:-10}

# 属主：优先用配置里的显式值，否则取 /home 下第一个真实用户（minimal 镜像没建用户
# 时 /home 是空的 → 退回 1000，vfat/exfat/ntfs 接受任意数值属主，不会报错）。
if [ -z "${USB_MOUNT_UID:-}" ]; then
	for d in /home/*/; do
		[ -d "$d" ] || continue
		USB_MOUNT_UID=$(stat -c %u "$d" 2>/dev/null)
		[ -n "${USB_MOUNT_UID:-}" ] && break
	done
fi
USB_MOUNT_UID=${USB_MOUNT_UID:-1000}
USB_MOUNT_GID=${USB_MOUNT_GID:-$(id -g "${USB_MOUNT_UID%%[!0-9]*}" 2>/dev/null || echo 1000)}
[[ "$USB_MOUNT_UID" =~ ^[0-9]+$ ]] || USB_MOUNT_UID=1000
[[ "$USB_MOUNT_GID" =~ ^[0-9]+$ ]] || USB_MOUNT_GID="$USB_MOUNT_UID"

[ $# -ge 1 ] || exit 0

# 串行化：一块盘的几个分区会几乎同时派发多个 add/remove，而 systemd-run 起的临时 unit
# 之间没有顺序保证（旧写法由 udev worker 天然排队）。两个实例并发会在「撞名让路」那段里
# 互相看不见对方刚建的目录，结果把两块分区叠进同一个挂载点。拿一把全局锁，宁可排队不竞态。
if command -v flock >/dev/null 2>&1 && mkdir -p /run/lock 2>/dev/null; then
	exec 9>/run/lock/usb-automount.lock
	flock -w 30 9 || say "LOCK 等锁超过 30s，继续执行（多半有实例卡在 IO 上）"
fi

# 把还挂在 /mnt/usb* 上、但设备节点已经没了的「死挂载」摘干净，再顺手删掉没在挂载的空目录。
# 为什么需要：硬拔（直接断电、拔接口）时 remove 事件可能根本没派发，或派发时 umount 失败，
# 记录就留在 /proc/mounts 里指着一个不存在的 /dev/sdb1。下次插盘时「撞名让路」会把新盘
# 推到 /mnt/usb-2，看着像挂错了盘 —— 所以 add / remove 两条路径进来先清一遍。
# 只匹配 TARGET 以 $BASE 开头的条目，绝不碰系统挂载。
sweep_stale() {
	local src mp d
	while read -r src mp; do
		[ -n "$src" ] && [ -n "$mp" ] || continue
		[ -e "$src" ] && continue                # 设备还在 = 正常挂载，不动
		case "$mp" in
			"$BASE"|"$BASE"-*) ;;
			*) continue ;;
		esac
		if umount -l "$mp" 2>/dev/null; then
			say "CLEAN $src -> $mp 设备已消失，补卸载"
		else
			say "CLEAN $src -> $mp 补卸载未生效（多半内核已自行摘掉）"
		fi
		rmdir "$mp" 2>/dev/null
	done < <(findmnt -r -n -o SOURCE,TARGET 2>/dev/null)
	# 空目录兜底：挂载中途失败留下的、或上面卸载后刚变空的，有内容的绝不动
	for d in "$BASE" "$BASE"-*; do
		[ -d "$d" ] || continue
		findmnt -n -o TARGET "$d" >/dev/null 2>&1 && continue
		rmdir "$d" 2>/dev/null || true
	done
	return 0
}

sweep_stale

# ---- 卸载 ----
if [ "$1" = "--remove" ]; then
	[ $# -ge 2 ] || exit 0
	dev="/dev/$2"
	mp=$(findmnt -n -o TARGET "$dev" 2>/dev/null | head -1)
	if [ -n "$mp" ]; then
		# 先落盘再摘：umount -l 是懒卸载，挂载点先从目录树摘掉、等占用释放才真正断开，
		# 正在写的时候直接摘会把页缓存留在内存里。sync 只针对这一块设备，且限时 5 秒
		# —— 设备要是已经被拔走，sync 会卡在 IO 错误上，不能让它把这次回调挂住不放。
		if command -v timeout >/dev/null 2>&1; then
			timeout 5 sync "$dev" 2>/dev/null || say "REMOVE $dev sync 未完成（设备可能已断开）"
		else
			sync "$dev" 2>/dev/null || true
		fi
		# 按 TARGET 摘，不按 /dev/sdX 摘：remove 事件派发时设备节点多半已被内核删掉，
		# util-linux 拿源设备名去反查挂载点会失败，死挂载就一直赖在表里（216 板实测）。
		if umount -l "$mp" 2>/dev/null; then
			say "REMOVE $dev -> $mp 已卸载"
		elif umount -l "$dev" 2>/dev/null; then
			say "REMOVE $dev -> $mp 已卸载（按设备名兜底）"
		else
			say "REMOVE $dev -> $mp 卸载失败"
		fi
		rmdir "$mp" 2>/dev/null   # 目录空才删得掉，别的分区还挂在里面就保留
	else
		say "REMOVE $dev -> 本来就没挂载"
	fi
	sweep_stale                 # 整盘拔掉时父目录可能还留着别的残留，这里再收一遍
	exit 0
fi

# ---- 共用的拓扑判定 ----
# 分区的整盘名：/sys/class/block/sda1 -> sda。整盘（无分区表的「超级软盘」U 盘）没有父盘
# → 返回空让调用方跳过比较；否则它的 dirname 是 .../block，会得到字面量 "block"。
parent_of() {
	local p d
	p=$(readlink -f "/sys/class/block/$1" 2>/dev/null) || return 0
	d=$(basename "$(dirname "$p")" 2>/dev/null)
	[ -n "$d" ] && [ "$d" != "block" ] && printf '%s' "$d"
	return 0
}

# 这块盘（或分区）是不是挂在 USB 总线下，是就打印对应的 usb 设备名。
# ⚠️ 不能用 udev 的 ID_BUS 判：桥片自己决定往上报什么。JMS583 报 ID_BUS=usb，RTL9210 盒
#    把同一块 ADATA 报成 ID_BUS=ata（cm3588-nas @192.168.60.216 实测，2026-11-30），
#    按 ID_BUS 过滤会让整盒直接跳过挂载。sysfs 上溯找 bMaxPower 才是物理事实：内置
#    SATA/NVMe/eMMC 的祖先链上没有这个文件，且完全不依赖 udevdb 是否就绪。
#    分区节点也有 device 软链（指向同一个 SCSI 设备），所以盘和分区都能直接传进来。
usb_top() {
	local d
	d=$(readlink -f "/sys/class/block/$1/device" 2>/dev/null) || return 1
	while [ -n "$d" ] && [ "$d" != "/" ]; do
		[ -e "$d/bMaxPower" ] && { basename "$d"; return 0; }
		d=$(dirname "$d")
	done
	return 1
}

# ---- 队列限流 ----
# 只作用于整盘（分区节点没有 queue/ 目录），把 blk-mq 的标签池压到 USB_MOUNT_QUEUE_DEPTH。
# 为什么在这：JMS583 一类 USB 桥片在默认 60 深度下会把命令打进错误恢复循环，最后要物理断电
# 才能救回来；限到 4 之后同样的持续写/并发写/插拔全程零异常，O_DIRECT 吞吐只掉 2.5%~4.4%。
# 值只从 /etc/default/usb-automount 读，规则里不写死，改完重插即生效。
if [ "$1" = "--tune" ]; then
	[ $# -ge 2 ] || exit 0
	disk="${2#/dev/}"
	[ -e "/sys/block/$disk" ] || exit 0
	# 只限 USB 盘。开机补挂那边早期 udev 属性未必就绪，一旦落到系统盘上就是把
	# nr_requests 砍到 4 —— 判据走 sysfs（见 usb_top）。
	usb_top "$disk" >/dev/null || exit 0
	depth=${USB_MOUNT_QUEUE_DEPTH:-4}
	[[ "$depth" =~ ^[0-9]+$ ]] || depth=4
	[ "$depth" = "0" ] && exit 0
	qf="/sys/block/$disk/queue/nr_requests"
	# 整盘的 add 事件派发时 queue/ 目录可能还没建出来（块层注册晚于 device_add），写早了是
	# ENOENT —— 等它出现，最长 5 秒。
	for _ in $(seq 1 10); do
		[ -e "$qf" ] && break
		sleep 0.5
	done
	cur=$(cat "$qf" 2>/dev/null)
	if [ -z "$cur" ]; then
		say "TUNE $disk 没有 $qf（内核不支持？），跳过"
	elif [ "$cur" = "$depth" ]; then
		exit 0
	elif echo "$depth" >"$qf" 2>/dev/null; then
		say "TUNE $disk nr_requests $cur -> $depth"
	else
		# 有 IO 在途时内核可能拒绝改深度，只记不报错：下次插盘或开机补挂还会再试
		say "TUNE $disk 写 nr_requests=$depth 失败（当前 $cur）"
	fi
	exit 0
fi

# ---- 挂载 ----
dev="/dev/$1"
[ -b "$dev" ] || exit 0
findmnt -n "$dev" >/dev/null 2>&1 && exit 0   # 已挂载 = 幂等退出

# 总线闸门：udev 规则放宽成按 ID_PATH 匹配之后，这里必须自己再挡一道，否则任何 ID_PATH
# 里带 usb 的设备都会走到挂载分支。分区节点的 device 软链指向同一个父设备，正常一次就中；
# 兜一下整盘（超级软盘 U 盘无父盘）与个别驱动不给分区建 device 链的情况。
part="${1#/dev/}"
usb_top "$part" >/dev/null || usb_top "$(parent_of "$part")" >/dev/null || {
	say "SKIP $1 不在 USB 总线下"
	exit 0
}

# 系统盘保护：从 USB 启动的板子，根分区本身就在 USB 闸门的命中范围里 ——
# 不挡的话要么把 / 再挂一遍，要么把系统盘的第二个分区（往往是 armbian 的 boot 分区）
# 当数据盘挂出来。所以根分区所在整块盘一律跳过。
root_src=$(findmnt -n -o SOURCE / 2>/dev/null)
case "$root_src" in
	"$dev") say "SKIP $dev 是系统根分区"; exit 0 ;;
esac
if [ -n "$root_src" ]; then
	# 先 readlink -f：fstab 里根分区写成 UUID=/LABEL= 时 findmnt 会给 /dev/disk/by-uuid/xxx，
	# 直接按前缀取名字会拿不到 sda1，保护就会失效。
	root_real=$(readlink -f "$root_src" 2>/dev/null)
	root_base=${root_real##*/}
	here=$(parent_of "${1#/dev/}")
	sysroot=$(parent_of "$root_base")
	if [ -n "$root_base" ] && [ -n "$here" ] && [ "$here" = "$sysroot" ]; then
		say "SKIP $dev 属于系统盘 $here"
		exit 0
	fi
fi

# 分区就绪等待：慢盘/大移动硬盘 blkid 可能几秒才认出来
fstype=""
for _ in $(seq 1 $((WAIT * 2))); do
	fstype=$(blkid -o value -s TYPE "$dev" 2>/dev/null | head -1)
	[ -n "$fstype" ] && break
	sleep 0.5
done
if [ -z "$fstype" ]; then
	say "TIMEOUT $dev 等 ${WAIT}s 仍未识别出文件系统（未分区/未格式化/LUKS？）"
	exit 0
fi

label=$(blkid -o value -s LABEL "$dev" 2>/dev/null | tr -cd '[:alnum:]_-')
mp="${BASE}${label:+-$label}"
# 撞名让路：两个都没标签（或标签清洗后同名）的分区会算出同一个挂载点，而后一次
# mount 会把前一次遮在下面 —— 设备上看着还在，findmnt 里却只剩后面那块。
n=2
while findmnt -n -o TARGET "$mp" >/dev/null 2>&1; do
	mp="${BASE}${label:+-$label}-${n}"
	n=$((n + 1))
	[ "$n" -gt 10 ] && break
done

opts_rw="nosuid,nodev,uid=${USB_MOUNT_UID},gid=${USB_MOUNT_GID},umask=022"
margs=()
case "$fstype" in
	# ext/xfs/btrfs/f2fs 的属主记在文件系统里，挂载选项给不了 → 只加 nosuid,nodev
	ext4 | ext3 | ext2 | xfs | btrfs | f2fs) margs=(-o "nosuid,nodev") ;;
	# iocharset=utf8：不带的话 U 盘里的中文文件名会变成一串 ?，看着像丢了文件
	vfat | fat | fat32 | msdos) margs=(-o "iocharset=utf8,${opts_rw}") ;;
	# 内核 in-tree exfat（Linux 5.4+ 基本都有）直接挂；没编进去时 util-linux 会自己找
	# /sbin/mount.exfat-fuse，所以不必显式退回 fuse
	exfat) margs=(-o "$opts_rw") ;;
	# NTFS 同 exfat：装了 ntfs-3g 时 mount 按探测到的类型转发给 /sbin/mount.ntfs-3g，
	# 内核带 ntfs3 时也能直挂；两条都不通再走下面显式 -t ntfs-3g 的兜底
	ntfs) margs=(-o "$opts_rw") ;;
	swap | crypto_LUKS | isw_raid_member | LVM2_member | *)
		# 未知类型在这一步就退出：放在 mkdir 之前，才不会留下 /mnt/usb-XXX 的空目录
		say "SKIP $dev 文件系统 $fstype 不做自动挂载"
		exit 0 ;;
esac

mkdir -p "$mp" 2>/dev/null || { say "FAIL $dev 建挂载点 $mp 失败"; exit 0; }
# mount 的 stderr 不做重定向：udev 回调的输出会进 journal，排障时 `journalctl -u systemd-udevd`
# 直接能看到内核/驱动给的原话，比只写一行自制日志有用。
if ! mount "${margs[@]}" "$dev" "$mp"; then
	# remove_hiberfile：Windows 快速启动留下的 hiberfil.sys 会让 NTFS 拒绝读写挂载，
	# 而「U 盘在 Windows 和板子之间来回插」正是常态。只有这块需要显式指定类型。
	if [ "$fstype" != "ntfs" ] ||
		! mount -t ntfs-3g -o "remove_hiberfile,big_writes,${opts_rw}" "$dev" "$mp"; then
		say "FAIL $dev 挂载失败（$fstype -> $mp）"
		rmdir "$mp" 2>/dev/null   # 只删自己刚建的空目录，挂着的盘不受影响
		exit 0
	fi
fi
say "ADD $dev -> $mp ($fstype)"
exit 0
USBMOUNT
	chmod 755 "${SDCARD}/usr/local/bin/usb-automount"

	# ---------------------------------------------------------------------
	# 3) udev 规则：插入挂载 / 拔出卸载。
	#    ENV{ID_FS_TYPE}!="" 这条守卫很关键：整盘（无分区表的超级软盘除外）没有
	#    文件系统，不放行会让助手对着 /dev/sdb 白等 WAIT 秒。
	# ---------------------------------------------------------------------
	cat >"${rulesdir}/99-usb-automount.rules" <<'UDEVRULE'
# USB 存储自动挂载（由 armbian-custom-builds 的 usb-automount 扩展写入）
# 只认物理挂在 USB 总线下的盘（ID_PATH 里带 usb）：eMMC/SD（mmcblk*）与内置 SATA 一律不动，
# 那些通常是系统盘。为什么不用 ID_BUS：RTL9210 盒把 NVMe 报成 ID_BUS=ata，规则会整盒漏挂；
# ID_PATH 是从 root hub 数下来的物理拓扑，桥片伪造不了。助手内部还会再用 sysfs 复核一遍。
#
# ⚠️ 回调必须经 systemd-run 落到 pid1 的上下文，不能直接 RUN+="/usr/local/bin/usb-automount"：
#    systemd ≥ v254 起 systemd-udevd.service 带 PrivateMounts=yes 且挂在 syscall 沙箱里，
#    worker 里调 mount() 直接 EPERM，umount 也只作用在 worker 自己那份挂载命名空间副本上，
#    主机侧什么都看不到。cm3588-nas @192.168.60.216（Ubuntu resolute / systemd 259）实测：
#    worker 自述 ns=mnt:[4026533348] ≠ 主机 mnt:[4026531841]，在 worker 里挂 tmpfs 得到
#    「mount: /mnt/probe-ns: permission denied」—— 于是旧写法下日志写着 ADD 成功、盘其实
#    没挂上，拔出后死挂载还留在 /proc/mounts 里指着已消失的 /dev/sda2。
#    systemd-run 起的临时 unit 由 pid1 拉起，跑在主机命名空间、无沙箱，mount/umount 才真生效；
#    --no-block 让 RUN 立刻返回，不拖慢 udev 事件处理。
ACTION=="add", SUBSYSTEM=="block", ENV{ID_PATH}=="*-usb-*", ENV{ID_FS_TYPE}!="", \
	RUN+="/usr/bin/systemd-run --no-block --quiet /usr/local/bin/usb-automount %k"
ACTION=="remove", SUBSYSTEM=="block", ENV{ID_PATH}=="*-usb-*", \
	RUN+="/usr/bin/systemd-run --no-block --quiet /usr/local/bin/usb-automount --remove %k"

# 队列限流：整盘（DEVTYPE==disk）插上就把 blk-mq 的 nr_requests 压下来，深度值由助手从
# /etc/default/usb-automount 读，这里不写死。只作用于整盘是因为 queue/ 目录只在整盘下存在，
# 而分区事件会派发好几次，重复写同一个父盘既没必要也会把日志刷乱。
# 实测依据（同一块 2TB NVMe 装 JMS583 盒，@192.168.60.216）：默认 60 深度下从第一个大直读起
# 就 uas_eh_abort + Sense Key Hardware Error(ASC=0x44)，最后必须断电才能恢复；限到 4 之后
# P1~P9 全程零异常、md5/sha256 逐字节一致，O_DIRECT 吞吐只掉 2.5%~4.4%。
ACTION=="add", SUBSYSTEM=="block", ENV{DEVTYPE}=="disk", ENV{ID_PATH}=="*-usb-*", \
	RUN+="/usr/bin/systemd-run --no-block --quiet /usr/local/bin/usb-automount --tune %k"
UDEVRULE
	chmod 644 "${rulesdir}/99-usb-automount.rules"

	# ---------------------------------------------------------------------
	# 4) 开机补挂：已经插着的盘在冷插拔阶段可能因 blkid 未就绪而漏挂，
	#    这个 oneshot 兜底轮询；全部挂完立刻退出，最长 5 分钟。
	#    候选只取 sd*（分区 + 整盘），再用 sysfs 上溯确认物理在 USB 总线下面 —— 内置 SATA
	#    在 ARM 板上也叫 sda，不能靠名字判断，也不能靠 udev 的 ID_BUS（见挂载助手注释）。
	# ---------------------------------------------------------------------
	cat >"${SDCARD}/usr/local/bin/usb-automount-boot" <<'USBBOOT'
#!/usr/bin/env bash
# usb-automount-boot —— 开机补挂未挂载的 USB 分区（由 usb-automount-boot.service 调用）
# 挂完全部或超时即退出；失败不影响开机。
set -u
LOG=/var/log/usb-automount.log
ROUNDS=${USB_MOUNT_BOOT_ROUNDS:-60}
SLEEP=${USB_MOUNT_BOOT_INTERVAL:-5}

is_usb() {
	local d
	# 与挂载助手 usb_top 同一判据：从 sysfs 的 device 链往上找 bMaxPower。
	# 不用 udevadm 的 ID_BUS —— RTL9210 一类盒报 ata，会整盒漏挂；早期启动 udevdb 没就绪时
	# udevadm 还会拿不到属性，而 sysfs 节点在这已经在循环里用 glob 枚举出来了，不依赖 udev。
	d=$(readlink -f "/sys/class/block/$1/device" 2>/dev/null) || return 1
	while [ -n "$d" ] && [ "$d" != "/" ]; do
		[ -e "$d/bMaxPower" ] && return 0
		d=$(dirname "$d")
	done
	return 1
}

for _ in $(seq 1 "$ROUNDS"); do
	pending=0
	for sys in /sys/class/block/sd*; do
		[ -e "$sys" ] || continue                 # 一个 sd* 都没有时 glob 原样保留
		k=$(basename "$sys")
		# 整盘：这一轮只做队列限流，挂载交给分区。udev 的 add 回调是经 systemd-run 派发的，
		# 早期启动时 systemd 还没起来会丢事件，这里兜一遍（--tune 幂等，重复调不产生日志）。
		if [ ! -e "$sys/partition" ]; then
			is_usb "$k" && /usr/local/bin/usb-automount --tune "$k"
			continue
		fi
		findmnt -n "/dev/$k" >/dev/null 2>&1 && continue   # 已挂载（含根分区）跳过
		is_usb "$k" || continue                   # 内置 SATA 在 ARM 板上也叫 sda，得按总线过滤
		pending=1
		/usr/local/bin/usb-automount "$k"
	done
	[ "$pending" = 0 ] && exit 0                  # 本轮没有待处理项 = 全挂完了
	sleep "$SLEEP"
done
printf '%s BOOT-TIMEOUT 仍有未挂载的 USB 分区\n' "$(date '+%F %T')" >>"$LOG" 2>/dev/null || true
exit 0
USBBOOT
	chmod 755 "${SDCARD}/usr/local/bin/usb-automount-boot"

	cat >"${unitdir}/usb-automount-boot.service" <<'USBUNIT'
[Unit]
Description=Mount already-attached USB storage at boot
Documentation=https://github.com/xiaobao1980/armbian-custom-builds
After=local-fs.target systemd-udev-trigger.service
# 挂载助手用 blkid/findmnt，属于 util-linux；不显式声明也一定在它之后，
# 写上是为了 unit 文件自解释。

[Service]
Type=oneshot
RemainAfterExit=yes
# 让 USB_MOUNT_BOOT_ROUNDS / USB_MOUNT_BASE / USB_MOUNT_UID 这些 knob 对开机补挂同样生效；
# 前缀 - 表示文件不存在也不算失败。
EnvironmentFile=-/etc/default/usb-automount
ExecStart=/usr/local/bin/usb-automount-boot
TimeoutStartSec=6min

[Install]
WantedBy=multi-user.target
USBUNIT
	chmod 644 "${unitdir}/usb-automount-boot.service"

	# chroot 里没有 PID 1，systemctl enable 不可用 → 直接建 wants 软链
	ln -sfn "/etc/systemd/system/usb-automount-boot.service" \
		"${wantsdir}/usb-automount-boot.service"

	# ---------------------------------------------------------------------
	# 5) 可调参数落盘。构建期不猜属主 —— default-user 扩展与本扩展在
	#    post_armbian_repo_customize_image 里的执行顺序框架并不保证，所以挂载属主一律
	#    留给挂载助手运行期现取；这里只给基路径与等待秒数。
	# ---------------------------------------------------------------------
	cat >"${SDCARD}/etc/default/usb-automount" <<'USBCONF'
# usb-automount 可调项（改完不用重启，下次插盘即生效）
USB_MOUNT_BASE=/mnt/usb   # 挂载基路径，实际是 基路径[-卷标]
USB_MOUNT_WAIT=10         # 单个分区等待 blkid 认出文件系统的最长秒数
USB_MOUNT_QUEUE_DEPTH=4   # USB 整盘的 blk-mq 在途命令上限，0 = 保持内核默认（不限流）
# 上面这条是给 JMS583 一类桥片兜底的：默认 60 深度下持续写/大直读会把它们打进错误恢复循环，
# 最后只能物理断电。限到 4 实测 O_DIRECT 吞吐只掉 2.5%~4.4%。确认用不到就设 0。
# USB_MOUNT_UID=1000      # 留空则自动取 /home 下第一个真实用户；minimal 无用户时是 1000
# USB_MOUNT_GID=1000
USBCONF
	chmod 644 "${SDCARD}/etc/default/usb-automount"

	# ---------------------------------------------------------------------
	# 6) 落地终验
	# ---------------------------------------------------------------------
	local ok=1
	[[ -x "${SDCARD}/usr/local/bin/usb-automount" ]] || ok=0
	[[ -x "${SDCARD}/usr/local/bin/usb-automount-boot" ]] || ok=0
	[[ -f "${rulesdir}/99-usb-automount.rules" ]] || ok=0
	[[ -f "${unitdir}/usb-automount-boot.service" ]] || ok=0
	[[ -L "${wantsdir}/usb-automount-boot.service" ]] || ok=0
	bash -n "${SDCARD}/usr/local/bin/usb-automount" || ok=0
	bash -n "${SDCARD}/usr/local/bin/usb-automount-boot" || ok=0
	# 队列限流这条链路三处都得在：helper 里的分支、udev 规则、配置开关。少一处就是静默不限流。
	grep -q -- '--tune' "${SDCARD}/usr/local/bin/usb-automount" || ok=0
	grep -q -- '--tune' "${rulesdir}/99-usb-automount.rules" || ok=0
	grep -q 'USB_MOUNT_QUEUE_DEPTH' "${SDCARD}/etc/default/usb-automount" || ok=0
	if [[ "${ok}" != 1 ]]; then
		display_alert "Extension: ${EXTENSION}" "USB 自动挂载落地校验失败" "err"
		return 1
	fi

	display_alert "Extension: ${EXTENSION}" \
		"USB 自动挂载已装并 enable：插盘挂到 /mnt/usb[-卷标]，拔盘自动卸载，日志 /var/log/usb-automount.log" "info"
	return 0
}
