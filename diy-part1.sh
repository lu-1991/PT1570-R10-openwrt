#!/bin/bash
# ================================================================
# diy-part1.sh —— 源码树定制（feeds 安装之后、加载 .config 之前）
# 运行目录：OpenWrt 源码根（$BUILD_ROOT/openwrt）
#
# diy-part1 = 往源码树里"注入"，diy-part2 = 对 .config "定型"。
# ================================================================
set -euo pipefail

# 失败时给 GitHub 注解（run 页面顶部直接能看到是哪一行挂的），
# 避免再出现"只有 exit code 1、日志里什么都没打"的静默失败。
trap 'rc=$?; [ "$rc" -eq 0 ] || echo "::error::diy-part1 第 $LINENO 行失败 rc=$rc：$BASH_COMMAND" >&2' ERR

ASSETS="${ASSETS:-$GITHUB_WORKSPACE}"
WRT="${WRT:-$PWD}"
BOARD="r10"          # 基础板级：R10 DTS/Device/白名单始终注入（preflight 的 R10 断言依赖它）
DTS_STATUS="${DTS_STATUS:-verified}"
# 选中的机型（workflow_dispatch target_model，与 diy-part2 的口径一致）。
# 非 R10 机型时：R10 注入照常（多余 Device 定义会被 diy-part2 按机型禁用），
# 再按下面各机型的分支追加注入。
TARGET_MODEL="${TARGET_MODEL:-youhua_pt1570_r10_cu}"

echo "=========================================="
echo "diy-part1: 注入板级支持（纯 refactor / Taurus）"
echo "  assets = $ASSETS"
echo "  wrt    = $WRT"
echo "  target = $TARGET_MODEL"
echo "=========================================="

test -f "$WRT/package/base-files/files/bin/config_generate" \
  || { echo "ERROR: $WRT 不是 OpenWrt 源码根" >&2; exit 1; }

# ---- 1. 板级支持 ----
PT1570_BOARD="$BOARD" ASSETS="$ASSETS" WRT="$WRT" DTS_STATUS="$DTS_STATUS" \
  bash "$ASSETS/scripts/apply-board.sh"

# ---- 1a. R10 board.d 独立注入（无条件，与 R10 基础注入同步）----
# 2026-12-04：R10 的 02_network case 从 diy-part2.sh 迁移过来，改为独立 case
# 分支，不再依赖上游默认分支锚点（上游一改模板就报"锚点命中 0 次"）。
# 所有机型构建都会跑本步（R10 基础注入本就无条件），与原 diy-part2 行为等价；
# 脚本幂等，H10-CU 构建里与 1b 的 H10 注入互不冲突。
ASSETS="$ASSETS" WRT="$WRT" bash "$ASSETS/scripts/apply-r10-extras.sh"

# ---- 1b. H10-CU 板级支持（仅在选中该机型时追加；R10 构建不执行）----
# apply-board.sh 注入 DTS / Device / platform.sh 白名单（通用逻辑），
# apply-h10cu-extras.sh 注入 board.d 注册与 hostapd DRIVER 默认值（板级专属）。
if [ "$TARGET_MODEL" = "youhua_pt1570_h10_cu_2p5g" ]; then
  echo "---- 1b. H10-CU 附加板级支持 ----"
  PT1570_BOARD="h10-cu-2p5g" ASSETS="$ASSETS" WRT="$WRT" DTS_STATUS="$DTS_STATUS" \
    bash "$ASSETS/scripts/apply-board.sh"
  ASSETS="$ASSETS" WRT="$WRT" bash "$ASSETS/scripts/apply-h10cu-extras.sh"
fi

# ---- 2. 主题切换：拉库 ucode 版 design + 移除厂商 PON 包默认主题设置 ----
ASSETS="$ASSETS" WRT="$WRT" bash "$ASSETS/scripts/overlay-theme.sh"

# ---- 3. fitblk 上限修补（fit_do_upgrade / /dev/fit0 挂根必需）----
ASSETS="$ASSETS" WRT="$WRT" bash "$ASSETS/scripts/patch-upstream.sh"

# ---- 4. 插件 feed 自检（2026-11-29 新增）----
# 6 个插件包都来自 feeds.conf.default 里上游给的
#   src-git rtl9617c https://github.com/crysister/rtl9617c-packages.git
# 每个包是一个 Git submodule。feeds 目录缓存恢复 + 浅克隆偶尔会缺文件，
# 若等到几十分钟后编内核模块时才报 No such file，排查成本太高 —— 这里提前查。
FEED="$WRT/feeds/rtl9617c"
if [ ! -d "$FEED" ]; then
  echo "ERROR: 未找到 $FEED（上游 feeds.conf.default 的 rtl9617c feed 没装上？）" >&2
  exit 1
fi
feed_missing=0
for p in rtl9617c-pon-control luci-app-rtl9617c-pon \
         luci-app-rtl9617c-qos luci-app-rtl9617c-qos-v2 \
         rtl9617c-pe-offload luci-app-rtl9617c-pe; do
  if [ -f "$FEED/$p/Makefile" ]; then
    echo "  OK   feeds/rtl9617c/$p"
  else
    echo "  MISS feeds/rtl9617c/$p/Makefile"
    feed_missing=$((feed_missing+1))
  fi
done
[ "$feed_missing" -eq 0 ] \
  || { echo "ERROR: 插件 feed 缺 $feed_missing 个包（feeds 缓存或子模块损坏，重跑 feeds update）" >&2; exit 1; }

# qos v2 的 kmod 需要主树提供的 fe-audit 头（31ddc4b9 起，默认 refactor 分支已含）。基线检查在
# workflow 的 Clone 步骤；这里额外确认 feed 侧的 include 还在，避免"上游把
# 这个 include 挪进 vendored include 目录"后我们还在查主树。
if [ "${QOS_VARIANT:-v2}" = "v2" ]; then
  grep -q 'linux/soc/realtek/rtl9617c-fe-audit.h' \
       "$FEED/luci-app-rtl9617c-qos-v2/kmod/dpi_main.c" \
    || echo "  note dpi_main.c 未引用 fe-audit 头（feed 版本变了？仍可编译，仅提示）"
fi

# 记录 feed 版本（含 6 个 submodule 各自的 commit）：Release/日志里能复盘
# "这次固件用的是哪一版插件"。取不到不算失败（浅克隆可能没有 .git）。
# 顺带把短 SHA 写进 $GITHUB_ENV，供 Release 说明引用。
FEED_SHORT="unknown"
if [ -d "$FEED/.git" ]; then
  FEED_SHORT="$(git -C "$FEED" rev-parse --short HEAD 2>/dev/null || echo unknown)"
  echo "  feed commit: $FEED_SHORT"
  git -C "$FEED" submodule status 2>/dev/null | sed 's/^/  submodule /' || true
fi
if [ -n "${GITHUB_ENV:-}" ]; then
  echo "PLUGIN_FEED_HASH=${FEED_SHORT}" >> "$GITHUB_ENV"
fi

echo "🎉 diy-part1.sh 完成"
