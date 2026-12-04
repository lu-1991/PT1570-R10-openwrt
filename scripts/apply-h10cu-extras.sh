#!/bin/bash
# H10-CU（youhua,pt1570-h10-cu-rtw89-exp）板级附加注入。幂等。
#
# 由 diy-part1.sh 在 TARGET_MODEL=youhua_pt1570_h10_cu_rtw89_exp 时调用，
# 跟在 apply-board.sh h10-cu（DTS / Device / platform.sh 白名单）之后执行。
# R10 构建完全不执行本脚本。
#
# 做三件事：
#   1. board.d/02_network：把 h10-cu 追加为 pt1500 case 的并列 label（lan1-4 + pon0）。
#   2. board.d/01_leds：同上（WAN=LED_PPP_G、lan2/3/4=EPHY1/2/3）。
#      H10-CU 的网口与 LED 布线与上游 youhua,pt1500-h10-2p5g 完全一致
#      （1×2.5GE + 3×GE，2.5G 灯由 RTL8221B LED engine 驱动，WAN/千兆灯同组 GPIO），
#      所以直接扩展 case label，不新增分支 —— 上游改 pt1500 分支时自动跟随。
#   3. hostapd 的 DRIVER_11AC_SUPPORT / DRIVER_11AX_SUPPORT 是无 prompt 的隐藏
#      布尔（Kconfig default n），顶层 .config 写了也会被 make defconfig 丢弃
#      -> wpad 拒绝 ieee80211ac/ax、he_* 选项，5G 只能 HT40（xcc run#18 实测）。
#      改 Kconfig 默认值让 defconfig 保留 =y。只影响本次（h10-cu）构建的源码树，
#      R10 构建不受影响。

set -euo pipefail

BOARD="youhua,pt1570-h10-cu-rtw89-exp"
ASSETS="${ASSETS:-$(cd "$(dirname "$0")/.." && pwd)}"
WRT="${WRT:-$ASSETS/wrt}"

test -f "$WRT/target/linux/rtl9617c/base-files/etc/board.d/02_network" \
  || { echo "ERROR: $WRT 不是注入过板级支持的源码树" >&2; exit 1; }

python3 - "$WRT" "$BOARD" <<'PY'
import sys, pathlib

wrt = pathlib.Path(sys.argv[1])
board = sys.argv[2]
base = wrt / 'target/linux/rtl9617c/base-files/etc/board.d'

# ---- 1. 02_network（case 在函数内，分支带 tab 缩进）----
p = base / '02_network'
s = p.read_text(encoding='utf-8')
if board not in s:
    old = '\tyouhua,pt1500-h10-2p5g)\n'
    new = f'\tyouhua,pt1500-h10-2p5g|{board})\n'
    n = s.count(old)
    if n != 1:
        raise SystemExit(f'ERROR: 02_network pt1500 case 锚点命中 {n} 次（应为 1）；上游布局变了？')
    s = s.replace(old, new)
    p.write_text(s, encoding='utf-8', newline='\n')
    print('  02_network: h10-cu 并入 pt1500 case（lan1-4 + pon0 WAN）')
else:
    print('  02_network: already registered, skip')

# ---- 2. 01_leds（case label 顶格，无 tab 前缀）----
p = base / '01_leds'
s = p.read_text(encoding='utf-8')
if board not in s:
    old = 'youhua,pt1500-h10-2p5g)\n'
    new = f'youhua,pt1500-h10-2p5g|{board})\n'
    n = s.count(old)
    if n != 1:
        raise SystemExit(f'ERROR: 01_leds pt1500 case 锚点命中 {n} 次（应为 1）；上游布局变了？')
    s = s.replace(old, new)
    p.write_text(s, encoding='utf-8', newline='\n')
    print('  01_leds: h10-cu 并入 pt1500 case（WAN/lan2-4 灯绑定）')
else:
    print('  01_leds: already registered, skip')
PY

# ---- 3. hostapd DRIVER_11AC/11AX 默认值改 y（defconfig 才会保留 =y）----
python3 - "$WRT/package/network/services/hostapd/Config.in" <<'PY'
import sys, pathlib

p = pathlib.Path(sys.argv[1])
s = p.read_text(encoding='utf-8')
changed = False
for sym in ('DRIVER_11AC_SUPPORT', 'DRIVER_11AX_SUPPORT'):
    old = 'config %s\n\tbool\n\tdefault n' % sym
    new = 'config %s\n\tbool\n\tdefault y' % sym
    if old in s:
        s = s.replace(old, new, 1)
        changed = True
    elif new not in s:
        raise SystemExit('ERROR: 无法定位 hostapd %s 的 Kconfig 定义（上游改版？）' % sym)
if changed:
    p.write_text(s, encoding='utf-8', newline='\n')
    print('  hostapd: DRIVER_11AC_SUPPORT / DRIVER_11AX_SUPPORT 默认值 -> y')
else:
    print('  hostapd: already patched, skip')
PY

# ---- 结果校验 ----
grep -q "$BOARD" "$WRT/target/linux/rtl9617c/base-files/etc/board.d/02_network" \
  || { echo "ERROR: 02_network 注册失败" >&2; exit 1; }
grep -q "$BOARD" "$WRT/target/linux/rtl9617c/base-files/etc/board.d/01_leds" \
  || { echo "ERROR: 01_leds 注册失败" >&2; exit 1; }
grep -q 'config DRIVER_11AX_SUPPORT
	bool
	default y' "$WRT/package/network/services/hostapd/Config.in" \
  || { echo "ERROR: hostapd DRIVER 默认值补丁未落地" >&2; exit 1; }

echo "apply-h10cu-extras OK: board=$BOARD"
