#!/usr/bin/env bash
# =============================================================================
# 构建参数统一守卫（五条 CI 入口共用）
# -----------------------------------------------------------------------------
# 为什么要有这个脚本：armbian 新框架里 BRANCH / RELEASE / DESKTOP_ENVIRONMENT /
# DESKTOP_TIER 四个变量只要为空，就会去弹交互菜单（上游
# lib/functions/configuration/interactive.sh:287 与 :348 只在变量非空时才 return 0），
# 而 dialog_if_terminal_set_vars（menu.sh:21-30）开头就判定「stdin/stdout/stderr 不是
# tty」或「CI=true」→ exit_with_error，Actions 里表现为 `exit 43`
# （run 46222490965 即栽在此）。上游不存在 DEFAULT_RELEASE 这个键，没有回落可依赖。
# 本脚本在「编译镜像」之前把这类问题拦下来，并且给的是看得懂的中文根因，
# 而不是 `BRANCH: unbound variable` 或四分钟后的一句 "can't use dialog"。
#
# 三种模式：
#   keys <boards 下的目录名>
#         build.env 必备键自检。**故意不 source**：四条入口都在 set -u 下 source 它，
#         缺键会变成 unbound variable 直接炸在 source 之后第一行，看不出是哪个键。
#   arch  --tree <armbian-build> --board <真实 board id>
#         解析并打印本板 ARCH（家族主文件读不到时顺着 source 的 include/*.inc 再读）。
#   args  --tree <...> --board <...> --branch <已解析值> --release <已解析值>
#         校验 BRANCH 是否在板卡 KERNEL_TARGET 里、RELEASE 在构建树中是否存在、
#         其 architectures 是否覆盖本板 ARCH；support=eos 只提醒不拦。
#
# 退出码：0 = 通过（可能有 warning/notice）；1 = 有 ::error::，调用方应中止构建。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
[ $# -gt 0 ] && shift

err() { echo "::error::$*"; ERRORS=$((ERRORS + 1)); }
warn() { echo "::warning::$*"; }
note() { echo "$*"; }
# 诊断行走 stderr：arch 模式要让调用方 `$(... arch ...)` 只捕获到架构值本身
diag() { echo "$*" >&2; }
ERRORS=0

# 从若干候选路径里读第一个匹配行的值（去掉行首键名与包裹的引号）
pick_key() {
	local key="$1"; shift
	local f v
	for f in "$@"; do
		[ -f "$f" ] || continue
		v=$(sed -n "s/^${key}=//p" "$f" 2>/dev/null | head -1 | tr -d '"' || true)
		if [ -n "$v" ]; then printf '%s' "$v"; return 0; fi
	done
	return 0
}

# 解析 board ARCH：config/boards/<b>.{csc,conf} 取 BOARDFAMILY →
# config/sources/families/<fam>.conf 取 ARCH；主文件没有就顺着它的
# `source .../include/<x>.inc` 行去 inc 里找（rk35xx、rockchip-rk3588 的
# ARCH=arm64 就写在 include/rockchip64_common.inc 里）。都读不到 → arm64。
resolve_arch() {
	local tree="$1" board="$2" fam inc a
	fam=$(pick_key BOARDFAMILY "$tree/config/boards/${board}.csc" "$tree/config/boards/${board}.conf")
	if [ -z "$fam" ]; then
		diag "::warning::板卡 ${board} 未声明 BOARDFAMILY（${tree}/config/boards/${board}.{csc,conf}），架构按 arm64 处理"
		printf 'arm64'; return 0
	fi
	a=$(pick_key ARCH "$tree/config/sources/families/${fam}.conf")
	if [ -z "$a" ]; then
		for inc in $(sed -n 's#.*include/\([A-Za-z0-9_-]*\)\.inc.*#\1#p' \
			"$tree/config/sources/families/${fam}.conf" 2>/dev/null | sort -u); do
			a=$(pick_key ARCH "$tree/config/sources/families/include/${inc}.inc")
			[ -n "$a" ] && { diag "架构 ${a} 取自家族 ${fam} → include/${inc}.inc"; break; }
		done
	fi
	[ -n "$a" ] || { diag "::warning::家族 ${fam} 未声明 ARCH，按 arm64 处理"; a="arm64"; }
	printf '%s' "$a"
}

# 读板卡 KERNEL_TARGET（逗号或空格分隔），规范化成逗号串
kernel_targets() {
	local tree="$1" board="$2" kt
	kt=$(pick_key KERNEL_TARGET "$tree/config/boards/${board}.csc" "$tree/config/boards/${board}.conf")
	printf '%s' "${kt// /,}" | sed 's/,,*/,/g; s/^,//; s/,$//'
}

usage() {
	cat >&2 <<'EOF'
用法:
  check-build-args.sh keys <boards 下的目录名>
  check-build-args.sh arch --tree <armbian-build 目录> --board <board id>
  check-build-args.sh args --tree <armbian-build 目录> --board <board id> \
                          --branch <已解析分支> --release <已解析发行版>
EOF
	exit 2
}

case "$MODE" in
# ---------------------------------------------------------------- 必备键自检 --
keys)
	REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
	BOARD_DIR="${1:-}"
	[ -n "$BOARD_DIR" ] || usage
	ENV_FILE="${REPO_ROOT}/boards/${BOARD_DIR}/build.env"
	if [ ! -r "$ENV_FILE" ]; then
		echo "::error::读不到 ${ENV_FILE}（boards/ 下的目录名要与 workflow 下拉一致）"
		exit 1
	fi
	# BUILD_DESKTOP 先单独取，用来决定要不要追加两个桌面键
	BD=$(pick_key BUILD_DESKTOP "$ENV_FILE")
	required=(BOARD BRANCH RELEASE BUILD_DESKTOP BUILD_MINIMAL)
	[ "$BD" = "yes" ] && required+=(DESKTOP_ENVIRONMENT DESKTOP_TIER)
	missing=()
	for k in "${required[@]}"; do
		[ -n "$(pick_key "$k" "$ENV_FILE")" ] || missing+=("$k")
	done
	if [ ${#missing[@]} -gt 0 ]; then
		err "${ENV_FILE} 缺必备键: ${missing[*]}。四条 CI 入口都在 set -u 下 source 本文件，缺键只会得到 '${missing[0]}: unbound variable'，这里是真实原因。"
		echo "::error::其中 BRANCH/RELEASE/DESKTOP_ENVIRONMENT/DESKTOP_TIER 任一为空都会让 armbian 去弹交互菜单，CI 无 TTY 直接 exit 43。"
		exit 1
	fi
	# BRANCH 写了但 KERNEL_TARGET 里没有的情况交给 args 模式，这里只保证「有值」
	note "build.env 键位齐备: ${BOARD_DIR} → ${required[*]}"
	exit 0
	;;
# -------------------------------------------------------------------- 架构 --
arch)
	TREE=""; BOARD=""
	while [ $# -gt 0 ]; do
		case "$1" in
			--tree) TREE="${2:-}"; shift 2 ;;
			--board) BOARD="${2:-}"; shift 2 ;;
			*) usage ;;
		esac
	done
	[ -n "$TREE" ] && [ -n "$BOARD" ] || usage
	resolve_arch "$TREE" "$BOARD"
	echo
	exit 0
	;;
