#!/bin/bash
# 把「PT1570-R10 机型支持」注入纯 refactor (Taurus) 源码树。幂等。
#
#   env PT1570_BOARD = r10（当前唯一支持的机型）
#   env ASSETS       = 本资产目录（含 board/ scripts/）
#   env WRT          = 源码树路径
#   env DTS_STATUS   = experimental | verified
#
# 2026-11-25 重写：适配双基线废弃后的纯 refactor 树（2026-12-03 起默认跟随
# refactor 分支最新提交，注入锚点变化由硬断言提前拦截）。
#   * refactor 已自带 Taurus 平台驱动/LED/USB/PCIe；platform.sh 已用
#     fit_do_upgrade，无需再注入升级流程或 H10 fip 钩子守护。
#   * 本脚本只做 3 件事：注入 R10 DTS、注入 Device 定义、扩展 sysupgrade 白名单。
#
# 注入点：
#   1. target/linux/rtl9617c/dts/rtl9617c-pt1570-r10.dts   新增板级 DTS（新写，基于 rtk-taurus.dtsi）
#   2. target/linux/rtl9617c/image/Makefile               在 BuildImage 之前插入 Device 定义
#   3. target/linux/rtl9617c/base-files/lib/upgrade/platform.sh
#                                                         platform_check_image / platform_do_upgrade
#                                                         白名单加 youhua,pt1570-r10

set -euo pipefail

trap 'rc=$?; [ "$rc" -eq 0 ] || echo "::error::apply-board 第 $LINENO 行失败 rc=$rc：$BASH_COMMAND" >&2' ERR

BOARD="${PT1570_BOARD:-}"
ASSETS="${ASSETS:-$(cd "$(dirname "$0")/.." && pwd)}"
WRT="${WRT:-$ASSETS/wrt}"
STATUS="${DTS_STATUS:-experimental}"

case "$BOARD" in
  r10) PROFILE="youhua_pt1570_r10"; DTS="rtl9617c-pt1570-r10"; BOARD_NAME="youhua,pt1570-r10" ;;
  *) echo "ERROR: PT1570_BOARD must be r10 (R10-only scope)" >&2; exit 1 ;;
esac

INC="$ASSETS/board/devices/pt1570-${BOARD}.mk.inc"
DTS_SRC="$ASSETS/board/dts/${DTS}.dts"
IMG_MK="$WRT/target/linux/rtl9617c/image/Makefile"
PLATFORM="$WRT/target/linux/rtl9617c/base-files/lib/upgrade/platform.sh"

for f in "$INC" "$DTS_SRC" "$IMG_MK" "$PLATFORM"; do
  test -f "$f" || { echo "ERROR: missing $f" >&2; exit 1; }
done

# ---- 0. 确认这是 refactor (Taurus) 树 ----
grep -q '#include "rtk-taurus.dtsi"' "$DTS_SRC" \
  || { echo "ERROR: R10 DTS 未基于 rtk-taurus.dtsi（纯 refactor 基线要求）" >&2; exit 1; }
test -f "$WRT/target/linux/rtl9617c/dts/rtk-taurus.dtsi" \
  || { echo "ERROR: 源码树缺 rtk-taurus.dtsi（不是 refactor Taurus 树？）" >&2; exit 1; }
# 两张板载 WiFi 卡的 PERST#：taurus-pcie 驱动 devm_gpiod_get_optional(dev,"reset")
# 拿不到这行就永不释放复位，PCIe link down、没有 phy0/phy1、无线全灭。
grep -q 'reset-gpios = <&gpio_bank3 5 GPIO_ACTIVE_LOW>' "$DTS_SRC" \
  || { echo "ERROR: R10 DTS pcie0 缺 PERST# reset-gpios（5G 卡不会枚举）" >&2; exit 1; }
grep -q 'reset-gpios = <&gpio_bank3 6 GPIO_ACTIVE_LOW>' "$DTS_SRC" \
  || { echo "ERROR: R10 DTS pcie1 缺 PERST# reset-gpios（2.4G 卡不会枚举）" >&2; exit 1; }

# ---- 1. DTS ----
cp -v "$DTS_SRC" "$WRT/target/linux/rtl9617c/dts/${DTS}.dts"
if [ "$STATUS" = "verified" ]; then
  if grep -q 'UNVERIFIED' "$WRT/target/linux/rtl9617c/dts/${DTS}.dts"; then
    echo "ERROR: DTS_STATUS=verified 但 DTS 仍带 UNVERIFIED 标记；请先完成真机核对" >&2
    exit 1
  fi
fi

