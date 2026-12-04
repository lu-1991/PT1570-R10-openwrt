#!/bin/bash
# PT1570-R10-CU（youhua,pt1570-r10）board.d 独立注入。幂等。
#
# 由 diy-part1.sh 紧跟 R10 基础注入（apply-board.sh）之后无条件调用：
# diy-part1 的 R10 DTS/Device/白名单本就是无条件注入（preflight 的 R10 断言
# 依赖它），因此本脚本也无条件执行 —— 与改造前 diy-part2.sh 无条件注入 R10
# 02_network 完全等价，不改变任何机型的构建行为。
#
# 为什么独立成脚本（2026-12-04）：
#   改造前 diy-part2.sh 依赖上游 02_network 的默认分支锚点
#     \t*)\n\t\techo "Unsupported hardware. Network interfaces not initialized"\n
#   来插入 R10 case。上游一改这段模板就报"锚点命中 0 次"—— H10-CU 的
#   02_network 已因同类问题失败过两次。改为只依赖 shell 骨架 `case "$board" in`，
#   配置写在独立 case 分支里，上游增删机型 / 改 label 顺序都不影响。
#
# 只做一件事：02_network 里插入 R10 独立 case 分支（lan1-4 + pon0 WAN）。
# R10 的面板灯由 files/etc/uci-defaults/96-pt1570-r10-leds 处理（按 board_name
# 守卫、真机逐口验证过反序接线），不碰上游 board.d/01_leds。
# hostapd DRIVER_11AC/11AX 默认值不改：R10 双频已真机验证可用，保持现状。

set -euo pipefail

BOARD="youhua,pt1570-r10"
ASSETS="${ASSETS:-$(cd "$(dirname "$0")/.." && pwd)}"
WRT="${WRT:-$ASSETS/wrt}"

test -f "$WRT/target/linux/rtl9617c/base-files/etc/board.d/02_network" \
  || { echo "ERROR: $WRT 不是注入过板级支持的源码树" >&2; exit 1; }

python3 - "$WRT" "$BOARD" <<'PY'
import sys, pathlib

wrt = pathlib.Path(sys.argv[1])
board = sys.argv[2]
base = wrt / 'target/linux/rtl9617c/base-files/etc/board.d'

# 独立 case 分支（不碰上游任何机型 label）：只依赖 shell 骨架 `case "$board" in`。
# 幂等：本机型分支已存在则跳过。配置内容自包含，与上游机型彻底解耦。
def add_standalone_case(path, label, body):
    s = path.read_text(encoding='utf-8')
    if any(ln.strip().startswith(label) for ln in s.split('\n')):
        print('  %s: already registered, skip' % path.name)
        return
    lines = s.split('\n')
    idx = [i for i, ln in enumerate(lines) if ln.strip() == 'case "$board" in']
    if len(idx) != 1:
        raise SystemExit(f'ERROR: {path.name} 的 case "$board" in 出现 {len(idx)} 次（应为 1）；上游布局大变？')
    at = idx[0]
    indent = lines[at][:len(lines[at]) - len(lines[at].lstrip())]
    block = [indent + label + ')'] + [indent + '\t' + b for b in body] + [indent + '\t;;']
    lines[at + 1: at + 1] = block
    path.write_text('\n'.join(lines), encoding='utf-8', newline='\n')
    print('  %s: standalone case branch added' % path.name)

add_standalone_case(base / '02_network', board, [
    'ucidef_set_interfaces_lan_wan "lan1 lan2 lan3 lan4" "pon0"',
])
PY

# ---- 结果校验 ----
grep -qF "$BOARD)" "$WRT/target/linux/rtl9617c/base-files/etc/board.d/02_network" \
  || { echo "ERROR: 02_network 注册失败" >&2; exit 1; }

echo "apply-r10-extras OK: board=$BOARD"
