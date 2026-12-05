#!/bin/bash
# ================================================================
# diy-part2.sh —— 默认值定制 + 配置定型（加载 .config 之后运行）
# 运行目录：OpenWrt 源码根（$BUILD_ROOT/openwrt）
# ================================================================
set -euo pipefail

# ---- 失败诊断 ----------------------------------------------------
# 断言失败时输出 GitHub 注解（::error::），run 页面顶部直接能看到原因，
# 不用翻几千行日志；ERR trap 兜住"没预想到会失败"的命令（如 make defconfig）。
# 注意 fail 里的 exit 不触发 ERR trap，所以不会重复报错。
fail() { echo "::error::diy-part2: $*" >&2; exit 1; }
trap 'rc=$?; [ "$rc" -eq 0 ] || echo "::error::diy-part2 意外失败 rc=$rc：$BASH_COMMAND" >&2' ERR

ASSETS="${ASSETS:-$GITHUB_WORKSPACE}"

# ---- 机型选择：来自 workflow_dispatch 的 target_model 输入 ----
# 只编所选机型；其余机型在下面第 5 节统一关闭。
# 2026-11-25 纯 refactor：上游 refactor 线只剩两个机型（pt1500-h10-2p5g /
# tianyi-tyfza1-2p5g），4GE 板定义已被删除；加上我们注入的 R10 共三个。
ALL_DEVICES="youhua_pt1570_r10 tianyi_tyfza1_2p5g youhua_pt1500_h10_2p5g"
PROFILE="${TARGET_MODEL:-youhua_pt1570_r10}"
case " $ALL_DEVICES " in
  *" $PROFILE "*) ;;
  *) fail "未知机型 '$PROFILE'（可选：$ALL_DEVICES）" ;;
esac
# 主机名默认值跟随机型（SSID 已不注入：完全对齐上游原生态，首启无 WiFi）
case "$PROFILE" in
  youhua_pt1570_r10)      MODEL_LABEL="PT1570-R10" ;;
  tianyi_tyfza1_2p5g)     MODEL_LABEL="TYFZA1-2.5G" ;;
  youhua_pt1500_h10_2p5g) MODEL_LABEL="PT1500-H10" ;;
esac
WRT_IP="${WRT_IP:-192.168.1.1}"
WRT_NAME="${WRT_NAME:-$MODEL_LABEL}"
WRT_TZ="${WRT_TZ:-<+08>-8}"
WRT_ZONENAME="${WRT_ZONENAME:-Asia/Shanghai}"
# 作者署名默认为空（网页改成 ${FW_AUTHOR:} 是 bash 非法语法，会让整个脚本
# bad substitution 直接退出；用 :- 形式实现同样的"默认空"意图）。
FW_AUTHOR="${FW_AUTHOR:-}"
echo "TARGET_MODEL=$PROFILE (hostname=$MODEL_LABEL)"

# ---- 插件选择：来自 workflow_dispatch 的 qos_variant / pe_plugin 输入 ----
# 6 个插件包来自上游 feeds.conf.default 的 rtl9617c feed
# （crysister/rtl9617c-packages），diy-part1 已做过 feed 自检。
#   QOS_VARIANT = v2 | v1 | none
#       v2   luci-app-rtl9617c-qos-v2 + kmod-rtl9617c-dpi（需基线含 fe-audit 头）
#       v1   luci-app-rtl9617c-qos（Host Policing / L2TE / L3TE 老版 UI）
#       none 不编 QoS 插件
#       v1 与 v2 在 feed 里互相声明 CONFLICTS，绝不能同时启用（配置/脚本会互相覆盖）
#   PE_PLUGIN   = true | false
#       kmod-rtl9617c-pe + rtl9617c-pe-offload + luci-app-rtl9617c-pe（PE0/PE1 三件套）
QOS_VARIANT="${QOS_VARIANT:-v2}"
PE_PLUGIN="${PE_PLUGIN:-true}"
case "$QOS_VARIANT" in
  v1|v2|none) ;;
  *) fail "未知 QOS_VARIANT='$QOS_VARIANT'（可选 v1 / v2 / none）" ;;
esac
case "$PE_PLUGIN" in
  true|false) ;;
  *) fail "未知 PE_PLUGIN='$PE_PLUGIN'（可选 true / false）" ;;
esac