# ---- 2. Device 定义 ----
if ! grep -q "define Device/${PROFILE}" "$IMG_MK"; then
  python3 - "$IMG_MK" "$INC" <<'PY'
import sys, pathlib
mk = pathlib.Path(sys.argv[1])
inc = pathlib.Path(sys.argv[2]).read_text(encoding='utf-8')
text = mk.read_text(encoding='utf-8')
marker = '$(eval $(call BuildImage))'
if marker not in text:
    raise SystemExit('ERROR: BuildImage marker not found in image/Makefile')
text = text.replace(marker, inc.rstrip() + '\n\n' + marker, 1)
mk.write_text(text, encoding='utf-8')
print('injected Device definition before BuildImage')
PY
else
  echo "Device/${PROFILE} already present, skip"
fi

# ---- 3. sysupgrade 白名单（check + upgrade 两处）----
# refactor 的 platform.sh 用 case "$board" in ... 列出支持机型，两处 case
# （platform_check_image / platform_do_upgrade）都要加入 R10。
#
# ⚠️ 2026-11-26 真机回归：之前把 R10 插在 `tianyi,tyfza1-2p5g)` 之后并写成
#    `youhua,pt1570-r10 |`，shell 不把它当 case 分支，而是当成一个不存在的
#    命令管道；R10 仍然落到 *) -> "Unsupported board"，Web 上传校验失败，
#    -F/强制更新也会在 platform_do_upgrade 里再次落到 *) 而失败。
#    正确做法是把 `|` 留在 tianyi 行尾，让 R10 成为**最后一个带 ) 的分支**。
if ! grep -qE "^[[:space:]]*${BOARD_NAME}\)$" "$PLATFORM"; then
  python3 - "$PLATFORM" "$BOARD_NAME" <<'PY'
import sys, pathlib
p = pathlib.Path(sys.argv[1])
name = sys.argv[2]
src = p.read_text(encoding='utf-8')

# 自愈：若源码树曾被旧版脚本注入过错误分支，先删掉错误行。
broken = f'\t{name} |\n'
if broken in src:
    src = src.replace(broken, '')
    print('removed broken whitelist line (old injection syntax)')

# 上游两处都是（注意 | 后有反斜杠续行）：
#   \tyouhua,pt1500-h10-2p5g|\\\n
#   \ttianyi,tyfza1-2p5g)\n
# 必须改成：
#   \tyouhua,pt1500-h10-2p5g|\\\n
#   \ttianyi,tyfza1-2p5g|\\\n
#   \tyouhua,pt1570-r10)\n
old = '\tyouhua,pt1500-h10-2p5g|\\\n\ttianyi,tyfza1-2p5g)\n'
new = f'\tyouhua,pt1500-h10-2p5g|\\\n\ttianyi,tyfza1-2p5g|\\\n\t{name})\n'
n = src.count(old)
if n != 2:
    raise SystemExit(f'ERROR: platform.sh case 锚点命中 {n} 次（应为 2）；上游布局变了？')
src = src.replace(old, new)
p.write_text(src, encoding='utf-8')
print(f'platform.sh whitelist extended with {name} ({n} valid case branches)')
PY
else
  echo "platform.sh already lists $BOARD_NAME, skip"
fi

# ---- 4. 去掉默认 WAN（pon0.<vlan> + PPPoE + 关 PON offload）----
# refactor 的 PON 包来自外部 feed，默认 WAN 脚本在 feed 包内
# （scripts/overlay-theme.sh 之后由 diy-part1 处理）。这里只处理 target 树内
# 可能存在的旧脚本；新树 base-files/etc/uci-defaults 多数机型已不含它。
UPSTREAM_WAN="$WRT/target/linux/rtl9617c/base-files/etc/uci-defaults/90-tyfza1-pon-wan"
if [ -f "$UPSTREAM_WAN" ]; then
  rm -f "$UPSTREAM_WAN"
  echo "removed upstream default WAN uci-default: 90-tyfza1-pon-wan"
fi

# ---- 5. rtw89 晶振保留补丁（移植自上游 PT1570-H10-CU，scope 改为 R10）----
# 上游 refactor commit d887a7eb 新增两个补丁，但只 scope 到
# youhua,pt1570-h10-cu-2p5g。按 2026-12-05 决定完全对齐上游无线方案，
# 把 compatible 换成 youhua,pt1570-r10 后植入 rtl 补丁目录（幂等覆盖）。
RTL_PATCH_DIR="$WRT/package/kernel/mac80211/patches/rtl"
test -d "$RTL_PATCH_DIR" \
  || { echo "ERROR: 缺 $RTL_PATCH_DIR（上游 mac80211 backport 布局变了）" >&2; exit 1; }
