# PT1570-openwrt

友华 **PT1570** 系列（Realtek **RTL9617C**）的 OpenWrt FIT 固件云编译仓库，当前支持 **PT1570-R10-CU** 与 **PT1570-H10-CU** 两个机型。

---

## 1. 硬件规格

| 项目 | 规格 |
|---|---|
| SoC | Realtek RTL9617C，4×ARM Cortex-A55，target `rtl9617c/generic`（`aarch64_cortex-a55`） |
| 有线 | 4×GE（内部 GPHY 4 颗），面板标 LAN1–LAN4 |
| 上行 | PON（`rtl9617c-pon-control` 驱动，外部 feed；**无默认 WAN**，自行配置 VLAN/协议） |
| 5G | RTL8852CE（PCIe0 → `phy0`），rtw89 mac80211 backport + AP 固件，协议/信道由驱动推导（HE80 / auto） |
| 2.4G | RTL8192XBE（PCIe1 → `phy1`），同上方案（HE20 / auto） |
| 存储 | SPI NAND + UBI 5 分区；rootfs 以 FIT 子镜像形式挂在 `/dev/fit0` |
| 按键 | reset(gpio8)、rfkill(gpio99)、lights-toggle(gpio103) |
| 灯 | 12 颗（internet / los / pon / phone / usb0 / usb1 / power / wps / lan0–3） |
| factory 卷 | `0x1000` MAC、`0x2000` 5G 校准、`0x3000` 2.4G 校准、`0x4000` BOSA、`0x5000` PON A2H |

---

### 支持的机型

| `target_model` | 机型 | Release tag | 状态 |
|---|---|---|---|
| `youhua_pt1570_r10_cu` | 友华 PT1570-R10-CU | `pt1570-r10-cu` | 真机验证 |
| `youhua_pt1570_h10_cu_2p5g` | 友华 PT1570-H10-CU（2.5G 版） | `pt1570-h10-cu-2p5g` | 板型对齐真机 ITB，本仓库未真机验证 |

---

### H10-CU 机型说明

**硬件差异（vs R10）**

| 项目 | PT1570-R10 | PT1570-H10-CU |
|---|---|---|
| 网口 | 4×GE（内部 GPHY） | 1×2.5GE（外置 RTL8221B，HisGMII）+ 3×GE |
| 无线 | RTL8852CE 5G + RTL8192XBE 2.4G | RTL8852CE 5G（RFE54）+ RTL8192XB 2.4G（RFE50），双 rtw89 卡，对齐真机 ITB `youhua,pt1570-h10-cu-2p5g` |
| 校准 | DTS nvmem 直读 factory 卷 | 同 R10（factory nvmem 校准） |
| 网口/LED 布线 | EPHY0..3 → LAN4..LAN1 | 本仓库独立 case 分支（与上游 `pt1500-h10-2p5g` 同源布线，但不依赖其标签） |

**使用方法**

1. GitHub Actions → `Build PT1570` → Run workflow → `target_model` 选 `youhua_pt1570_h10_cu_2p5g`；
2. 刷机后主机名/SSID 前缀为 `PT1570-H10-CU`（如 `PT1570-H10-CU-5G` / `PT1570-H10-CU-2.4G`）。

---

## 2. 刷完的出厂默认值

| 项目 | 默认值 |
|---|---|
| 管理地址 | `192.168.1.1`（root 无密码，首登请自行设置） |
| 主机名 | 跟随机型：R10 → `PT1570-R10-CU`，H10-CU → `PT1570-H10-CU` |
| 5G | SSID `<主机名>-5G`（R10 即 `PT1570-R10-CU-5G`），**开放（无密码）** |
| 2.4G | SSID `<主机名>-2.4G`（R10 即 `PT1570-R10-CU-2.4G`），**开放（无密码）** |
| 面板灯 | 跟随真实网口（EPHY0..3 → LAN4..LAN1） |

---

## 3. 目录结构

