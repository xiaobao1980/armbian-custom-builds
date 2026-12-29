#
# SPDX-License-Identifier: GPL-2.0
# Armbian build framework extension
#
# rkmpp-mpv: 全局 RKMPP + mpv 硬件解码加速（X11 / Wayland 桌面，RK35xx / RK3588 vendor 内核）
#
# =============================================================================
#  v3 栈（与板端 192.168.50.105 验证通过的栈完全一致）
# -----------------------------------------------------------------------------
#  mpp(github/gitee jellyfin-mpp) -> rkrga(gitee jellyfin-rga，仅 gitee 有该分支)
#   -> ffmpeg-rockchip(github/gitee, 隔离 /usr/local/lib/ffmpeg-rkmpp)
#   -> mpv(官方主线 v0.41.0 + nyanmisaka/boogiepop rkmpp 后端补丁 mpp.patch)
#
#  源码 clone 策略（v3.1）：github 优先、gitee 兜底，每个源重试 5 次。
#  - CI (GitHub Actions) github 原生可达，避开 gitee 大仓库 early EOF：
#      error: RPC failed; curl 56 GnuTLS recv error (-110) / fatal: early EOF
#  - 板上 github 被封时自动回落 gitee（已验证）。
#  - rga 的 jellyfin-rga 分支仅在 gitee 维护，故只走 gitee + 重试。
#
#  关键事实：mpv 官方 v0.41.0 主线 video/out/hwdec/ 只有 drmprime 帧格式后端，
#  不含 rkmpp 解码后端（无 hwdec_rkmpp.c）。github.com/nyanmisaka/mpv 不存在(404)，
#  其 rkmpp 工作以补丁形式落在本扩展自带 assets/rkmpp-mpv/mpp.patch（PATCH 2/3
#  作者即 nyanmisaka）。对官方 v0.41.0 应用该补丁 == 获得 fork 同款原生 rkmpp 后端
#  （--hwdec=rkmpp 可用，h264_rkmpp/hevc_rkmpp/vp9_rkmpp/av1_rkmpp 等驱动后端）。
#
#  本扩展自带 assets（与 boards/h96s/mpv-rkmpp/ 同源，提交时一并纳入版本控制）：
#    assets/rkmpp-mpv/rk35xx-rkmpp-mpv-build.sh  —— v3 一键编译脚本
#    assets/rkmpp-mpv/mpp.patch                  —— rkmpp 后端补丁
#    assets/rkmpp-mpv/verify-rkmpp-image.sh      —— 烧卡后一键校验脚本
#    assets/rkmpp-mpv/mkdeb-rkmpp-stack.sh       —— deb 打包器（跨发行版/跨架构重编用）
#    assets/rkmpp-mpv/prebuilt/*.deb             —— 预编译栈（CI 用，非必需）；
#       resolute 新链为两包：rkmpp-stack_*（栈）+ mpv-rkmpp_*（mpv 主程，Depends 锁同版本）
#
#  两条安装路径（v3.5）：
#    A. 预编译 deb（默认）: CI 6h 上限装不下 qemu 源码编译，秒级安装 + apt 自动补运行库。
#       由 workflow 用 `gh release download` 放到 assets/prebuilt/ 下（resolute 链在
#       rkmpp-deb-scaffold 仓发布）。
#       **仅当包的 build-info 与目标 ARCH/发行版一致才使用**（跨发行版/跨架构必须重编，
#       不符即自动转 B，避免在 noble/bookworm 上装 trixie 包导致依赖爆炸）。
#    B. 源码编译（回退）: RKMPP_MPV_PREBUILT=no，或 deb 缺失/校验失败/发行版架构不符时触发。
#       板上（8 核原生）走这条，全程约 20-45 分钟。重编后可 RKMPP_MPV_PACK_DEB=yes
#       让脚本按当前发行版/架构重打 deb（/root/debs/），用于发布新平台的预编译包。
#
#  生效条件（全局, 所有 vendor 内核 Rockchip 板）:
#    * BRANCH=vendor 且 LINUXFAMILY=rk35xx / rockchip-rk3588（BSP 内核带 rkmpp 驱动）
#    * 非 minimal 镜像
#    * ARCH=arm64
#
# =============================================================================
#  与 chromium-rkmpp.sh 的关系（2026-11-02 重构后）
# -----------------------------------------------------------------------------
#  本扩展负责 **mpv 这半边**：自编译 mpv/ffmpeg-rockchip（/usr/local 隔离 + rpath，
#  drm_prime 零拷贝）+ 桌面会话适配（X11 强制 / Wayland 不强制）+ CMA 兜底。
#  同一份 mpv 二进制同时带 x11 与 wayland 后端；mpv.conf 不写死 gpu-context，
#  vo=gpu 按会话自动选 egl-x11 或 wayland。rkmpp 硬件解码后端在两种会话下一致生效。
#  网页视频硬解由 chromium-rkmpp.sh 负责（PPA + pin 1002 + chromium 132/126+rkmpp）。
#
#  两者**互不排斥，也不需要任何开关**：chromium-rkmpp 只碰 apt 源与 chromium、
#  不做整机 dist-upgrade，因此不会动本扩展依赖的系统库（libplacebo/libass/libdav1d）。
#  X11 镜像同时写进 ENABLE_EXTENSIONS 即为「一块板两件事都要」：
#    本地 4K 零拷贝播放(mpv) + 网页视频硬解(chromium)。
#
#  旧的 mesa-vpu.sh 选路 / 让位 / RKMPP_DUAL_STACK 双栈机制已整体废弃：
#  那是为了绕开老 mesa-vpu 的 `dist-upgrade --allow-downgrades`（会换掉 mpv 动态
#  依赖的库版本 → 构建 success 但播放器报废）。现在那个动作已被删除，互斥理由消失。
#
#  唯一保留的让位是 **jammy**：mpv 0.41 硬依赖 libplacebo >= 6.338.2，jammy 自带 4.x，
#  自编译必失败（脚本会 exit 1 中止镜像构建）。jammy 上本扩展直接跳过并提示：
#  网页硬解仍由 chromium-rkmpp 提供，本地播放走发行版 mpv（软解）。
# =============================================================================
#
#  可选环境变量:
#    RKMPP_MPV_SKIP_BUILD=yes  跳过源码编译（仅做 X11 强制 + CMA 兜底，用于快速验证）
#
#  落盘内容:
#    1. /usr/local/bin/mpv                —— v0.41.0 + rkmpp 后端（rpath 链 ffmpeg-rkmpp）
#    2. /usr/local/lib/ffmpeg-rkmpp/      —— 隔离的 ffmpeg-rockchip（含 *_rkmpp 解码器）
#    3. /etc/mpv/mpv.conf                 —— hwdec=rkmpp（零拷贝；缺 egl-x11 的板改 rkmpp-copy）
#    4. /etc/udev/rules.d/99-mpp.rules    —— mpp_service 0666
#    5. /boot/armbianEnv.txt              —— extraboardargs=cma=512M，并删掉 extraargs 里
#                                          family 模板自带的 cma=256M（cmdline 只留一个 cma=；
#                                          4K 流畅前提，首启即生效）
#    6. 桌面会话强制 X11（gdm3/sddm）+ modesetting TearFree
# =============================================================================

