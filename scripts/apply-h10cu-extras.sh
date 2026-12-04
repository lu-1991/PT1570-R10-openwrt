#!/bin/bash
# H10-CU（youhua,pt1570-h10-cu-rtw89-exp）板级附加注入。幂等。
#
# 由 diy-part1.sh 在 TARGET_MODEL=youhua_pt1570_h10_cu 时调用，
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

# ---- 1/2. 02_network + 01_leds ----
# 上游 2026-12-04 把 pt1500 case 拆成续行形态（新增 pt1500-h01-2p5g）：
#   youhua,pt1500-h10-2p5g|\
#   youhua,pt1500-h01-2p5g)
# 旧的单行锚点 "pt1500-h10-2p5g)" 命中 0 次会直接挂。改为不依赖具体 label
# 个数：定位以 pt1500-h10-2p5g 开头的 case label 组，找到该组最后一行
# （以 ')' 结尾），把本板作为并列 label 追加到末尾。单行/续行两种形态通吃。
def add_to_pt1500_case(path, desc):
    p = path
    s = p.read_text(encoding='utf-8')
    if board in s:
        print('  %s: already registered, skip' % p.name)
        return
    lines = s.split('\n')
    start = None
    for i, ln in enumerate(lines):
        if ln.strip().startswith('youhua,pt1500-h10-2p5g'):
            start = i
            break
    if start is None:
        raise SystemExit('ERROR: %s 找不到 youhua,pt1500-h10-2p5g case（上游布局变了？）' % p.name)
    end = None
    for j in range(start, min(start + 8, len(lines))):
        if lines[j].rstrip().endswith(')'):
            end = j
            break
    if end is None:
        raise SystemExit('ERROR: %s 的 pt1500 case label 组未找到结尾 ")"（上游布局变了？）' % p.name)
    for k in range(start, end):
        if not lines[k].rstrip().endswith(('|', '|\\')):
            raise SystemExit('ERROR: %s 的 pt1500 case label 组第 %d 行不是续行（%r）'
                             % (p.name, k + 1, lines[k]))
    last = lines[end].rstrip()
    if not last.endswith(')'):
        raise SystemExit('ERROR: %s case 结尾行异常：%r' % (p.name, last))
    lines[end] = last[:-1] + '|' + board + ')'
    p.write_text('\n'.join(lines), encoding='utf-8', newline='\n')
    print('  %s: h10-cu 并入 pt1500 case（%s）' % (p.name, desc))

add_to_pt1500_case(base / '02_network', 'lan1-4 + pon0 WAN')
add_to_pt1500_case(base / '01_leds', 'WAN/lan2-4 灯绑定')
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