QOS_V1_PKGS="luci-app-rtl9617c-qos luci-i18n-rtl9617c-qos-zh-cn"
QOS_V2_PKGS="luci-app-rtl9617c-qos-v2 kmod-rtl9617c-dpi luci-i18n-rtl9617c-qos-v2-zh-cn"
PE_PKGS="kmod-rtl9617c-pe rtl9617c-pe-offload luci-app-rtl9617c-pe"

PLUGIN_ON=()
PLUGIN_OFF=()
case "$QOS_VARIANT" in
  v2)   PLUGIN_ON+=($QOS_V2_PKGS); PLUGIN_OFF+=($QOS_V1_PKGS) ;;
  v1)   PLUGIN_ON+=($QOS_V1_PKGS); PLUGIN_OFF+=($QOS_V2_PKGS) ;;
  none) PLUGIN_OFF+=($QOS_V1_PKGS $QOS_V2_PKGS) ;;
esac
if [ "$PE_PLUGIN" = "true" ]; then
  PLUGIN_ON+=($PE_PKGS)
else
  PLUGIN_OFF+=($PE_PKGS)
fi
echo "PLUGIN qos=$QOS_VARIANT pe=$PE_PLUGIN → on(${#PLUGIN_ON[@]})=${PLUGIN_ON[*]:-无} off(${#PLUGIN_OFF[@]})=${PLUGIN_OFF[*]:-无}"

# 改写 .config 里的单包符号：先删掉三种写法，再按 y/n 追加。
# 与 config 文件里的默认口径互为兜底 —— 默认 v2+PE 时这里是幂等的。
cfg_set() {  # cfg_set <包名> <y|n>
  local sym="$1" val="$2"
  sed -i "/^# CONFIG_PACKAGE_${sym} is not set$/d; /^CONFIG_PACKAGE_${sym}=/d" .config
  if [ "$val" = "y" ]; then
    echo "CONFIG_PACKAGE_${sym}=y" >> .config
  else
    echo "# CONFIG_PACKAGE_${sym} is not set" >> .config
  fi
}

CFG="package/base-files/files/bin/config_generate"

echo "=========================================="
echo "diy-part2: 默认值定制 + 配置定型"
echo "=========================================="

echo "---- [1/7] config_generate 默认值 ----"
# ---- 1. config_generate 默认值 ----
if [ -f "$CFG" ]; then
  sed -i "s/192\.168\.[0-9]*\.[0-9]*/$WRT_IP/g" "$CFG"
  sed -i "s|set system\.@system\[-1\]\.hostname='[^']*'|set system.@system[-1].hostname='$WRT_NAME'|" "$CFG"
  sed -i "s|timezone='[^']*'|timezone='$WRT_TZ'|" "$CFG"
  sed -i "s|zonename='[^']*'|zonename='$WRT_ZONENAME'|" "$CFG"
  sed -i \
    -e "s|time\.apple\.com|ntp.aliyun.com|g" \
    -e "s|time1\.google\.com|time1.cloud.tencent.com|g" \
    -e "s|time\.cloudflare\.com|ntp.ntsc.ac.cn|g" \
    -e "s|pool\.ntp\.org|cn.pool.ntp.org|g" "$CFG"
  echo "✅ IP=$WRT_IP hostname=$WRT_NAME tz=$WRT_TZ NTP=国内源"
else
  echo "::warning::未找到 $CFG，跳过默认值修改"
fi

echo "---- [1a/7] 02_network: R10 板级 LAN/WAN ----"
# 上游 02_network 只有 h10 / tianyi 两个 case，R10 会落到 *) 分支打印
# "Unsupported hardware. Network interfaces not initialized" 并且不建桥，
# 首次启动 /etc/config/network 里没有 br-lan(lan1-4)，LAN 口全废。
NET="target/linux/rtl9617c/base-files/etc/board.d/02_network"
if [ -f "$NET" ]; then
  python3 - "$NET" <<'PY'
import sys
path = sys.argv[1]
src = open(path, encoding="utf-8").read()
if 'youhua,pt1570-r10)' in src:
    print("  OK   02_network 已含 R10 case")
else:
    needle = '\t*)\n\t\techo "Unsupported hardware. Network interfaces not initialized"\n'
    if needle not in src:
        sys.exit("ERROR: 02_network 默认分支锚点不存在（上游模板变了）")
    ins = ('\tyouhua,pt1570-r10)\n'
           '\t\tucidef_set_interfaces_lan_wan "lan1 lan2 lan3 lan4" "pon0"\n'
           '\t\t;;\n')
    src = src.replace(needle, ins + needle, 1)
    open(path, "w", encoding="utf-8").write(src)
    print("  OK   02_network 注入 R10 LAN/WAN case")
