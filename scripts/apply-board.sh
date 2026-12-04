#!/bin/bash
# 把「机型支持」注入纯 refactor (Taurus) 源码树。幂等。
#
#   env PT1570_BOARD = r10 | h10-cu
#                      r10    = PT1570-R10-CU（默认，真机验证目标）
#                      h10-cu = PT1570-H10-CU rtw89 实验板（xcc 板型，
#                               需配合 scripts/apply-h10cu-extras.sh 完成
#                               board.d / hostapd 附加注入，见 diy-part1.sh）
#   env ASSETS       = 本资产目录（含 board/ scripts/）
#   env WRT          = 源码树路径
#   env DTS_STATUS   = experimental | verified
#
# 2026-12-04 支持 h10-cu：同一套注入逻辑（DTS / Device / 白名单）对两块板
# 通用，DTS 均基于 rtk-taurus.dtsi、Device 定义均插在 BuildImage 之前、
# platform.sh 白名单都是同一锚点追加合法 case 分支。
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
  r10)    PROFILE="youhua_pt1570_r10_cu"
          DTS="rtl9617c-pt1570-r10"
          BOARD_NAME="youhua,pt1570-r10" ;;
  h10-cu) PROFILE="youhua_pt1570_h10_cu"
          DTS="rtl9617c-pt1570-h10-cu-rtw89"
          BOARD_NAME="youhua,pt1570-h10-cu-rtw89-exp" ;;
  *) echo "ERROR: PT1570_BOARD must be r10 or h10-cu" >&2; exit 1 ;;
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
  || { echo "ERROR: $BOARD DTS 未基于 rtk-taurus.dtsi（纯 refactor 基线要求）" >&2; exit 1; }
test -f "$WRT/target/linux/rtl9617c/dts/rtk-taurus.dtsi" \
  || { echo "ERROR: 源码树缺 rtk-taurus.dtsi（不是 refactor Taurus 树？）" >&2; exit 1; }
# 两张板载 WiFi 卡的 PERST#：taurus-pcie 驱动 devm_gpiod_get_optional(dev,"reset")
# 拿不到这行就永不释放复位，PCIe link down、没有 phy0/phy1、无线全灭。
# （R10 与 H10-CU 的 pcie reset GPIO 相同：bank3 5 / bank3 6。）
grep -q 'reset-gpios = <&gpio_bank3 5 GPIO_ACTIVE_LOW>' "$DTS_SRC" \
  || { echo "ERROR: $BOARD DTS pcie0 缺 PERST# reset-gpios（5G 卡不会枚举）" >&2; exit 1; }
grep -q 'reset-gpios = <&gpio_bank3 6 GPIO_ACTIVE_LOW>' "$DTS_SRC" \
  || { echo "ERROR: $BOARD DTS pcie1 缺 PERST# reset-gpios（2.4G 卡不会枚举）" >&2; exit 1; }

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
inc = pathlib.Path(sys.argv[2]).read_text(encoding='utf-8').replace('\r\n', '\n')
text = mk.read_text(encoding='utf-8').replace('\r\n', '\n')
marker = '$(eval $(call BuildImage))'
if text.count(marker) != 1:
    raise SystemExit(f'ERROR: BuildImage marker 出现 {text.count(marker)} 次（应为 1）；'
                     '资产注释里混入了 marker 字面量？')
if marker not in text:
    raise SystemExit('ERROR: BuildImage marker not found in image/Makefile')
# 用最后一个（也是唯一一个）marker：若资产注释曾含 marker 字面量，第一个
# 命中点会在注释中间，把块插进注释里 -> make missing separator（run 教训）。
idx = text.rfind(marker)
text = text[:idx] + inc.rstrip() + '\n\n' + marker + text[idx + len(marker):]
mk.write_text(text, encoding='utf-8', newline='\n')
print('injected Device definition before BuildImage')
PY
else
  echo "Device/${PROFILE} already present, skip"
fi