# 上游补丁编号断言：workflow Clone 步骤也查这两个文件，提前拦基线回退。
for p in 104-wifi-rtw89-ap-firmware-variant.patch \
         121-wifi-rtw89-add-8192xbe.patch; do
  test -f "$RTL_PATCH_DIR/$p" \
    || { echo "ERROR: 上游缺 $p（基线回退，workflow Clone 也会挂）" >&2; exit 1; }
done
for p in 113-wifi-rtw89-preserve-pt1570-xtal-control.patch \
         123-wifi-rtw89-preserve-pt1570-8192xb-xtal-trim.patch; do
  src_patch="$ASSETS/board/patches/$p"
  test -f "$src_patch" || { echo "ERROR: 缺 $src_patch" >&2; exit 1; }
  cp -f "$src_patch" "$RTL_PATCH_DIR/$p"
  grep -qF 'of_machine_is_compatible("youhua,pt1570-r10")' "$RTL_PATCH_DIR/$p" \
    || { echo "ERROR: $p 的 scope 不是 R10" >&2; exit 1; }
done
echo "applied 2 rtw89 XTAL patches (scope: youhua,pt1570-r10)"

# ---- 6. 04_wireless: country CN（上游 board.d 方案，替代原 uci-default 兜底）----
# 插入独立 case 分支，不依赖上游 h10/tianyi 的 label —— 上游改 label 不会挂。
WL="$WRT/target/linux/rtl9617c/base-files/etc/board.d/04_wireless"
if [ ! -f "$WL" ]; then
  mkdir -p "$(dirname "$WL")"
  cat > "$WL" <<'EOF'
#
# Copyright (C) 2025 OpenWrt.org
#

. /lib/functions/uci-defaults.sh

board_config_update
board=$(board_name)

case "$board" in
esac

board_config_flush

exit 0
EOF
  echo "created 04_wireless (upstream file missing)"
fi
python3 - "$WL" <<'PY'
import sys, pathlib
p = pathlib.Path(sys.argv[1])
src = p.read_text(encoding='utf-8').replace('\r\n', '\n')
name = 'youhua,pt1570-r10'
if name + ')' in src:
    print('04_wireless already has R10 country=CN')
else:
    needle = 'case "$board" in\n'
    n = src.count(needle)
    if n != 1:
        raise SystemExit(f'ERROR: 04_wireless case anchor {n} times (expected 1)')
    block = (needle + f'{name})\n'
             '\tucidef_set_country "CN"\n'
             '\t;;\n')
    src = src.replace(needle, block, 1)
    p.write_text(src, encoding='utf-8')
    print('04_wireless injected R10 country=CN')
PY
grep -qF 'youhua,pt1570-r10)' "$WL" \
  || { echo "ERROR: 04_wireless R10 case 注入失败" >&2; exit 1; }

# ---- 结果校验 ----
grep -q "SUPPORTED_DEVICES += ${BOARD_NAME}" "$IMG_MK" \
  || { echo "ERROR: SUPPORTED_DEVICES missing in image/Makefile" >&2; exit 1; }
# platform.sh 两处 case 都要有 R10（check + upgrade），且必须是合法 case 分支
# `youhua,pt1570-r10)`，不是 `youhua,pt1570-r10 |` 这种会被当命令管道的伪分支。
n_board=$(grep -cE "^[[:space:]]*${BOARD_NAME}\)$" "$PLATFORM" || true)
[ "$n_board" -eq 2 ] \
  || { echo "ERROR: platform.sh 合法 R10 case 分支 $n_board 处（应为 2：check + upgrade）" >&2; exit 1; }
! grep -qE "^[[:space:]]*${BOARD_NAME}[[:space:]]*\|" "$PLATFORM" \
  || { echo "ERROR: platform.sh 仍有错误的 R10 case 分支写法（... |）" >&2; exit 1; }
grep -q 'fit_do_upgrade "$1"' "$PLATFORM" \
  || { echo "ERROR: platform.sh 未用 fit_do_upgrade（系统内升级会失败）" >&2; exit 1; }
grep -q 'rootdisk' "$WRT/target/linux/rtl9617c/dts/rtk-taurus.dtsi" \
  || echo "WARN: rtk-taurus.dtsi 无 rootdisk 属性（DTS 已自带 chosen.rootdisk，通常无碍）"

echo "apply-board OK: board=$BOARD profile=$PROFILE dts=$DTS status=$STATUS"