PY
  grep -q 'youhua,pt1570-r10)' "$NET" \
    || fail "02_network R10 case 注入失败"
else
  fail "未找到 $NET（不是 rtl9617c 源码树？）"
fi

# 无线默认值已完全移交上游原生态（无线生成器不改写、无 SSID/加密注入、
# 无 uci-default/hotplug/init.d 兜底）。country=CN 由上游 board.d/04_wireless
# 提供，注入见 scripts/apply-board.sh。刷机后 SSID=OpenWrt 且默认关闭，
# 需有线进 LuCI 手动启用 —— 与上游 PT1570-H10-CU 行为一致。
echo "---- [1b/7] 主题：design（kenzok8 feed） ----"
# diy-part1.sh 已调 overlay-theme.sh：修 kenzok8 feed 的 luci-theme-design
# 版本号（apk 合法）、删除厂商 PON 包里 95/97 两个 argon 默认主题脚本，
# design 自带 30 号脚本设默认。
grep -q '^CONFIG_PACKAGE_luci-theme-design=y$' .config \
  || echo "CONFIG_PACKAGE_luci-theme-design=y" >> .config
echo "✅ 主题 design（kenzok8 feed 的 luci-theme-design）；argon 已移除"

echo "---- [2/7] apk 源声明 ----"
# ---- 2. apk 源声明 ----
mkdir -p files/etc/apk/repositories.d
{
  echo "# 本 target 架构 aarch64_cortex-a55，官方/国内镜像一般没有该目录，"
  echo "# 默认不启用任何外部源。配套内核模块与用户态包用同批 packages。"
} > files/etc/apk/repositories.d/distfeeds.list
echo "✅ distfeeds.list 已生成"

echo "---- [3/7] 固件版本号 ----"
# ---- 3. 固件版本号：追加作者与构建时间 ----
FW_BUILD_TIME="${FW_BUILD_TIME:-$(TZ=Asia/Shanghai date '+%Y-%m-%d %H:%M')}"
DESC_BODY='%D %V %C'
FW_DESC_SUFFIX="${FW_DESC_SUFFIX:-· ${FW_AUTHOR} · ${FW_BUILD_TIME}}"
FW_DESC_LINE="DISTRIB_DESCRIPTION='${DESC_BODY} ${FW_DESC_SUFFIX}'"
OSREL_LINE="OPENWRT_RELEASE=\"${DESC_BODY} ${FW_DESC_SUFFIX}\""
export FW_DESC_LINE OSREL_LINE
for f in package/base-files/files/etc/openwrt_release \
         package/base-files/files/usr/lib/os-release; do
  if [ -f "$f" ]; then
    if [ "${f##*/}" = "openwrt_release" ]; then
      perl -i -pe 's/^DISTRIB_DESCRIPTION=.*/$ENV{FW_DESC_LINE}/' "$f"
    else
      perl -i -pe 's/^OPENWRT_RELEASE=.*/$ENV{OSREL_LINE}/' "$f"
    fi
    echo "✅ 版本号模板已更新: $f"
  fi
done

echo "---- [4/7] 机型 profile ----"
# ---- 4. 机型 profile 双保险 ----
grep -q "^CONFIG_TARGET_rtl9617c_generic_DEVICE_${PROFILE}=y$" .config || \
  echo "CONFIG_TARGET_rtl9617c_generic_DEVICE_${PROFILE}=y" >> .config
sed -i "/^CONFIG_TARGET_PROFILE=/d" .config
echo "CONFIG_TARGET_PROFILE=\"DEVICE_${PROFILE}\"" >> .config

