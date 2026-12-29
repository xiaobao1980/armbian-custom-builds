#!/usr/bin/env bash
# =============================================================================
# fetch-prebuilt-kernel-uboot.sh — 从本仓 GitHub Releases 兜底拉 kernel/u-boot 预编 deb 到 output/debs
#
# 目的：镜像构建（compile.sh build）默认现编内核 + u-boot，占掉大头时间。若
#   build-kernel.yml / build-uboot.yml（或本仓镜像构建的回传步骤）已把【同板·同分支·同
#   build_ref】的 deb 发布到 Releases，这里提前拉进 output/debs/，让 Armbian 的
#   reversioned-cache 判定命中、整体跳过编译。
#
#   上游依据（armbian/build@main，已逐条回读源码核对）：
#   · lib/functions/artifacts/artifacts-obtain.sh:463-493 先查 DEB_STORAGE(=output/debs)
#     里【reversioned 文件名】的 deb 在不在；:273-274 只要 reversioned 命中就整体跳过 build。
#   · reversioned 文件名（:147）= <包名>_<版本>_<arch>__<artifact_version>.deb，
#     artifact_deb_repo="global" → 前缀为空 → 平铺在 output/debs/（无 global/ 子目录）。
#   · artifact_version 是内容哈希（内核/u-boot git SHA + 补丁目录 + defconfig + 扩展 hook 体）。
#     build_ref/补丁一变 → 哈希变 → 文件名对不上 → 自动不命中 → 照常源码编译，
#     绝不会用错版本内核。上游 artifacts-reversion.sh:34-38 亦明说「文件名含哈希，
#     已存在即信任、跳过 reversion」——这正是本兜底方案的安全底座。
#
# 用法：scripts/fetch-prebuilt-kernel-uboot.sh <BOARD> <BRANCH> <MODE> [REUSE_ON]
#   BOARD=真实 armbian board id（h96s 目录里是 h96-m9）；BRANCH=内核分支（进包名）；
#   MODE=kernel_uboot_mode（reuse 才兜底；fresh/fresh-strict 直接判 miss 交给本次新编）；
#   REUSE_ON=reuse_kernel_uboot_debs 开关（true/false；false 时只认 Actions 缓存、不查 Releases）。
#   env: GH_REPO（仓库 slug）、GH_TOKEN、DEST_DIR（默认 armbian-build/output/debs）
#   输出 GITHUB_OUTPUT：kernel_deb=hit|miss、uboot_deb=hit|miss（供回传步骤判断是否新编）
#   任何失败只告警不退出非零：拉不到 = 没缓存，照常编译。
# =============================================================================
set -uo pipefail

BOARD="${1:-}"
BRANCH="${2:-}"
MODE="${3:-reuse}"
REUSE_ON="${4:-true}"
DEST_DIR="${DEST_DIR:-armbian-build/output/debs}"
GH_REPO="${GH_REPO:-}"

emit() { [ -n "${GITHUB_OUTPUT:-}" ] && printf '%s\n' "$1" >> "$GITHUB_OUTPUT" || true; }

# 非 reuse / 关闭兜底开关：仍跑 have() 探 Actions 缓存，但不查 Releases（缺参则一律 miss）
if [ "${MODE}" != "reuse" ]; then
	echo "::notice::kernel_uboot_mode=${MODE}（非 reuse），本次全新编译内核/u-boot"
	emit "kernel_deb=miss"; emit "uboot_deb=miss"; exit 0
fi
if [ "${REUSE_ON}" != "true" ]; then
	echo "::notice::reuse_kernel_uboot_debs=false，仅靠 Actions 缓存，不查 Releases 兜底"
	# 仍探一下 Actions 缓存是否已恢复，供回传步骤判断本次是否真编
	mkdir -p "${DEST_DIR}"
	if compgen -G "${DEST_DIR}/linux-image"*.deb >/dev/null 2>&1; then emit "kernel_deb=hit"; else emit "kernel_deb=miss"; fi
	if compgen -G "${DEST_DIR}/linux-u-boot"*.deb >/dev/null 2>&1; then emit "uboot_deb=hit"; else emit "uboot_deb=miss"; fi
	exit 0
fi
if [ -z "${BOARD}" ] || [ -z "${BRANCH}" ]; then
	echo "::warning::BOARD/BRANCH 未传，跳过 kernel/u-boot 兜底（将源码编译）"
	emit "kernel_deb=miss"; emit "uboot_deb=miss"; exit 0
fi
if [ -z "${GH_REPO}" ]; then
	echo "::warning::GH_REPO 未设置，跳过 kernel/u-boot 兜底"; emit "kernel_deb=miss"; emit "uboot_deb=miss"; exit 0
fi
if ! command -v gh >/dev/null 2>&1; then
	echo "::warning::无 gh CLI，跳过 kernel/u-boot 兜底"; emit "kernel_deb=miss"; emit "uboot_deb=miss"; exit 0
fi

mkdir -p "${DEST_DIR}"

# 该类 deb 是否已在位（Actions 缓存可能已恢复；reversioned 名平铺在 DEST_DIR）
have() { compgen -G "${DEST_DIR}/$1"*.deb >/dev/null 2>&1; }

# 取某 tag 前缀下最新的一个 release：/releases 默认按 created_at 倒序，取首个匹配前缀。
# 前缀带尾 '-' 防串味（kernel-h96-m9-edge- 不会误配 kernel-h96-m9-edgeextra-）。
latest_tag() {
	gh api "repos/${GH_REPO}/releases" --paginate \
		--jq ".[].tag_name | select(startswith(\"$1\"))" 2>/dev/null | head -1 || true
}

fetch_kind() { # $1=kind(kernel|uboot)  $2=探针包名前缀
	local kind="$1" probe="$2" tag
	if have "${probe}"; then
		echo "${kind} deb 已在位（Actions 缓存已恢复），跳过 Releases 兜底"
		emit "${kind}_deb=hit"; return 0
	fi
	tag="$(latest_tag "${kind}-${BOARD}-${BRANCH}-")"
	if [ -z "${tag}" ]; then
		echo "::notice::无 ${kind}-${BOARD}-${BRANCH}-* 历史 Release，${kind} 将源码编译"
		emit "${kind}_deb=miss"; return 0
	fi
	echo "解析 ${kind} 最新 Release → ${tag}"
	# 整包拉全部 *.deb（kernel release 含 image/dtb/headers/libc-dev 全套；uboot release 含单枚）
	if gh release download "${tag}" --repo "${GH_REPO}" --pattern '*.deb' --dir "${DEST_DIR}" 2>/dev/null; then
		if have "${probe}"; then
			echo "${kind} deb 已从 ${tag} 拉入 ${DEST_DIR}（命中即免编译）:"
			ls -1 "${DEST_DIR}/${probe}"*.deb 2>/dev/null | sed 's#.*/#  #'
			emit "${kind}_deb=hit"
		else
			echo "::warning::${tag} 下载成功但没见着 ${probe}*.deb，${kind} 仍走源码编译"
			emit "${kind}_deb=miss"
		fi
	else
		echo "::warning::从 ${tag} 下载 deb 失败（release 无资产/网络），${kind} 走源码编译"
		emit "${kind}_deb=miss"
	fi
}

fetch_kind kernel linux-image
fetch_kind uboot linux-u-boot
exit 0