# jammy 无法自编译 mpv —— 唯一保留的「跳过」判定
#
# mpv 0.41 硬依赖 libplacebo >= 6.338.2（jammy 4.x / bookworm 5.229 都不满足），
# 自带构建脚本在 libplacebo 版本检查处会 exit 1 主动中止（故意的：不交付硬解失效的镜像）。
# 已在 线上验证可行的发行版：trixie 7.349 ✓ / noble 6.338.2 ✓。
#
# jammy 上网页硬解仍由 chromium-rkmpp.sh 提供（PPA chromium 126+rkmpp）；
# 本地播放只能走发行版 mpv（软解）。要 mpv 硬解请改 RELEASE=noble|trixie。
function _rkmpp_mpv__cannot_build_mpv() {
	[[ "${RELEASE:-}" == "jammy" ]] && return 0
	return 1
}

# CMA 收敛到 **extraboardargs 一个来源**：写 cma=<want> 进 extraboardargs，并删掉
# extraargs 键里的 cma=（rk35xx family 的 config/bootenv/rk35xx.txt 模板自带
# extraargs=cma=256M）。
# 为什么两条不能并存：boot.cmd 拼的是 "... ${extraargs} ${extraboardargs}"，而 Linux 的
# cma= **取最后一次出现** —— 镜像里因此挂着 `cma=256M cma=512M`（cm3588-nas 实测 cmdline
# 即是，dmesg "Reserved 512 MiB"）。生效值 512M 全靠模板的拼接顺序，是巧合不是设计：
# 顺序或模板一变就静默退回 256M，而现场只能靠开机 cat /proc/cmdline 才发现。
# 与 chroot 内 rk35xx-rkmpp-mpv-build.sh、板端 /usr/local/sbin/set-cma.sh 三处语义一致 ——
# 三处写法一旦分叉，最后一次写入者决定实际生效值，排查时只能靠开机后 cat 才发现。
#   · 已含 cma=<want>            → 不动 extraboardargs（extraargs 的清理照做，见上）
#   · 有 cma=<其它>M             → 就地替换数值，同行其它参数原样保留
#   · 有 extraboardargs 但无 cma → 追加到该行末尾
#   · 完全没有 extraboardargs    → 末尾新写一行
# 出现多行同名键时（历史版本 `sed '1i'` 前插留下的），把它们全部改写成同一个合并结果：
# boot 脚本按最后一次取值，留下内容不一致的两行等于让生效值取决于行序。
function _rkmpp_mpv__strip_extraargs_cma() {
	local f="$1" tmp
	tmp="$(mktemp)"
	# 逐词删掉 cma=<值>，同行其它参数原样保留；**所有** extraargs 行一起处理，
	# 免得「只改最后一行」把上一行的 256M 留在文件里继续参与拼接。
	# 不做「先检测有没有 cma」的判断：判据只能看最后一行，多行残留时会漏掉前面的，
	# 而这里幂等性由「转换后与原文件比对」保证 —— 没变化就不回写。
	awk '
		function drop_cma(line, key,   v, n, i, parts, out) {
			v = substr(line, length(key) + 2)   # +2 = 跳过 "key=" 本身
			n = split(v, parts, /[ \t]+/)
			out = ""
			for (i = 1; i <= n; i++)
				if (parts[i] != "" && parts[i] !~ /^cma=/)
					out = out (out == "" ? "" : " ") parts[i]
			return key "=" out
		}
		/^extraargs=/ { print drop_cma($0, "extraargs"); next }
		{ print }
	' "$f" > "${tmp}"
	if cmp -s "${tmp}" "$f"; then
		rm -f "${tmp}"
		return 1
	fi
	cat "${tmp}" > "$f"
	rm -f "${tmp}"
	return 0
}