echo "---- [4b/7] ccache / initramfs ----"
# ---- 4b. 编译加速（ccache）与镜像范围（initramfs） ----
# ccache 的开关在上游 config/Config-devel.in 里是：
#     menuconfig DEVEL
#     config CCACHE
#         bool "Use ccache" if DEVEL        <-- 有 "if DEVEL"
# 也就是说 DEVEL=n 时该符号**不可见**，Kconfig 会把它强制回默认值 n，
# .config 里写的 CONFIG_CCACHE=y 会被 defconfig 改写成 "# ... is not set"。
# 2026-11-14 实测：只写 CCACHE=y 时，下面第 6 节的断言直接失败（job 25 秒退出）。
# 所以必须同时打开 DEVEL —— 它只是让"开发者选项"可见，不改默认产物。
sed -i '/^# CONFIG_DEVEL is not set$/d; /^CONFIG_DEVEL=/d' .config
echo "CONFIG_DEVEL=y" >> .config
# DEVEL=y 会顺带把 AUTOREBUILD 的默认值变成 y（config/Config-devel.in 里
# "bool ... if DEVEL" + "default y"）。CI 里它只会让 make 反复重编，显式关掉。
sed -i '/^# CONFIG_AUTOREBUILD is not set$/d; /^CONFIG_AUTOREBUILD=/d' .config
echo "# CONFIG_AUTOREBUILD is not set" >> .config
# ccache 缓存目录由 rules.mk 决定：CONFIG_CCACHE_DIR 为空时用 $(TOPDIR)/.ccache
# （即源码根的 .ccache），workflow 按这个路径做缓存。
sed -i '/^# CONFIG_CCACHE is not set$/d; /^CONFIG_CCACHE=/d' .config
echo "CONFIG_CCACHE=y" >> .config
echo "✅ ccache: 启用（DEVEL=y，AUTOREBUILD 关闭）"

# initramfs-recovery 要单独再编一遍内核（约多 8 分钟）。
# 默认不编；需要救砖镜像时在 Run workflow 里勾 build_initramfs。
if [ "${BUILD_INITRAMFS:-false}" = "true" ]; then
  sed -i '/^# CONFIG_TARGET_ROOTFS_INITRAMFS is not set$/d' .config
  echo "CONFIG_TARGET_ROOTFS_INITRAMFS=y" >> .config
  echo "✅ initramfs-recovery: 构建（+约 8 分钟）"
else
  sed -i '/^CONFIG_TARGET_ROOTFS_INITRAMFS=y$/d' .config
  echo "# CONFIG_TARGET_ROOTFS_INITRAMFS is not set" >> .config
  echo "✅ initramfs-recovery: 跳过（仅出 sysupgrade.itb）"
fi

echo "---- [5/7] 两次 defconfig（最慢的一步） ----"
# ---- 5. 两次 defconfig + 丢包重新断言 ----
# uboot-envtools 的 host fw_printenv 在此 target 会挂，必须保持关闭
sed -i 's|^CONFIG_PACKAGE_uboot-envtools=y|# CONFIG_PACKAGE_uboot-envtools is not set|' .config

# 插件符号先按 qos_variant / pe_plugin 定型，再交给 defconfig 解析依赖
# （kmod-sched-flower / tc / kmod-nf-flow 这类由包 DEPENDS 自动带上）。
for sym in "${PLUGIN_ON[@]:-}"; do
  [ -n "$sym" ] && cfg_set "$sym" y
done
for sym in "${PLUGIN_OFF[@]:-}"; do
  [ -n "$sym" ] && cfg_set "$sym" n
done

make defconfig
# defconfig 会丢掉未被 profile 显式点名的包；这里按本仓库配置口径重新断言。
for sym in rtl9617c-pon-control luci-app-rtl9617c-pon luci-ssl uhttpd fitblk \
           luci-theme-design luci-i18n-base-zh-cn luci-i18n-firewall-zh-cn \
           wpad-basic-mbedtls kmod-rtw89-8852ce rtl8852ce-ap-firmware \
           kmod-rtw89-8192xbe rtl8192xbe-ap-firmware \
           wifi-scripts iw wireless-regdb \
           kmod-usb3 kmod-usb-storage kmod-usb-storage-uas \
           kmod-fs-ext4 kmod-fs-vfat kmod-nls-utf8 kmod-gpio-button-hotplug \
           ucode-mod-math; do
  if ! grep -q "^CONFIG_PACKAGE_${sym}=y$" .config; then
    sed -i "/^# CONFIG_PACKAGE_${sym} is not set$/d; /^CONFIG_PACKAGE_${sym}=/d" .config
    echo "CONFIG_PACKAGE_${sym}=y" >> .config
    echo "  re-asserted $sym"
  fi
