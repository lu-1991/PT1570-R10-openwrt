#!/bin/bash
# H10-CU（youhua,pt1570-h10-cu-2p5g）板级附加注入。幂等。
#
# 由 diy-part1.sh 在 TARGET_MODEL=youhua_pt1570_h10_cu_2p5g 时调用，
# 跟在 apply-board.sh h10-cu-2p5g（DTS / Device / platform.sh 白名单）之后执行。
# R10 构建完全不执行本脚本。
#
# 做三件事：
#   1. board.d/02_network：插入 H10-CU 独立 case 分支（lan1-4 + pon0 WAN）。
#   2. board.d/01_leds：同上（WAN=LED_PPP_G、lan2/3/4=EPHY1/2/3）。
#      H10-CU 的网口与 LED 布线与上游 youhua,pt1500-h10-2p5g 同源（1×2.5GE
#      + 3×GE，2.5G 灯由 RTL8221B LED engine 驱动），但 2026-12-04 起不再
#      依赖上游 pt1500 case：配置写在本脚本的独立分支里，上游增删机型/
#      改 label 顺序都不会让本仓库构建报错。
#   3. hostapd 的 DRIVER_11AC_SUPPORT / DRIVER_11AX_SUPPORT 是无 prompt 的隐藏
#      布尔（Kconfig default n），顶层 .config 写了也会被 make defconfig 丢弃
#      -> wpad 拒绝 ieee80211ac/ax、he_* 选项，5G 只能 HT40（xcc run#18 实测）。
#      改 Kconfig 默认值让 defconfig 保留 =y。只影响本次（h10-cu-2p5g）构建的源码树，
#      R10 构建不受影响。

set -euo pipefail

BOARD="youhua,pt1570-h10-cu-2p5g"
ASSETS="${ASSETS:-$(cd "$(dirname "$0")/.." && pwd)}"
WRT="${WRT:-$ASSETS/wrt}"

test -f "$WRT/target/linux/rtl9617c/base-files/etc/board.d/02_network" \
  || { echo "ERROR: $WRT 不是注入过板级支持的源码树" >&2; exit 1; }

python3 - "$WRT" "$BOARD" <<'PY'
import sys, pathlib

wrt = pathlib.Path(sys.argv[1])
board = sys.argv[2]
base = wrt / 'target/linux/rtl9617c/base-files/etc/board.d'

# ---- 1/2. 02_network + 01_leds：独立 case 分支（不碰上游任何机型 label）----
# 2026-12-04 再重构：上游 pt1500 case 两次改形态导致锚点失效，已改为自包含
# 独立分支，只依赖 shell 骨架 `case "$board" in`。配置内容写在下方，
# 与 pt1500 / pt1500-h01 / tyfza1 等上游机型彻底解耦，上游怎么改都不影响。
def add_standalone_case(path, label, body):
    p = path
    s = p.read_text(encoding='utf-8')
    if any(ln.strip().startswith(label) for ln in s.split('\n')):
        print('  %s: already registered, skip' % p.name)
        return
    lines = s.split('\n')
    idx = [i for i, ln in enumerate(lines) if ln.strip() == 'case "$board" in']
    if len(idx) != 1:
        raise SystemExit(f'ERROR: {p.name} 的 case "$board" in 出现 {len(idx)} 次（应为 1）；上游布局大变？')
    at = idx[0]
    indent = lines[at][:len(lines[at]) - len(lines[at].lstrip())]
    block = [indent + label + ')'] + [indent + '\t' + b for b in body] + [indent + '\t;;']
    lines[at + 1: at + 1] = block
    p.write_text('\n'.join(lines), encoding='utf-8', newline='\n')
    print('  %s: standalone case branch added' % p.name)

add_standalone_case(base / '02_network', board, [
    'ucidef_set_interfaces_lan_wan "lan1 lan2 lan3 lan4" "pon0"',
])
add_standalone_case(base / '01_leds', board, [
    'ucidef_set_led_netdev "wan" "WAN" "LED_PPP_G" "pppoe-wan" "link"',
    '# LAN1 (2.5G) LED is driven by RTL8221B LED engine; do not bind here',
    'ucidef_set_led_netdev "lan2" "LAN2" "LED_EPHY1" "lan2"',
    'ucidef_set_led_netdev "lan3" "LAN3" "LED_EPHY2" "lan3"',
    'ucidef_set_led_netdev "lan4" "LAN4" "LED_EPHY3" "lan4"',
])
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