function _rkmpp_mpv__merge_cma() {
	local f="$1" want="${2:-512M}" cur new tmp
	[[ -f "$f" ]] || { display_alert "Extension: ${EXTENSION}" "$f 不存在，跳过 CMA 设置" "warn"; return 0; }

	# ① 先清 extraargs 的 cma=（在 extraboardargs 的「已达标就早退」之前，否则老镜像里
	#    那行 256M 永远没机会被去掉 —— 重复构建也幂等：清过就返回 1、不再动文件）
	if _rkmpp_mpv__strip_extraargs_cma "$f"; then
		display_alert "Extension: ${EXTENSION}" "已删除 extraargs 里的 cma=（family 模板自带的 256M），CMA 统一由 extraboardargs 提供" "info"
	fi

	# ② 再看 extraboardargs 键自己的值（grep 锚定行首，注释行与其它键一概不算命中）
	cur="$(grep -E '^extraboardargs=' "$f" | tail -1 || true)"
	cur="${cur#extraboardargs=}"

	if [[ "${cur}" == *"cma=${want}"* ]]; then
		display_alert "Extension: ${EXTENSION}" "extraboardargs 已含 cma=${want}，无需改动" "info"
		return 0
	fi

	if [[ -n "${cur}" ]]; then
		if [[ "${cur}" =~ cma=[0-9]+M ]]; then
			new="$(printf '%s' "${cur}" | sed -E "s/cma=[0-9]+M/cma=${want}/")"
		else
			new="${cur} cma=${want}"
		fi
	else
		new="cma=${want}"
	fi

	if grep -qE '^extraboardargs=' "$f"; then
		tmp="$(mktemp)"
		# 用 ENVIRON 传值而不是把 ${new} 拼进 sed 替换式：new 的内容来自文件本身，
		# 里面若出现 & 或 | 会被 sed 当成特殊记号，把好端端的启动参数改坏。
		CMA_LINE="extraboardargs=${new}" awk '{ if ($0 ~ /^extraboardargs=/) print ENVIRON["CMA_LINE"]; else print }' "$f" > "${tmp}"
		cat "${tmp}" > "$f"
		rm -f "${tmp}"
	else
		printf 'extraboardargs=%s\n' "${new}" >> "$f"
	fi
	display_alert "Extension: ${EXTENSION}" "已写入 extraboardargs=${new}（开机生效）" "info"
	return 0
}

# ---- 预编译 deb 的 librockchip-mpp1：jammy/noble 上必须先有 rockchip-multimedia PPA ----
# ⚠️ librockchip-mpp1 在 Ubuntu 上的**唯一来源**就是 ppa:liujianfeng1994/rockchip-multimedia
#   （与 chromium-rkmpp 同一个 PPA）：Ubuntu 官方 noble/jammy 的 main/universe/multiverse
#   都不发布它（packages.ubuntu.com/noble/librockchip-mpp1 → "No such package."，
#   Launchpad 的 noble/arm64 publishing history 为空），armbian configng 也不提供。
#   而扩展顺序里 rkmpp-mpv 在 chromium-rkmpp 之前，轮到本函数时源表里还没有 PPA，
#   apt 于是判「rkmpp-stack : Depends: librockchip-mpp1 but it is not installable」，
#   整条预编译快路径退化成源码编译（run 45002511595：09:00:24 失败 → 白烧 3 小时）。
#   这里只负责「源在、依赖可解」；pin 与装包仍归 chromium-rkmpp，两边判据一致不会重复加。
#   Debian（trixie/bookworm/…）没有这个 PPA，其预编译包 Depends 里也没这条记账 → 跳过。
#   📌 已知副作用（有意接受）：PPA 的 librockchip_mpp.so.1 落在 /usr/lib/<multiarch>，
#   ld.so 路径优先级高于包自带的 /usr/local/lib 那份，桌面镜像运行时仍用 PPA 版 mpp。
function _rkmpp_mpv__ensure_mpp_ppa() {
	[[ "${RELEASE:-}" =~ ^(jammy|noble)$ ]] || return 0
	if compgen -G "${SDCARD}/etc/apt/sources.list.d/*liujianfeng1994*rockchip*" >/dev/null 2>&1 ||
		grep -qs "liujianfeng1994/rockchip-multimedia" "${SDCARD}/etc/apt/sources.list" 2>/dev/null; then
		display_alert "Extension: ${EXTENSION}" "rockchip-multimedia PPA 已在源里，复用（librockchip-mpp1 可解）" "info"
		return 0
	fi
	if do_with_retries 3 chroot_sdcard add-apt-repository ppa:liujianfeng1994/rockchip-multimedia --yes --no-update; then
		display_alert "Extension: ${EXTENSION}" "为预编译 rkmpp-stack 的 librockchip-mpp1 补加 rockchip-multimedia PPA" "info"
		return 0
	fi
	display_alert "Extension: ${EXTENSION}" "rockchip-multimedia PPA 加不上：预编译包依赖无解，将回退源码编译" "warn"
	return 0
}

