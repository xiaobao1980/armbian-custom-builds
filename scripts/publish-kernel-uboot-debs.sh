#!/usr/bin/env bash
# =============================================================================
# publish-kernel-uboot-debs.sh — 把本次新编的 kernel/u-boot deb 发布到 GitHub Releases
#
# 配套 fetch-prebuilt-kernel-uboot.sh：镜像构建结束后，把 output/debs/ 里本次的 kernel/u-boot
#   成品发布成 kernel-<board>-<branch>-<date>-r<run> / uboot-... tag，供下次（build-wayland /
#   build-x11 / 单板…）兜底复用。tag 命名与 build-kernel.yml / build-uboot.yml 完全一致，可互相复用。
#
#   回传与否按【内容寻址】而非 fetch 的 hit/miss：兜底拉来的旧 deb 若哈希已随 build_ref 变化、本次
#   其实重出过新 deb，用 hit/miss 当判据会漏发（见 run 52563612986 uboot 教训）。故对 kernel/uboot
#   两类都跑，每类取「每包最新哈希一枚」，再比对该类最新 Release：哈希全同＝无新东西则跳过不空发，
#   出现新哈希才发。同包名多哈希并存时只留 mtime 最新一枚（本次实际成品）。
#
#   发布采用「建空 release → sleep 20 → 逐轮核对补传 → 5 轮终验」，规避新建 release 的
#   最终一致性窗口（404/422，见 commit 261278a / ac02fef）——绝不带资产 create、绝不整批 clobber。
#
# 用法：scripts/publish-kernel-uboot-debs.sh <BOARD> <BRANCH> [kind ...]
#   kind ∈ {kernel, uboot}；只发布点名的、且本次 output/debs 里确有对应 deb 的那几类。
#   env: GH_REPO, GH_TOKEN, GITHUB_RUN_NUMBER, GITHUB_SERVER_URL,
#        DEST_DIR（默认 armbian-build/output/debs）
#   幂等：同 tag 已存在则复用、只补缺失资产；某类没找到 deb 则跳过（不报错）。
# =============================================================================
set -uo pipefail

BOARD="${1:-}"
BRANCH="${2:-}"
shift 2 2>/dev/null || true
KINDS=("$@")
[ ${#KINDS[@]} -gt 0 ] || KINDS=(kernel uboot)

DEST_DIR="${DEST_DIR:-armbian-build/output/debs}"
GH_REPO="${GH_REPO:-}"
RUN="${GITHUB_RUN_NUMBER:-0}"
SERVER="${GITHUB_SERVER_URL:-https://github.com}"

if [ -z "${BOARD}" ] || [ -z "${BRANCH}" ] || [ -z "${GH_REPO}" ]; then
	echo "::warning::BOARD/BRANCH/GH_REPO 缺失，跳过 kernel/u-boot deb 回传"; exit 0
fi
if ! command -v gh >/dev/null 2>&1; then echo "::warning::无 gh CLI，跳过回传"; exit 0; fi
if [ ! -d "${DEST_DIR}" ]; then echo "::warning::${DEST_DIR} 不存在，跳过回传"; exit 0; fi

DATE_TAG="$(date -u +%Y%m%d)"

# 收集某类 deb（reversioned 名平铺在 DEST_DIR，按包名前缀过滤）
# 同一包（首个 '_' 前的基名，如 linux-u-boot-cm3588-nas-vendor / linux-image-vendor-rk35xx）
# 若在 DEST_DIR 里存在多枚不同哈希（例如兜底拉来的旧哈希残留 + 本次新出的新哈希），
# 只保留 mtime 最新的那枚——Armbian 现编/现取的成品写入总晚于 curl 下载的旧包，
# 因此最新 mtime 即本次实际使用的构件，避免把被哈希门控淘汰的旧包也回传。
collect() { # $1=kind → 输出每包基名最新一枚的完整路径
	local prefixes p
	case "$1" in
		kernel) prefixes=(linux-image linux-dtb linux-headers linux-libc-dev) ;;
		uboot)  prefixes=(linux-u-boot) ;;
		*)      prefixes=() ;;
	esac
	for p in "${prefixes[@]}"; do
		# -maxdepth 1 避开其它子目录；-printf 由 GNU find 提供（runner 为 Linux）
		find "${DEST_DIR}" -maxdepth 1 -type f -name "${p}-*.deb" -printf '%T@\t%p\n' 2>/dev/null
	done | sort -k1,1n | awk -F'\t' '
		NF >= 2 {
			n = $2; base = n; sub(/.*\//, "", base); sub(/_.*/, "", base)
			latest[base] = n            # 同基名后者(mtime更大)覆盖前者
		}
		END { for (b in latest) print latest[b] }'
}