# -------------------------------------------------------------- 参数组合校验 --
args)
	TREE=""; BOARD=""; BRANCH=""; RELEASE=""; ARCH_IN=""
	while [ $# -gt 0 ]; do
		case "$1" in
			--tree) TREE="${2:-}"; shift 2 ;;
			--board) BOARD="${2:-}"; shift 2 ;;
			--branch) BRANCH="${2:-}"; shift 2 ;;
			--release) RELEASE="${2:-}"; shift 2 ;;
			--arch) ARCH_IN="${2:-}"; shift 2 ;;
			*) usage ;;
		esac
	done
	[ -n "$TREE" ] && [ -n "$BOARD" ] || usage
	# 空值本身就是这个守卫要拦的头号情形，先报出来（否则一路传到上游才炸）
	[ -n "$BRANCH" ] || err "传给 compile.sh 的 BRANCH 为空 → armbian 会弹『Choose a kernel』，CI 无 TTY 即 exit 43"
	[ -n "$RELEASE" ] || err "传给 compile.sh 的 RELEASE 为空 → armbian 会弹『Choose a release』，CI 无 TTY 即 exit 43（上游没有 DEFAULT_RELEASE 可回落）"
	[ -n "$BRANCH" ] && [ -n "$RELEASE" ] || exit 1

	ARCH="${ARCH_IN:-$(resolve_arch "$TREE" "$BOARD")}"
	KT=$(kernel_targets "$TREE" "$BOARD")
	if [ -z "$KT" ]; then
		warn "板卡 ${BOARD} 未声明 KERNEL_TARGET，跳过分支成员校验（${TREE}/config/boards/${BOARD}.{csc,conf}）"
	else
		case ",${KT}," in
			*",${BRANCH},"*) note "内核分支 ${BRANCH} ∈ 板卡 KERNEL_TARGET=${KT} ✓" ;;
			*) err "板卡 ${BOARD} 不支持内核分支 ${BRANCH}（KERNEL_TARGET=${KT}）。请在下拉里改选其中之一，或先在该板卡定义里加上 ${BRANCH} 并准备好对应补丁/配置" ;;
		esac
	fi

	DDIR="${TREE}/config/distributions/${RELEASE}"
	if [ ! -f "${DDIR}/support" ]; then
		err "构建树里没有发行版 ${RELEASE}（缺 ${DDIR}/support）；可选: $(ls -1 "${TREE}/config/distributions" 2>/dev/null | paste -sd, -)"
	else
		SUP=$(cat "${DDIR}/support" 2>/dev/null || true)
		DARCH=$(tr -d ' ' < "${DDIR}/architectures" 2>/dev/null || true)
		if [ -n "$DARCH" ]; then
			case " ${DARCH//,/ } " in
				*" ${ARCH} "*) ;;
				*) err "发行版 ${RELEASE} 不支持本板架构 ${ARCH}（该发行版可选 ${DARCH}）" ;;
			esac
		fi
		# 上游菜单直接不列 eos（menu.sh:106），我们只提醒：显式选 eos 通常是为了对拍老镜像
		[ "$SUP" = "eos" ] && warn "${RELEASE} 官方已 EOS（下载站不再出这个版本），产物无法与官方基线对拍"
		note "发行版 ${RELEASE}: 支持级 ${SUP:-?} / 架构 ${ARCH} / 可选 ${DARCH:-未声明}"
	fi

	[ "$ERRORS" -gt 0 ] && { echo "::error::共 ${ERRORS} 项参数校验未通过"; exit 1; }
	exit 0
	;;
*)
	usage
	;;
esac