# 从预编译 deb 读其构建发行版：build-info 在 rkmpp-stack 或 mpv-rkmpp 两处之一，
# 键名老包用 DISTRO_CODENAME=、scaffold 新包用 DISTRO=，都认；读不到回空串。
function _rkmpp_mpv__deb_distro() {
	local deb="$1" bi d
	bi="$(dpkg-deb --fsys-tarfile "${deb}" 2>/dev/null \
		| tar -xO -P ./usr/local/share/rkmpp-stack/build-info ./usr/local/share/mpv-rkmpp/build-info 2>/dev/null || true)"
	d="$(printf '%s\n' "${bi}" | sed -n 's/^DISTRO_CODENAME=//p' | head -1)"
	[[ -n "${d}" ]] || d="$(printf '%s\n' "${bi}" | sed -n 's/^DISTRO=//p' | head -1)"
	printf '%s' "${d}"
}

function extension_prepare_config__rkmpp_mpv() {
	# 仅 vendor 内核 + Rockchip rk35xx/rk3588 家族（BSP 内核才带 rkmpp/RGA 驱动）
	if [[ ! ( "${LINUXFAMILY}" =~ ^(rk35xx|rockchip-rk3588)$ && "${BRANCH}" == "vendor" ) ]]; then
		display_alert "Extension: ${EXTENSION}" "needs vendor kernel on rk35xx/rk3588, skipping" "warn"
		return 0
	fi

	# minimal 镜像跳过
	if [[ "${BUILD_MINIMAL}" == "yes" ]]; then
		display_alert "Extension: ${EXTENSION}" "skip installation in minimal images" "warn"
		return 0
	fi

	# jammy 编译不出 mpv 0.41（libplacebo 4.x）：显式跳过并说清楚另一半在哪
	if _rkmpp_mpv__cannot_build_mpv; then
		display_alert "Extension: ${EXTENSION}" \
			"skip: ${RELEASE} 自带 libplacebo < 6.338.2，mpv 0.41 无法编译。网页硬解仍由 chromium-rkmpp 提供；本地播放走发行版 mpv（软解）。要 mpv 硬解请改 RELEASE=noble|trixie" "warn"
		return 0
	fi

	# 预检：libplacebo >= 6.338.2 是 mpv 0.41 的硬依赖，自带的 rk35xx-rkmpp-mpv-build.sh
	# 在版本不足处会 exit 1（故意中止，避免交付硬解失效的镜像）。已知不满足的发行版
	# 在这里就喊出来，省掉 2-3 小时后才变红。
	#   对照: trixie 7.349 ✓ / noble 6.338.2 ✓ / bookworm 5.229 ✗ / jammy ✗(上面已跳过)
	case "${RELEASE}" in
		bookworm | bullseye | buster | focal)
			display_alert "Extension: ${EXTENSION}" \
				"${RELEASE} 自带 libplacebo < 6.338.2: mpv 自编译会在 libplacebo 检查处中止镜像构建。请改 RELEASE=trixie|noble，或设 RKMPP_MPV_SKIP_BUILD=yes 只做 CMA/X11 兜底(无硬解栈)" "warn"
			;;
	esac

	display_alert "Extension: ${EXTENSION}" "RKMPP + mpv v3 stack (X11/Wayland, native rkmpp backend) enabled for ${LINUXFAMILY}/${BRANCH}" "info"
	return 0
}

