# PT1570-R10-CI

友华 **PT1570-R10**（Realtek **RTL9617C**）的 OpenWrt FIT 固件云编译仓库。

---

## 1. 硬件规格

| 项目 | 规格 |
|---|---|
| SoC | Realtek RTL9617C，4×ARM Cortex-A55，target `rtl9617c/generic`（`aarch64_cortex-a55`） |
| 有线 | 4×GE（内部 GPHY 4 颗），面板标 LAN1–LAN4 |
| 上行 | PON（`rtl9617c-pon-control` 驱动，外部 feed；**无默认 WAN**，自行配置 VLAN/协议） |
| 5G | RTL8852CE（PCIe0 → `phy0`），rtw89 backport + AP 固件，RFE54 + cal@2000（对齐上游 H10-CU） |
| 2.4G | RTL8192XBE（PCIe1 → `phy1`），同上方案，RFE50 + cal@3000（照搬上游 H10-CU） |
| 存储 | SPI NAND + UBI 5 分区；rootfs 以 FIT 子镜像形式挂在 `/dev/fit0` |
| 按键 | reset(gpio8)、rfkill(gpio99)、lights-toggle(gpio103) |
| 灯 | 12 颗（internet / los / pon / phone / usb0 / usb1 / power / wps / lan0–3） |
| factory 卷 | `0x1000` MAC、`0x2000` 5G 校准、`0x3000` 2.4G 校准、`0x4000` BOSA、`0x5000` PON A2H |

---

### 支持的机型

| `target_model` | 机型 | Release tag | 状态 |
|---|---|---|---|
| `youhua_pt1570_r10` | 友华 PT1570-R10 | `pt1570-r10` |

---

## 2. 刷完的出厂默认值

| 项目 | 默认值 |
|---|---|
| 管理地址 | `192.168.1.1`（root 无密码，首登请自行设置） |
| 主机名 | 跟随机型，如 `PT1570-R10` |
| 5G / 2.4G | **无可用 WiFi**：SSID=`OpenWrt`、`disabled=1`，需网线进 LuCI 手动启用 |
| 面板灯 | 跟随真实网口（EPHY0..3 → LAN4..LAN1） |

> **无线口径（2026-12-05 起）**：本仓库已删除全部自研无线方案与兜底
> （SSID 注入、mac80211.uc 改写、2.4G 兜底、断流缓解、wifi-regdom、hotplug、
> 自带 regulatory.db），完全对齐上游 PT1570-H10-CU：country=CN 由上游
> `board.d/04_wireless` 提供，regdb 由 `wireless-regdb` 包提供，晶振保留靠
> 移植自上游的两枚补丁（scope 改为 R10）。**刷机后看不到 WiFi 是预期行为**，
> 不是故障；请用网线访问 `192.168.1.1`，在「网络 → 无线」启用并配置。

---

## 3. 目录结构

```
.
├── diy-part1.sh                    # feeds 之后、加载 .config 之前：注入板级/主题/补丁 + 插件 feed 自检
├── diy-part2.sh                    # 加载 .config 之后：默认值定制 + 插件选择 + 两次 defconfig + 硬断言
├── configs/
│   └── youhua_pt1570-r10.config     # 机型无关的基础包集合（机型由 target_model 决定）
├── files/                           # 原样覆盖进 rootfs（已无任何无线方案/兜底文件）
│   ├── etc/init.d/tyfza1-factory            # factory 卷提取（PON serial/MAC/BOSA；WiFi 校准已走 DTS nvmem）
│   ├── etc/uci-defaults/96-pt1570-r10-leds   # 面板灯 → 真实网口
│   └── etc/uci-defaults/99-pt1570-fit        # 时区/主机名/FIT 接线兜底
├── board/
│   ├── dts/rtl9617c-pt1570-r10.dts  # 板级 DTS（基于 rtk-taurus.dtsi，5G RFE54 / 2.4G RFE50）
│   ├── devices/pt1570-r10.mk.inc    # image/Makefile 的 Device 定义片段（新 PON 包名 + rtw89 kmod）
│   └── patches/                     # 移植自上游的 rtw89 晶振保留补丁（scope 改为 R10）
│       ├── 113-wifi-rtw89-preserve-pt1570-xtal-control.patch
│       └── 123-wifi-rtw89-preserve-pt1570-8192xb-xtal-trim.patch
├── scripts/
│   ├── apply-board.sh               # 注入 DTS + Device + sysupgrade 白名单 + 晶振补丁 + 04_wireless country CN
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
| WiFi | 上游 mac80211 backport 补丁（104/121/113/123 等） + `kmod-rtw89-8852ce` / `kmod-rtw89-8192xbe` + `rtl*-ap-firmware` 包；本仓库只移植两枚晶振补丁（scope=R10） |
| R10 板级 | 本仓库 `board/dts/rtl9617c-pt1570-r10.dts`（基于 `rtk-taurus.dtsi` 重写） |

### 致谢

- 源码基座：[`lyq1996/rtl9617c-openwrt`](https://github.com/lyq1996/rtl9617c-openwrt)
- Workflow 结构参考：P3TERX `Actions-OpenWrt`
- DTS 依据：PT1570-R10 真机 `/proc/device-tree` 全量导出（447 个属性）交叉核对

许可证随上游：GPL-2.0。刷机有风险，请先确认自己有救砖手段（U-Boot Web Failsafe / 串口）。