```
.
├── diy-part1.sh                    # feeds 之后、加载 .config 之前：注入板级/主题/补丁 + 插件 feed 自检
├── diy-part2.sh                    # 加载 .config 之后：默认值定制 + 插件选择 + 两次 defconfig + 硬断言
├── configs/
│   └── youhua_pt1570-r10.config     # 机型无关的基础包集合（机型由 target_model 决定）
├── files/                           # 原样覆盖进 rootfs
│   ├── etc/hotplug.d/ieee80211/10-wifi-detect # 无线 add 后重跑 wifi config
│   ├── etc/uci-defaults/92-pt1570-r10-wifi-default  # 双频首启 SSID/加密
│   ├── etc/init.d/tyfza1-factory            # factory 卷提取（PON serial/MAC/BOSA；WiFi 校准已走 DTS nvmem）
│   ├── etc/init.d/wifi-regdom               # 开机兜底 regdomain=CN + 2.4G channel=6/HT20
│   ├── etc/uci-defaults/96-pt1570-r10-leds     # 面板灯 → 真实网口
│   ├── etc/uci-defaults/97-pt1570-r10-wifi24   # 2.4G 首启兜底
│   ├── etc/uci-defaults/98-pt1570-r10-wifi-stability  # 断流缓解
│   ├── etc/uci-defaults/99-pt1570-fit          # 时区/主机名/FIT 接线兜底
│   └── lib/firmware/regulatory.db(+.p7s)       # 带签名的无线法规库（5G 必需）
├── board/
│   ├── dts/rtl9617c-pt1570-r10.dts  # R10 板级 DTS（基于 rtk-taurus.dtsi 重写，Taurus compatible）
│   ├── dts/rtl9617c-pt1570-h10-cu-2p5g.dts  # H10-CU 板级 DTS（对齐真机 ITB：5G rfe54 / 2.4G rfe50 + FIT 自洽启动）
│   ├── devices/pt1570-r10.mk.inc    # R10 的 Device 定义片段（新 PON 包名 + rtw89 kmod）
│   └── devices/pt1570-h10-cu-2p5g.mk.inc # H10-CU 的 Device 定义片段
├── scripts/
│   ├── apply-board.sh               # 注入 DTS + Device + sysupgrade 白名单（r10 / h10-cu-2p5g 通用）
│   ├── apply-r10-extras.sh          # R10 专属：02_network 独立 case 注入（不依赖上游锚点，无条件跑）
│   ├── apply-h10cu-extras.sh        # H10-CU 专属：board.d 注册 + hostapd DRIVER 默认值（仅选中时跑）
│   ├── overlay-theme.sh             # 拉库 ucode 版 design + 清 argon 残留（适配外部 feed PON 包）
│   ├── patch-upstream.sh            # 上游修补：fitblk 4MiB 上限 + NI EEE/LPI 关闭
│   ├── preflight.sh                 # 静态自检，编译前跑，任何 FAIL 立即终止
│   └── verify-fit-boot.py           # 产物 FIT 结构 + bootargs 可启动性校验
├── .github/workflows/
│   └── Build-PT1570-R10.yml         # 唯一 workflow（含插件选择 / 产物校验 / Release）
└── ──（无 .gitattributes/.gitignore：行尾由 workflow 归一化兜底，编译产物不入库）
```

---

## 4. 上游与致谢

### 上游基座（纯 refactor 单基线，跟随 refactor 分支）

| 项目 | 值 |
|---|---|
| 克隆基线 `SOURCE_REF` | `refactor`|
| PON 包 | 外部 feed `crysister/rtl9617c-packages`（`rtl9617c-pon-control` / `luci-app-rtl9617c-pon`） |
| QoS 包 | 同 feed，`luci-app-rtl9617c-qos-v2` + `kmod-rtl9617c-dpi`（默认） / `luci-app-rtl9617c-qos`（可选） |
| PE 卸载 | 同 feed，`rtl9617c-pe-offload` + `kmod-rtl9617c-pe` + `luci-app-rtl9617c-pe`（默认编） |
| WiFi | 上游 mac80211 backport 补丁(100-103) + `kmod-rtw89-8852ce` / `kmod-rtw89-8192xbe` + `rtl*-ap-firmware` 包 |

### 致谢

- 源码基座：[`lyq1996/rtl9617c-openwrt`](https://github.com/lyq1996/rtl9617c-openwrt)
- Workflow 结构参考：P3TERX `Actions-OpenWrt`

许可证随上游：GPL-2.0。刷机有风险，请先确认自己有救砖手段（U-Boot Web Failsafe / 串口）。
