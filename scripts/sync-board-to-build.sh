#!/usr/bin/env bash
#
# 把指定板卡的自定义文件（config/ patch/ userpatches/）同步进一份
# armbian/build 工作树。只拷贝该板卡目录下的内容 —— 各板卡互不干扰。
#
# 用法: sync-board-to-build.sh <board> <armbian-build-dir> [profile]
#   profile=full     （默认）本仓全量定制：config + patch + userpatches 整棵 + 公共扩展全部
#   profile=official 官方档：只同步【板级硬件定义】(config/ + patch/ + userpatches/kernel/
#                    + userpatches/u-boot/) 与白名单里的四个公共扩展（中国化两件套 +
#                    非桌面两件套，后者由 workflow 决定是否启用）；
#                    overlay / customize-image.sh / 板级扩展 / build.env 一律不进树
#                    （唯一例外：h96s 蓝牙两件套，属板载硬件使能前提，见 official 分支）。
#                    给 build-official.yml 用 —— 那里的目标是「除时区/校时/中国源之外
#                    与官方 armbian 无差异」，而板级 DTS/内核补丁是这块板能否启动的前提，
#                    属于硬件定义而非软件定制，故保留。
# 示例: sync-board-to-build.sh h96s ./armbian-build official
#
set -euo pipefail

BOARD="${1:?用法: sync-board-to-build.sh <board> <armbian-build-dir> [full|official]}"
BUILD="${2:?用法: sync-board-to-build.sh <board> <armbian-build-dir> [full|official]}"
PROFILE="${3:-full}"

case "${PROFILE}" in
    full | official) ;;
    *) echo "ERROR: profile='${PROFILE}' 只接受 full | official" >&2; exit 1 ;;
esac

# official 档白名单
OFFICIAL_HW_DIRS=(config patch userpatches/kernel userpatches/u-boot)
# 中国化两件套 + 非桌面两件套。后两条只在 workflow 传 ENABLE_EXTENSIONS 时才生效：
# 框架只 source 树里的扩展文件、按 ENABLE_EXTENSIONS 决定 call 哪些 hook，未启用的
# 扩展不会进镜像（与 full 档「整棵 common/extensions 拷进树」同一语义）。
# 这样 official 档切 desktop / server 不必改同步脚本，白名单也保持成一条可核对的静态清单。
OFFICIAL_EXTENSIONS=(cn-timezone.sh ntp-boot-sync.sh usb-automount.sh audio-friendly-names.sh)

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${REPO_ROOT}/boards/${BOARD}"

if [[ ! -d "${SRC}" ]]; then
    echo "ERROR: 板卡 '${BOARD}' 不存在 (boards/ 下可选: $(ls "${REPO_ROOT}/boards" | tr '\n' ' '))" >&2
    exit 1
fi
if [[ ! -d "${BUILD}" ]]; then
    echo "ERROR: armbian/build 工作树 '${BUILD}' 不存在" >&2
    exit 1
fi

# ── 守卫：板级配置文件不许裸赋值「命令行会传的键」──────────────────────────────
# 背景：cmdline 的 KEY=VALUE 只在 early 阶段应用；config/boards/<board>.{csc,conf} 在
# 其后的 config_source_board_file 阶段被 source，而那一阶段之后**不再重放**命令行
# （只有 userpatches/config-*.conf 的 preset 通道会在 source 完再
# apply_cmdline_params_to_env "after config ..."）。于是板级裸赋值会静默顶掉调用方传值。
# 2026-11-22 的 neardi-lz120.csc 里 `ENABLE_EXTENSIONS="verify-boot-env,
# lz120-kernel-config,audio-friendly-names"` 就凭一行吞掉了桌面 workflow 追加的 8 项
# （含 desktop-dm），镜像里没有 display-manager.service → 桌面起不来。见 README「维护约定」。
GUARD_KEYS=(ENABLE_EXTENSIONS BOARD BRANCH RELEASE BUILD_DESKTOP BUILD_MINIMAL
            DESKTOP_ENVIRONMENT DESKTOP_TIER INCLUDE_HOME_DIR KERNEL_CONFIGURE
            KERNEL_BTF COMPRESS_OUTPUTIMAGE EXPERT)