function post_install_kernel_debs__rkmpp_mpv() {
	# 条件与 prepare 阶段一致
	if [[ ! ( "${LINUXFAMILY}" =~ ^(rk35xx|rockchip-rk3588)$ && "${BRANCH}" == "vendor" ) ]]; then
		return 0
	fi
	if [[ "${BUILD_MINIMAL}" == "yes" ]]; then
		return 0
	fi
	# 与 extension_prepare_config 同一跳过判定（此处再判一次是硬保险：
	# 即使 prepare 阶段被跳过，也不能白跑 40 分钟编译再让构建脚本 exit 1）
	if _rkmpp_mpv__cannot_build_mpv; then
		return 0
	fi

	# ---- 0.5 会话类型判定（X11 / Wayland）----
	# X11 镜像：强制 gdm3/sddm 走 X11 + modesetting TearFree（rkmpp 零拷贝基线）。
	# Wayland 镜像：*不* 强制 X11（否则把整个 Wayland 镜像变成 X11），mpv.conf 用
	#   vo=gpu 自动选 wayland 上下文；rkmpp 后端在 Wayland 下同样生效。
	# 默认值 x11（向后兼容 X11 工作流）。Wayland 工作流通过 userpatches/.rkmpp-mpv.env
	# 写入 RKMPP_MPV_SESSION=wayland 告知（文件通道，规避 compile.sh 的 sudo 环境白名单
	# 丢变量问题，见 chromium-rkmpp 同款做法）。
	local RKMPP_MPV_SESSION="${RKMPP_MPV_SESSION:-}"
	if [[ -z "${RKMPP_MPV_SESSION}" && -f "${SRC}/userpatches/.rkmpp-mpv.env" ]]; then
		RKMPP_MPV_SESSION="$(. "${SRC}/userpatches/.rkmpp-mpv.env" 2>/dev/null; printf '%s' "${RKMPP_MPV_SESSION:-}")"
	fi
	RKMPP_MPV_SESSION="${RKMPP_MPV_SESSION:-x11}"
	if [[ "${RKMPP_MPV_SESSION}" != "wayland" ]]; then
		RKMPP_MPV_SESSION="x11"
	fi
	display_alert "Extension: ${EXTENSION}" "session target: ${RKMPP_MPV_SESSION}" "info"

	# ---- 0. 定位扩展自带 assets（v3 脚本 + mpp.patch）----
	# BASH_SOURCE[0] 指向本扩展文件；assets 置于同级的 rkmpp-mpv/ 子目录。
	local SCRIPT_DIR ASSET_DIR
	SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
	ASSET_DIR="${SCRIPT_DIR}/rkmpp-mpv"
	if [[ ! -f "${ASSET_DIR}/rk35xx-rkmpp-mpv-build.sh" || ! -f "${ASSET_DIR}/mpp.patch" ]]; then
		# assets 是扩展自带、随 sync-board-to-build.sh 一起进 build 树的 —— 缺文件说明
		# 构建树本身不完整（漏同步/被裁减），不是「可选功能缺失」。此时若只打个 err 再
		# return 0，交付的就是一张**没有硬解但构建成功**的镜像，与下面 chroot 编译失败
		# 故意 exit 1 的既定策略自相矛盾（run 40562290671 / 40589991000 就是这么伪装成功的）。
		if [[ "${RKMPP_MPV_SKIP_BUILD:-no}" == "yes" ]]; then
			display_alert "rkmpp-mpv assets missing at ${ASSET_DIR}; RKMPP_MPV_SKIP_BUILD=yes, skipping whole stack" "${EXTENSION}" "warn"
			return 0
		fi
		display_alert "rkmpp-mpv assets missing at ${ASSET_DIR}; aborting image build instead of shipping a silently rkmpp-less image (确认只要桌面、不要硬解栈时设 RKMPP_MPV_SKIP_BUILD=yes)" "${EXTENSION}" "err"
		exit 1
	fi

	# ---- 1. 把 assets 拷进 chroot ----
	display_alert "Staging v3 rkmpp-mpv assets into chroot" "${EXTENSION}" "info"
	mkdir -p "${SDCARD}/root/rkmpp-src" "${SDCARD}/usr/local/sbin"
	cp "${ASSET_DIR}/rk35xx-rkmpp-mpv-build.sh" "${SDCARD}/usr/local/sbin/rk35xx-rkmpp-mpv-build.sh"
	cp "${ASSET_DIR}/mpp.patch" "${SDCARD}/root/rkmpp-src/mpp.patch"
	chmod +x "${SDCARD}/usr/local/sbin/rk35xx-rkmpp-mpv-build.sh"
	# 打包器：把已安装栈打成「当前发行版/架构」的 deb（跨发行版/跨架构重编后发布用）
	if [[ -f "${ASSET_DIR}/mkdeb-rkmpp-stack.sh" ]]; then
		cp "${ASSET_DIR}/mkdeb-rkmpp-stack.sh" "${SDCARD}/usr/local/sbin/mkdeb-rkmpp-stack.sh"
		chmod +x "${SDCARD}/usr/local/sbin/mkdeb-rkmpp-stack.sh"
	fi
	# 烧卡后一键校验脚本（可选资产，缺失不影响构建）
	if [[ -f "${ASSET_DIR}/verify-rkmpp-image.sh" ]]; then
		cp "${ASSET_DIR}/verify-rkmpp-image.sh" "${SDCARD}/usr/local/sbin/verify-rkmpp-image.sh"
		chmod +x "${SDCARD}/usr/local/sbin/verify-rkmpp-image.sh"
	fi

	# ---- 2. 预拉 mpv v0.41.0 源码 tarball（best-effort，CI 有 github 访问）----
	# 失败则 v3 脚本会回退到 gitee 镜像 clone（脚本内部已实现）。
	local _TARBALL="${SDCARD}/root/rkmpp-src/mpv-0.41.0.tar.gz"
	if command -v curl >/dev/null 2>&1; then
		curl -fsSL --retry 3 -o "${_TARBALL}" \
			"https://github.com/mpv-player/mpv/archive/refs/tags/v0.41.0.tar.gz" \
		|| curl -fsSL --retry 3 -o "${_TARBALL}" \
			"https://gitee.com/mirrors/mpv/repository/archive/v0.41.0.tar.gz" \
		|| display_alert "mpv tarball download failed; v3 script will try gitee clone fallback" "${EXTENSION}" "warn"
	fi

	# ---- 2.5 预编译包快路径（默认）----
	# 背景：GitHub-hosted runner 只有 2 vCPU，x86 上还需 qemu 模拟 arm64。实测栈源码编译
	#   mpp 17.5m + rkrga 1.5m + ffmpeg-rockchip 3h09m + mpv >1h（qemu 放大 ~15 倍），
	#   加上 kernel 1h52m 必然撞 GitHub Actions 6h 上限 —— run 40623907079 即在
	#   mpv 编译 68/258 处被 cancel（conclusion=cancelled，非 failure）。
	# 故默认改为安装预编译 rkmpp-stack.deb（11MB，dpkg-shlibdeps 自动算好运行库依赖），
	#   安装耗时秒级；源码编译回退路径保留（RKMPP_MPV_PREBUILT=no 或包缺失/校验失败时）。
	# 只找与目标架构同名的预编译包；找不到（如换架构）即走源码编译。
	# ⚠️ 这里不能用 `ls -1 … | head -1`：框架全局是 `set -Eeuo pipefail`，glob 无匹配时
	#   ls 退 2，pipefail 把非零传给命令替换，赋值语句于是失败 → **整场构建直接中止**，
	#   而不是「没包可装 → 回退源码编译」。find 无匹配仍退 0，天然安全且顺序确定。
	local PREBUILT_DIR="${ASSET_DIR}/prebuilt"
	local DEB="" DEB2="" PREBUILT_OK=0
	# ⚠️ 一个 tag 里可能同时装了多个发行版的 deb（scaffold 的 v2026.10.25-4 就含
	#   bookworm/deepin25/noble/resolute/trixie 全套）。所以**不能**按文件名排序取
	#   第一个 —— 那样会抓成字母序最靠前的 bookworm，再被发行版守卫弃掉、白回退源码编译。
	#   正确做法：遍历同架构候选，用包内 build-info 的发行版精确匹配本次 RELEASE 才选它。
	local _tgt_arch="${ARCH:-arm64}" _tgt_distro="${RELEASE:-unknown}" _cand _d
	for _cand in $(find "${PREBUILT_DIR}" -maxdepth 1 -type f -name "rkmpp-stack_*_${_tgt_arch}.deb" 2>/dev/null | LC_ALL=C sort); do
		[[ "$(dpkg-deb -f "${_cand}" Architecture 2>/dev/null || echo unknown)" == "${_tgt_arch}" ]] || continue
		_d="$(_rkmpp_mpv__deb_distro "${_cand}")"
		[[ -n "${_d}" ]] || _d="trixie"   # 老包无 build-info：它就是在 trixie 上编的
		if [[ "${_d}" == "${_tgt_distro}" ]]; then DEB="${_cand}"; break; fi
	done
	# scaffold 新链（2026.10.25-3 起）把 mpv 主程拆成独立包 mpv-rkmpp（Depends 锁同版本
	# rkmpp-stack）；老链单包含 mpv，无此文件。同样按 build-info 发行版挑，挑不到不致命
	# （老链本就没有 mpv-rkmpp，装 rkmpp-stack 即含 mpv）。
	for _cand in $(find "${PREBUILT_DIR}" -maxdepth 1 -type f -name "mpv-rkmpp_*_${_tgt_arch}.deb" 2>/dev/null | LC_ALL=C sort); do
		[[ "$(dpkg-deb -f "${_cand}" Architecture 2>/dev/null || echo unknown)" == "${_tgt_arch}" ]] || continue
		_d="$(_rkmpp_mpv__deb_distro "${_cand}")"
		if [[ -n "${_d}" && "${_d}" != "${_tgt_distro}" ]]; then continue; fi
		DEB2="${_cand}"; break
	done

	# ---- 2.5a 发行版/架构守卫结果 ----
	# rkmpp-stack.deb 的 Depends 由 dpkg-shlibdeps 从编译机 SONAME 算出，二进制也由编译机
	# glibc 链接，换发行版/架构都不能复用，必须在本机重编。上面的选择循环已按 build-info
	# 的 ARCH/发行版匹配 RELEASE 才选中；若目录里没有任何匹配包，DEB 留空 → 走源码编译。
	if [[ -n "${DEB}" ]]; then
		display_alert "预编译包命中: $(basename "${DEB}")（${_tgt_arch}/${_tgt_distro}）" "${EXTENSION}" "info"
	else
		local _avail=""
		for _cand in $(find "${PREBUILT_DIR}" -maxdepth 1 -type f -name "rkmpp-stack_*_${_tgt_arch}.deb" 2>/dev/null | LC_ALL=C sort); do
			_avail="${_avail:+${_avail}, }$(basename "${_cand}")[$(_rkmpp_mpv__deb_distro "${_cand}") or trixie]"
		done
		[[ -n "${_avail}" ]] && display_alert "预编译包目录有 ${_avail}，但无一匹配目标 ${_tgt_arch}/${_tgt_distro}：跨发行版/跨架构必须重编，转为源码编译" "${EXTENSION}" "warn"
	fi

	if [[ -n "${DEB}" && "${RKMPP_MPV_PREBUILT:-yes}" == "yes" ]]; then
		display_alert "Installing prebuilt rkmpp-stack deb: $(basename "${DEB}")$( [[ -n "${DEB2}" ]] && echo " + $(basename "${DEB2}")" )" "${EXTENSION}" "info"
		_rkmpp_mpv__ensure_mpp_ppa
		cp "${DEB}" "${SDCARD}/root/rkmpp-src/"
		local _prebuilt_pkgs="/root/rkmpp-src/$(basename "${DEB}")"
		if [[ -n "${DEB2}" ]]; then
			cp "${DEB2}" "${SDCARD}/root/rkmpp-src/"
			_prebuilt_pkgs="${_prebuilt_pkgs} /root/rkmpp-src/$(basename "${DEB2}")"
		fi
		if chroot_sdcard "apt-get update -qq" &&
			chroot_sdcard "DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends ${_prebuilt_pkgs}"; then
			local _hwdec _dec
			_hwdec="$(chroot_sdcard "bash -c 'mpv --hwdec=help 2>/dev/null | grep -c rkmpp'" || echo 0)"
			_dec="$(chroot_sdcard "bash -c '/usr/local/bin/ffmpeg -decoders 2>/dev/null | grep -c _rkmpp'" || echo 0)"
			if [[ "${_hwdec:-0}" -ge 1 && "${_dec:-0}" -ge 8 ]]; then
				display_alert "Prebuilt rkmpp-stack verified: mpv hwdec=${_hwdec} ffmpeg decoders=${_dec}" "${EXTENSION}" "info"
				PREBUILT_OK=1
			else
				display_alert "Prebuilt stack verification failed (hwdec=${_hwdec}, decoders=${_dec}); falling back to source build" "${EXTENSION}" "warn"
			fi
		else
			display_alert "apt install of prebuilt deb failed; falling back to source build" "${EXTENSION}" "warn"
		fi
	fi

	# ---- 3. chroot 内执行 v3 一键编译（mpp/rga/ffmpeg-rockchip/mpv+rkmpp 补丁）----
	if [[ "${PREBUILT_OK}" -eq 1 ]]; then
		display_alert "Skipping source build: prebuilt rkmpp-stack installed and verified" "${EXTENSION}" "info"
	elif [[ "${RKMPP_MPV_SKIP_BUILD:-no}" != "yes" ]]; then
		display_alert "Building RKMPP+mpv v3 stack in chroot (this takes a while)" "${EXTENSION}" "info"
		# 用 env 传参（chroot_sdcard 直接把参数交给 chroot，无 shell 包裹）
		chroot_sdcard "env BUILD_BASE=/root/rkmpp-build \
			MPV_TARBALL=/root/rkmpp-src/mpv-0.41.0.tar.gz \
			MPV_PATCH=/root/rkmpp-src/mpp.patch \
			VIDEO_DIR=/root \
			bash /usr/local/sbin/rk35xx-rkmpp-mpv-build.sh build" || {
			# 中止整镜像构建：此前“仅告警不中止”会产出 success 但静默缺 rkmpp 的镜像
			# （run 40562290671 / 40589991000 均因此伪装成功）。宁可让 CI 变红，
			# 也不交付一个硬解失效、只能软解的镜像。
			display_alert "v3 rkmpp-mpv build FAILED; aborting image build to avoid shipping a silently rkmpp-less image" "${EXTENSION}" "err"
			exit 1
		}
	else
		display_alert "Skipping rkmpp source build (RKMPP_MPV_SKIP_BUILD=yes)" "${EXTENSION}" "warn"
	fi

	# ---- 3.5 可选：重编后按「当前发行版/架构」重打 deb（跨发行版/跨架构发布用，默认关）----
	# 开启后产物落在镜像 /root/debs/，可取出上传为新架构/新发行版的预编译包。
	if [[ "${RKMPP_MPV_PACK_DEB:-no}" == "yes" ]]; then
		display_alert "Repacking deb for ${RELEASE}/${ARCH}" "${EXTENSION}" "info"
		chroot_sdcard "env OUTDIR=/root/debs bash /usr/local/sbin/mkdeb-rkmpp-stack.sh" \
			|| display_alert "repack failed (image still valid, deb not produced)" "${EXTENSION}" "warn"
	fi

	# 构建/打包脚本仅用于镜像内一次性使用，用完即删，避免残留在最终镜像
	rm -f "${SDCARD}/usr/local/sbin/rk35xx-rkmpp-mpv-build.sh" \
	      "${SDCARD}/usr/local/sbin/mkdeb-rkmpp-stack.sh"

	# ---- 3.9 清编译残留：源码树 + 构建产物 + 投喂进 chroot 的 tarball/补丁/deb ----
	# mpp/rga/ffmpeg-rockchip/mpv 的源码与中间对象在 /root/rkmpp-build 下动辄数 GB，
	# 直接留在 rootfs 里会被打进镜像（烧卡后 /root 一堆垃圾，还白占 SD 卡空间）。
	# 已 dpkg -i 进 /usr/local 的栈不受影响：删的只是编译目录，不是安装结果。
	# /root/debs 是 RKMPP_MPV_PACK_DEB=yes 时要取出的交付物，此时保留。
	display_alert "Cleaning rkmpp build residue from image rootfs" "${EXTENSION}" "info"
	# rm -rf 前先确认 SDCARD 是非空绝对路径：变量若被上游意外置空，
	# "${SDCARD}/root/..." 会退化成 "/root/..."，那就是删构建机的家目录。
	if [[ -z "${SDCARD:-}" || "${SDCARD}" != /* || ! -d "${SDCARD}/root" ]]; then
		display_alert "SDCARD 异常（'${SDCARD:-<空>}'），跳过残留清理" "${EXTENSION}" "warn"
	else
		rm -rf "${SDCARD}/root/rkmpp-build" "${SDCARD}/root/rkmpp-src"
		[[ "${RKMPP_MPV_PACK_DEB:-no}" == "yes" ]] || rm -rf "${SDCARD}/root/debs"
	fi

	# ---- 4. 安全网：确保 CMA=512M 写入 armbianEnv.txt（旧扩展缺失此项 → 4K 掉帧）----
	# v3 脚本已在 chroot 内写 /boot/armbianEnv.txt；此处兜底（防 boot 分区未挂载时序）。
	# ⚠️ 语义必须与 chroot 内的写法和板端 set-cma.sh 一致：cma 是 **extraboardargs 这个键**
	#   的值，不是独立行。旧写法 `grep -q 'cma='` 全文匹配（注释行、extraargs= 里的 cma
	#   都算命中）+ `sed -i '1i extraboardargs=cma=512M'` 无条件前插 —— Armbian 出厂
	#   armbianEnv.txt 常常已经有一行 extraboardargs=，于是同名键出现两行，boot 脚本按
	#   最后一次取值：要么 cma 根本没生效，要么把板级原有参数吃掉，两种都静默出错。
	if [[ -f "${SDCARD}/boot/armbianEnv.txt" ]]; then
		_rkmpp_mpv__merge_cma "${SDCARD}/boot/armbianEnv.txt" 512M
	fi

	# ---- 5. 桌面会话适配：X11 强制 / Wayland 不强制 ----
	if [[ "${BUILD_DESKTOP}" == "yes" ]]; then
		if [[ "${RKMPP_MPV_SESSION}" == "wayland" ]]; then
			display_alert "Wayland session: NOT forcing X11 (rkmpp works under vo=gpu/wayland); skipping WaylandEnable=false + xorg TearFree" "${EXTENSION}" "info"
		else
		display_alert "Forcing X11 session (disabling Wayland) for rkmpp" "${EXTENSION}" "info"

		# GNOME / gdm3: WaylandEnable=false
		if [[ -d "${SDCARD}/etc/gdm3" || "${DESKTOP_ENVIRONMENT:-}" == "gnome" ]]; then
			mkdir -p "${SDCARD}/etc/gdm3"
			local gdmconf="${SDCARD}/etc/gdm3/custom.conf"
			if [[ -f "${gdmconf}" ]]; then
				sed -i 's/^#\?WaylandEnable=.*/WaylandEnable=false/' "${gdmconf}"
				grep -q '^WaylandEnable=' "${gdmconf}" || sed -i '/^\[daemon\]/a WaylandEnable=false' "${gdmconf}"
			else
				cat <<- 'GDMCONF' > "${gdmconf}"
					[daemon]
					# 非 Wayland: 强制 X11 会话 (RKMPP/mpv X11 渲染基线)
					WaylandEnable=false

					[security]

					[xdmcp]

					[chooser]

					[debug]
				GDMCONF
			fi
		fi

		# KDE / sddm: DisplayServer=x11
		if [[ -d "${SDCARD}/etc/sddm.conf.d" || "${DESKTOP_ENVIRONMENT:-}" == "kde-plasma" ]]; then
			mkdir -p "${SDCARD}/etc/sddm.conf.d"
			cat <<- 'SDDMCONF' > "${SDCARD}/etc/sddm.conf.d/90-force-x11.conf"
				# 非 Wayland: 强制 X11 会话
				[General]
				DisplayServer=x11
			SDDMCONF
		fi

		# X11 撕裂优化（modesetting TearFree）
		mkdir -p "${SDCARD}/etc/X11/xorg.conf.d"
		cat <<- 'XORGCONF' > "${SDCARD}/etc/X11/xorg.conf.d/20-tearfree.conf"
			Section "Device"
			    Identifier "Rockchip-GPU"
			    Driver "modesetting"
			    Option "TearFree" "true"
			EndSection
		XORGCONF
		fi   # end if/else: wayland (no force) vs x11 (force)
	fi      # end if BUILD_DESKTOP

	display_alert "RKMPP+mpv v3 stack install complete (session=${RKMPP_MPV_SESSION})" "${EXTENSION}" "info"
	return 0
}