done
# 插件同样要复核：defconfig 在依赖（kmod-nf-flow / kmod-sched-flower …）没被
# 解析出来时会把这些包直接丢掉；关掉的也要再压一次，防止 target 的默认包列表
#把它们带回来（注：上游机型的 DEVICE_PACKAGES 已去掉 qos-v2，R10 由本仓库
#注入的 Device 定义 + feed/.config 控制插件，不依赖上游默认包列表）。
for sym in "${PLUGIN_ON[@]:-}"; do
  [ -n "$sym" ] || continue
  if ! grep -q "^CONFIG_PACKAGE_${sym}=y$" .config; then
    cfg_set "$sym" y
    echo "  re-asserted $sym（插件）"
  fi
done
for sym in "${PLUGIN_OFF[@]:-}"; do
  [ -n "$sym" ] || continue
  cfg_set "$sym" n
done
make defconfig

# 只构建所选机型：defconfig 会把 target 的默认机型一起选中，多产出其它 itb。
# 产物文件名 tianyi_* 字母序在 youhua_* 之前，取产物/校验时极易抓错（2026-11-13 实测）。
for d in $ALL_DEVICES; do
  [ "$d" = "$PROFILE" ] && continue
  sed -i "s|^CONFIG_TARGET_rtl9617c_generic_DEVICE_${d}=y$|# CONFIG_TARGET_rtl9617c_generic_DEVICE_${d} is not set|" .config
done
n_dev=$(grep -cE '^CONFIG_TARGET_rtl9617c_generic_DEVICE_[A-Za-z0-9_]+=y$' .config || true)
[ "$n_dev" = "1" ] \
  || fail "启用了 $n_dev 个机型，必须只有 $PROFILE"

echo "---- [6/7] 硬断言 ----"
# ---- 6. 硬断言（任何一条失败都说明配置被破坏，提前终止而不是编两小时后炸）----
echo "===== hard assertions ====="
grep -q "^CONFIG_TARGET_rtl9617c_generic_DEVICE_${PROFILE}=y$" .config \
  || fail "profile $PROFILE 未启用"
# defconfig 会把没有依赖的选项清掉，这里确认"加速"与"镜像范围"没被悄悄改回去
grep -q '^CONFIG_DEVEL=y$' .config \
  || fail "CONFIG_DEVEL 被 defconfig 丢弃（它不可见时 CONFIG_CCACHE 会连带失效）"
echo "  OK   CONFIG_DEVEL=y"
grep -q '^CONFIG_CCACHE=y$' .config \
  || fail "CONFIG_CCACHE 被 defconfig 丢弃（编译会慢很多）"
echo "  OK   CONFIG_CCACHE=y"
if grep -qE '^CONFIG_AUTOREBUILD=y$' .config; then
  fail "CONFIG_AUTOREBUILD 被 DEVEL 带成 y（会让 make 反复重编）"
fi
echo "  OK   AUTOREBUILD 已关闭"
if [ "${BUILD_INITRAMFS:-false}" = "true" ]; then
  grep -q '^CONFIG_TARGET_ROOTFS_INITRAMFS=y$' .config \
    || fail "勾了 build_initramfs 但 CONFIG_TARGET_ROOTFS_INITRAMFS 未启用"
  echo "  OK   initramfs-recovery 已启用"
else
  grep -q '^# CONFIG_TARGET_ROOTFS_INITRAMFS is not set$' .config \
    || fail "未勾 build_initramfs，但 initramfs 仍被启用（会多编一次内核）"
  echo "  OK   initramfs-recovery 已关闭"
fi
for sym in rtl9617c-pon-control luci-app-rtl9617c-pon luci-ssl uhttpd fitblk \
           luci-theme-design luci-i18n-base-zh-cn luci-i18n-firewall-zh-cn \
           wpad-basic-mbedtls kmod-rtw89-8852ce rtl8852ce-ap-firmware \
           kmod-rtw89-8192xbe rtl8192xbe-ap-firmware \
           wifi-scripts iw wireless-regdb \
           kmod-usb3 kmod-usb-storage kmod-usb-storage-uas \
           kmod-fs-ext4 kmod-fs-vfat kmod-nls-utf8 kmod-gpio-button-hotplug \
           ucode-mod-math; do
  grep -q "^CONFIG_PACKAGE_${sym}=y$" .config \
    || fail "$sym 在两次 defconfig 后被丢弃"
  echo "  OK   $sym"
done