guard_board_config() {
    local dir="${SRC}/config/boards" f key hit
    [[ -d "${dir}" ]] || return 0
    for f in "${dir}"/*.csc "${dir}"/*.conf; do
        [[ -f "${f}" ]] || continue
        for key in "${GUARD_KEYS[@]}"; do
            # 只算行首（可带缩进/export）的裸赋值；注释行与 ${KEY:=...} 判空展开不算
            hit="$(grep -nE "^[[:space:]]*(export[[:space:]]+)?${key}=" "${f}" || true)"
            [[ -z "${hit}" ]] && continue
            echo "ERROR: 板级文件裸赋值了 ${key} —— 板级 config 在命令行之后被 source 且不重放" >&2
            echo "       命令行，会静默顶掉调用方/build.env 传进来的同名值。命中行：" >&2
            printf '%s\n' "${hit}" | sed "s|^|         ${f}:|" >&2
            echo "       修法：删掉该行，板级兜底写进 boards/${BOARD}/build.env。" >&2
            exit 1
        done
    done
    return 0
}

# 清理 macOS 元数据文件（.DS_Store / AppleDouble ._*）。
# 背景：这些文件不被 .gitignore 跟踪，但 `cp -a` 会照样拷进构建树，
# 历史上曾以 .AppleDouble 形式污染过产物。拷贝后主动清理目标侧，最稳。
purge_macos_metadata() {
    local dir="$1"
    [[ -d "${dir}" ]] || return 0
    # GNU find 的 -delete 会隐式打印被删文件名，这里静音，保持构建日志干净
    find "${dir}" -name '.DS_Store' -type f -delete >/dev/null 2>&1 || true
    find "${dir}" -name '._*' -type f -delete >/dev/null 2>&1 || true
}

# 目录级合并拷贝: config/ patch/ userpatches/
sync_subdir() {
    local sub="$1"
    [[ -d "${SRC}/${sub}" ]] || return 0
    mkdir -p "${BUILD}/${sub}"
    cp -a "${SRC}/${sub}/." "${BUILD}/${sub}/"
    purge_macos_metadata "${BUILD}/${sub}"
    echo "  synced ${sub}/ ($(find "${SRC}/${sub}" -type f ! -name '.DS_Store' ! -name '._*' | wc -l | tr -d ' ') files)"
}

guard_board_config   # 先校验再拷贝，避免留下半同步的构建树

echo "==> 同步板卡 '${BOARD}' -> ${BUILD} (profile=${PROFILE})"

if [[ "${PROFILE}" == "official" ]]; then
    # 板级硬件定义：config/（板卡是否存在、KERNEL_TARGET、BOOT_FDT_FILE、u-boot defconfig）
    # + patch/ 与 userpatches/{kernel,u-boot}/（本仓自制 DTS —— 不带上这些，多数板连 DTB 都没有）
    for sub in "${OFFICIAL_HW_DIRS[@]}"; do
        sync_subdir "${sub}"
    done
    # 明确报出【被跳过】的软件定制，让日志自证「这版官方档没混进定制」：
    # userpatches/ 下除 kernel/ u-boot/ 之外的一切（overlay、customize-image.sh、板级扩展、
    # h96-m9-configure、lz120-bt-attach、neardi-lz200 无线固件、rtk-hciattach-src…）都不进树。
    local_skipped=no
    for entry in "${SRC}"/userpatches/*; do
        [[ -e "${entry}" ]] || continue          # 目录不存在时 glob 原样保留，故先判存在
        base="$(basename "${entry}")"
        case "${base}" in kernel | u-boot) continue ;; esac
        echo "  skip  userpatches/${base} (official 档不注入软件定制/板级物料)"
        local_skipped=yes
    done
    [[ "${local_skipped}" == "yes" ]] || echo "  (本板没有需要跳过的软件定制)"
    [[ -f "${SRC}/build.env" ]] && echo "  skip  build.env (official 档不读板级 BRANCH/RELEASE/扩展默认值)"

    # 板载硬件使能例外：h96s (RK3576) 的蓝牙两件套是板上蓝牙可用的前提 —— WiFi 驱动
    # 由上游扩展 radxa-aic8800 补（workflow 在 ENABLE_EXTENSIONS 里带），但 combo 芯片
    # 的 BT hciattach 自启依赖本 overlay 的 service/脚本。只放行这两个文件；
    # h96-m9-configure 的其余物料（audio-fix、vpu、rc.local、wireplumber）不进树。
    # 消费方口径见 boards/h96s/config/boards/h96-m9.csc 的
    # post_family_tweaks__h96_m9_deploy_config_files / enable_bluetooth 官方档分支。
    if [[ "${BOARD}" == "h96s" && -d "${SRC}/userpatches/h96-m9-configure" ]]; then
        for bt_file in etc/systemd/system/h96-m9-bluetooth.service usr/local/bin/h96-m9-bluetooth.sh; do
            [[ -f "${SRC}/userpatches/h96-m9-configure/${bt_file}" ]] \
                || { echo "ERROR: h96s 蓝牙两件套缺少 ${bt_file}" >&2; exit 1; }
            mkdir -p "${BUILD}/userpatches/h96-m9-configure/$(dirname "${bt_file}")"
            cp -a "${SRC}/userpatches/h96-m9-configure/${bt_file}" \
                  "${BUILD}/userpatches/h96-m9-configure/${bt_file}"
            echo "  synced userpatches/h96-m9-configure/${bt_file} (硬件使能例外)"
        done
        purge_macos_metadata "${BUILD}/userpatches/h96-m9-configure"
    fi

    mkdir -p "${BUILD}/userpatches/extensions"
    for name in "${OFFICIAL_EXTENSIONS[@]}"; do
        src="${REPO_ROOT}/common/extensions/${name}"
        [[ -f "${src}" ]] || { echo "ERROR: 缺少公共扩展 ${src}" >&2; exit 1; }
        cp -a "${src}" "${BUILD}/userpatches/extensions/${name}"
        echo "  synced extensions/${name}"
    done
    purge_macos_metadata "${BUILD}/userpatches/extensions"
    echo "==> 完成（official 档：扩展树里只有 ${OFFICIAL_EXTENSIONS[*]}）"
    exit 0
fi

sync_subdir config
sync_subdir patch
sync_subdir userpatches

# 公共扩展 (common/extensions/*.sh) —— 所有板卡共享, 例如 rkmpp-mpv / chromium-rkmpp
# 框架按名字解析: ENABLE_EXTENSIONS=chromium-rkmpp -> userpatches/extensions/chromium-rkmpp.sh
# _archive/ 是历史版本归档（不参与构建），不同步，避免 ENABLE_EXTENSIONS 误启用。
if [[ -d "${REPO_ROOT}/common/extensions" ]]; then
    mkdir -p "${BUILD}/userpatches/extensions"
    cp -a "${REPO_ROOT}/common/extensions/." "${BUILD}/userpatches/extensions/"
    rm -rf "${BUILD}/userpatches/extensions/_archive"
    purge_macos_metadata "${BUILD}/userpatches/extensions"
    echo "  synced common/extensions/ ($(find "${REPO_ROOT}/common/extensions" -maxdepth 1 -mindepth 1 -not -name '_archive' -not -name '.DS_Store' -not -name '._*' | wc -l | tr -d ' ') entries)"
fi

echo "==> 完成"