publish_group() { # $1=kind
	local kind="$1" tag title notes f n sz
	local -a ASSETS=()
	local -a RAW=()
	mapfile -t RAW < <(collect "${kind}")
	for f in "${RAW[@]}"; do
		[ -f "$f" ] || continue
		sz=$(stat -c%s "$f" 2>/dev/null || echo 0)
		if [ "${sz}" -gt 2147483648 ]; then
			echo "::warning::$(basename "$f") 超 2GiB，不进 Release"; continue
		fi
		ASSETS+=("$f")
	done
	if [ ${#ASSETS[@]} -eq 0 ]; then
		echo "::notice::${kind} 本次没有可回传的 deb，跳过"
		return 0
	fi

	# 内容寻址去抖：若该类最新 Release 已含本次全部同名 deb（哈希未变＝无新东西），跳过不空发
	local latest_have allpresent latest_tag
	latest_tag="$(gh api "repos/${GH_REPO}/releases" --paginate \
		--jq ".[].tag_name | select(startswith(\"${kind}-${BOARD}-${BRANCH}-\"))" 2>/dev/null | head -1)"
	if [ -n "${latest_tag}" ]; then
		latest_have="$(gh release view "${latest_tag}" --repo "${GH_REPO}" --json assets \
			--jq '.assets[].name' 2>/dev/null || true)"
		allpresent=1
		for f in "${ASSETS[@]}"; do
			n="$(basename "$f")"
			printf '%s\n' "${latest_have}" | grep -Fxq "${n}" || { allpresent=0; break; }
		done
		if [ "${allpresent}" = "1" ]; then
			echo "${kind} 本次 deb 哈希与最新 Release ${latest_tag} 完全一致，无需回传"
			return 0
		fi
	fi

	tag="${kind}-${BOARD}-${BRANCH}-${DATE_TAG}-r${RUN}"
	TABLE=""
	for f in "${ASSETS[@]}"; do
		VER="$(dpkg-deb -f "$f" Version 2>/dev/null || echo '?')"
		SHA="$(sha256sum "$f" | awk '{print substr($1,1,16)}')"
		TABLE+="| \`$(basename "$f")\` | ${VER} | ${SHA}… |"$'\n'
	done
	title="$( [ "${kind}" = kernel ] && echo "Kernel" || echo "u-boot" ) ${BOARD} ${BRANCH} ${DATE_TAG} #${RUN} (from image build)"
	notes="## Armbian ${kind} deb（镜像构建顺带产出） — ${BOARD} (${BRANCH})

| 文件 | 版本 | sha256(前16) |
|---|---|---|
${TABLE}
| 项 | 值 |
|---|---|
| 板卡 | ${BOARD} |
| 分支 | ${BRANCH} |
| 来源 | 镜像构建 workflow run #${RUN} |
| 构建时间 (UTC) | $(date -u '+%Y-%m-%d %H:%M') |

> 与 build-${kind}.yml 同 tag 命名口径，供 build-wayland / build-x11 等镜像构建的
> fetch-prebuilt-kernel-uboot.sh 兜底复用。命中与否由 deb 文件名内嵌的内容哈希决定，
> 内核/补丁/build_ref 一变即自动失效、回退源码编译。
"

	# 建空 release（不带资产），已存在则复用
	if ! gh release view "${tag}" --repo "${GH_REPO}" >/dev/null 2>&1; then
		gh release create "${tag}" --repo "${GH_REPO}" --title "${title}" --notes "${notes}"
	else
		echo "Release ${tag} 已存在（rerun 同号），复用"
	fi
	# 逐轮核对补传：每轮读实际资产清单，缺哪个补哪个，422 当已存在
	sleep 20
	local round HAVE MISSING
	for round in 1 2 3 4 5; do
		HAVE="$(gh release view "${tag}" --repo "${GH_REPO}" --json assets --jq '.assets[].name' 2>/dev/null || true)"
		MISSING=0
		for f in "${ASSETS[@]}"; do
			n="$(basename "$f")"
			printf '%s\n' "${HAVE}" | grep -Fxq "${n}" && continue
			gh release upload "${tag}" "$f" --repo "${GH_REPO}" --clobber \
				|| echo "::warning::第 ${round} 轮补传 ${n} 未成功，下一轮再试"
			MISSING=1
		done
		[ "${MISSING}" = "0" ] && break
		sleep 20
	done
	# 终验
	HAVE="$(gh release view "${tag}" --repo "${GH_REPO}" --json assets --jq '.assets[].name' 2>/dev/null || true)"
	for f in "${ASSETS[@]}"; do
		n="$(basename "$f")"
		if ! printf '%s\n' "${HAVE}" | grep -Fxq "${n}"; then
			echo "::error::Release ${tag} 缺少资产 ${n}"
			return 1
		fi
	done
	echo "已回传 ${kind} deb → ${SERVER}/${GH_REPO}/releases/tag/${tag}"
	return 0
}

RC=0
for k in "${KINDS[@]}"; do
	publish_group "${k}" || RC=1
done
exit "${RC}"