# ---- 插件硬断言（2026-11-29 起）----
# 1) 选中的必须真的 =y（两次 defconfig 之后，依赖没解析出来就会被悄悄丢掉）
# 2) 没选的必须不在 —— 尤其 v1/v2：feed 里它们是 CONFLICTS 关系，同时装会
#    互相覆盖 /etc/config 与 init 脚本，真机上表现为 QoS 页面行为随机
# 3) v2 必须与 kmod-rtl9617c-dpi 成对（DPI 引擎是 v2 的数据来源）
for sym in "${PLUGIN_ON[@]:-}"; do
  [ -n "$sym" ] || continue
  grep -q "^CONFIG_PACKAGE_${sym}=y$" .config \
    || fail "$sym 在两次 defconfig 后被丢弃（插件不会进固件）"
  echo "  OK   $sym"
done
for sym in "${PLUGIN_OFF[@]:-}"; do
  [ -n "$sym" ] || continue
  ! grep -qE "^CONFIG_PACKAGE_${sym}=(y|m)$" .config \
    || fail "$sym 不应启用（与 qos_variant=$QOS_VARIANT / pe_plugin=$PE_PLUGIN 冲突）"
done
echo "  OK   插件口径：qos=$QOS_VARIANT pe=$PE_PLUGIN（未选的包均已关闭）"
if [ "$QOS_VARIANT" = "v2" ]; then
  grep -q '^CONFIG_PACKAGE_luci-app-rtl9617c-qos-v2=y$' .config \
    && grep -q '^CONFIG_PACKAGE_kmod-rtl9617c-dpi=y$' .config \
    || fail "qos v2 与 kmod-rtl9617c-dpi 未成对启用（v2 的实时数据全靠 DPI 引擎）"
  ! grep -q '^CONFIG_PACKAGE_luci-app-rtl9617c-qos=y$' .config \
    || fail "qos v1 与 v2 同时启用（feed 声明 CONFLICTS）"
  echo "  OK   qos v2 + kmod-rtl9617c-dpi 成对，v1 未启用"
fi

# 主题口径：design（kenzok8 feed 包）+ 包自带 30_luci-theme-design 设默认；
# argon 包与厂商 95/97 抢主题脚本已在 diy-part1 的 overlay-theme.sh 里清除。
grep -q '^CONFIG_PACKAGE_luci-theme-design=y$' .config \
  || fail "CONFIG_PACKAGE_luci-theme-design 在两次 defconfig 后被丢弃"
echo "  OK   CONFIG_PACKAGE_luci-theme-design=y"
! grep -q 'CONFIG_PACKAGE_luci-theme-argon=y' .config \
  || fail "不应启用 luci-theme-argon（与 design 抢默认主题）"
echo "  OK   luci-theme-argon 未启用"
! grep -q 'CONFIG_PACKAGE_luci-theme-fluent=y' .config \
  || fail "不应启用 luci-theme-fluent（本仓库配置口径为 design）"
echo "  OK   无 Fluent"

# files/ 不应残留任何静态主题目录（htdocs/htdocs/luci-static 等），主题一律走包构建
find files \( -iname '*vantage*' -o -iname '*fluent*' -o -iname '*argon*' \
              -o -iname '*design*' \) \
  ! -path '*/etc/uci-defaults/*' \
  -print -quit 2>/dev/null | grep -q . \
  && fail "files/ 里残留静态主题文件（应删除，主题走包构建）"
echo "  OK   files/ 无静态主题残留"
grep -q '^# CONFIG_PACKAGE_uboot-envtools is not set$' .config \
  || fail "uboot-envtools 必须关闭"
echo "  OK   uboot-envtools disabled"

# FIT rootfs 能不能挂上，取决于两个内核符号（必须落在 target config，
# 写顶层 .config 会被 make defconfig 静默丢弃）
grep -q '^CONFIG_UIMAGE_FIT_BLK=y$' target/linux/rtl9617c/config-6.18 \
  || fail "target config-6.18 缺少 CONFIG_UIMAGE_FIT_BLK=y"
grep -q '^CONFIG_MTD_ROOTFS_ROOT_DEV=y$' target/linux/generic/config-6.18 \
  || fail "generic config-6.18 缺少 CONFIG_MTD_ROOTFS_ROOT_DEV=y"
echo "  OK   UIMAGE_FIT_BLK + MTD_ROOTFS_ROOT_DEV"