# ---- 3. sysupgrade 白名单（check + upgrade 两处）----
# refactor 的 platform.sh 用 case "$board" in ... 列出支持机型，两处 case
# （platform_check_image / platform_do_upgrade）都要加入本机型。
#
# ⚠️ 2026-11-26 真机回归：之前把 R10 插在 `tianyi,tyfza1-2p5g)` 之后并写成
#    `youhua,pt1570-r10 |`，shell 不把它当 case 分支，而是当成一个不存在的
#    命令管道；R10 仍然落到 *) -> "Unsupported board"，Web 上传校验失败，
#    -F/强制更新也会在 platform_do_upgrade 里再次落到 *) 而失败。
#    正确做法是让新机型成为**最后一个带 ) 的分支**（前一行尾保留 `|\` 续行）。
# 2026-12-04 支持 h10-cu：本脚本可能对同一棵源码树跑两次（R10 先注入），
#    锚点接受两种形态：
#      A. 原始上游：  \ttianyi,tyfza1-2p5g)\n            （R10 未注入）
#      B. R10 已注入：\ttianyi,tyfza1-2p5g|\\\n\tyouhua,pt1570-r10)\n
# 幂等跳过：本机型在白名单里即可（无论它是最后一个分支 `xxx)` 还是
# 后面又追加过其他机型的续行 `xxx|\`——多机型注入时会出现后者）。
if grep -qF "${BOARD_NAME})" "$PLATFORM" || grep -qF "${BOARD_NAME}|\\" "$PLATFORM"; then
  echo "platform.sh already lists $BOARD_NAME, skip"
else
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

anchor_plain = '\ttianyi,tyfza1-2p5g)\n'
anchor_r10 = '\ttianyi,tyfza1-2p5g|\\\n\tyouhua,pt1570-r10)\n'
n_plain = src.count(anchor_plain)
n_r10 = src.count(anchor_r10)
if n_plain == 2 and n_r10 == 0:
    new = f'\ttianyi,tyfza1-2p5g|\\\n\t{name})\n'
elif n_r10 == 2 and n_plain == 0:
    new = f'\ttianyi,tyfza1-2p5g|\\\n\tyouhua,pt1570-r10|\\\n\t{name})\n'
else:
    raise SystemExit(f'ERROR: platform.sh 白名单锚点形态异常（plain={n_plain} r10={n_r10}，'
                     '各应为 2/0 或 0/2）；上游布局变了？')
src = src.replace(anchor_plain if n_plain == 2 else anchor_r10, new)
p.write_text(src, encoding='utf-8')
print(f'platform.sh whitelist extended with {name} (2 valid case branches)')
PY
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

# ---- 结果校验 ----
grep -q "SUPPORTED_DEVICES += ${BOARD_NAME}" "$IMG_MK" \
  || { echo "ERROR: SUPPORTED_DEVICES missing in image/Makefile" >&2; exit 1; }
# platform.sh 两处 case（check + upgrade）都要有本机型，两种合法形态都算：
#   \txxx)     最后一个分支
#   \txxx|\    后面又追加了其他机型时的续行
# 非法形态（... 后无反斜杠的孤立 |）由下一条反向断言单独拦截。
n_board=$(( $(grep -cF "${BOARD_NAME})" "$PLATFORM" || true) + \
           $(grep -cF "${BOARD_NAME}|\\" "$PLATFORM" || true) ))
[ "$n_board" -eq 2 ] \
  || { echo "ERROR: platform.sh 合法 ${BOARD_NAME} case 分支 $n_board 处（应为 2：check + upgrade）" >&2; exit 1; }
! grep -qE "^[[:space:]]*${BOARD_NAME}[[:space:]]*\|[^\\]" "$PLATFORM" \
  && ! grep -qE "^[[:space:]]*${BOARD_NAME}[[:space:]]*\|$" "$PLATFORM" \
  || { echo "ERROR: platform.sh 仍有错误的 case 分支写法（... |）" >&2; exit 1; }
grep -q 'fit_do_upgrade "$1"' "$PLATFORM" \
  || { echo "ERROR: platform.sh 未用 fit_do_upgrade（系统内升级会失败）" >&2; exit 1; }
grep -q 'rootdisk' "$WRT/target/linux/rtl9617c/dts/rtk-taurus.dtsi" \
  || echo "WARN: rtk-taurus.dtsi 无 rootdisk 属性（DTS 已自带 chosen.rootdisk，通常无碍）"

echo "apply-board OK: board=$BOARD profile=$PROFILE dts=$DTS status=$STATUS"