# 板级注入核验
grep -q "SUPPORTED_DEVICES += youhua,pt1570-r10" target/linux/rtl9617c/image/Makefile \
  || fail "image/Makefile 缺少 SUPPORTED_DEVICES"
n_platform_board=$(grep -cE '^[[:space:]]*youhua,pt1570-r10\)$' \
  target/linux/rtl9617c/base-files/lib/upgrade/platform.sh || true)
[ "$n_platform_board" -eq 2 ] \
  || fail "platform.sh 合法 R10 case 分支 $n_platform_board 处（应为 2：check + upgrade）"
! grep -qE '^[[:space:]]*youhua,pt1570-r10[[:space:]]*\|' \
  target/linux/rtl9617c/base-files/lib/upgrade/platform.sh \
  || fail "platform.sh 存在 youhua,pt1570-r10 | 伪分支（Web 升级会失败）"
test -f target/linux/rtl9617c/dts/rtl9617c-pt1570-r10.dts \
  || fail "DTS 缺失"
echo "  OK   DTS + image/Makefile + platform.sh"

# 空配置 defconfig 会把上游默认 target 的包写成显式 =y（污染源），反向断言。
# 注意：kmod-mac80211 / kmod-cfg80211 不能放在这里 —— 2026-11-25 纯 refactor
# 基线用上游 mac80211 backport，依赖链是
#   kmod-rtw89-8852ce -> kmod-rtw89-pci -> kmod-rtw89 -> kmod-mac80211 -> kmod-cfg80211
# （见 package/kernel/mac80211/realtek.mk 与 Makefile）。它们是本机型必需的
# 正向依赖，run #26 曾因此误判"污染包"而在 diy-part2 挂掉。
for bad in kmod-mt7915e kmod-mt76-core \
           wpad-mbedtls mt7981-wo-firmware eip197-mini-firmware; do
  if grep -qE "^CONFIG_PACKAGE_${bad}=(y|m)$" .config; then
    fail "检测到污染包 ${bad}（默认 target 的包残留）"
  fi
done
echo "  OK   无 mediatek/openwrt_one 残留包"

# rtw89 核验（2026-11-25 纯 refactor 方案：上游 mac80211 backport + AP 固件包）
# 上游 299da19 把 rtw89 从"内核内置源码"改为 kmod 包 + rtl*-ap-firmware 包，
# 本仓库不再注入任何 rtw89 驱动源码；这里核验包符号与 DTS 校准链路。
for sym in kmod-rtw89-8852ce rtl8852ce-ap-firmware \
           kmod-rtw89-8192xbe rtl8192xbe-ap-firmware wpad-basic-mbedtls; do
  grep -q "^CONFIG_PACKAGE_${sym}=y$" .config \
    || fail "WiFi 配置缺 CONFIG_PACKAGE_${sym}=y（上游 299da19 方案）"
done
grep -q '^CONFIG_MTD_UBI_NVMEM=y$' target/linux/rtl9617c/config-6.18 \
  || fail "config-6.18 缺 CONFIG_MTD_UBI_NVMEM=y（factory 校准读不到）"
DTS=target/linux/rtl9617c/dts/rtl9617c-pt1570-r10.dts
grep -q 'realtek,ap-firmware' "$DTS" \
  || fail "R10 DTS 缺 realtek,ap-firmware（5G AP 固件不会被选用）"
grep -q 'reset-gpios = <&gpio_bank3 5 GPIO_ACTIVE_LOW>' "$DTS" \
  && grep -q 'reset-gpios = <&gpio_bank3 6 GPIO_ACTIVE_LOW>' "$DTS" \
  || fail "R10 DTS 缺 PCIe PERST# reset-gpios（WiFi 卡停在复位态，无 wlan）"
grep -q 'wifi_cal_radio0' "$DTS" && grep -q 'wifi_cal_radio1' "$DTS" \
  || fail "R10 DTS 未绑定 factory 校准 cell（radio0/radio1）"
grep -q '#include "rtk-taurus.dtsi"' "$DTS" \
  || fail "R10 DTS 未基于 rtk-taurus.dtsi（纯 refactor 要求）"
echo "  OK   rtw89 kmod + AP 固件包 + Taurus DTS 校准链路"

echo "===== key config ====="
grep -E '^CONFIG_TARGET_(BOARD|SUBTARGET)=' .config || true
cp .config "$ASSETS/Config-final.txt"
echo "🎉 diy-part2.sh 完成"
