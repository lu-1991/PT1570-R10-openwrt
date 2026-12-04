# SPDX-License-Identifier: GPL-2.0-only
# PT1570-H10-CU（rtw89 实验板）Device 定义，插入到
# target/linux/rtl9617c/image/Makefile 的 BuildImage eval 行之前。
# 注意：本文件注释里禁止出现注入锚点的字面量（marker），否则后续注入
# 会命中注释里的文字、把块插进注释中间，make 直接 missing separator。
# 来源：xcc360/PT1570-R10-Actions boards/pt1570-h10-cu-2p5g（实机跑通的实验配置），
# 2026-12-04 按本仓库 R10 的口径调整：
#   * 镜像构建块对齐 R10（显式 fit sysupgrade.itb + recovery initramfs，
#     同一 flash 布局：spi-nand ubi 卷 volname=fit）；
#   * luci-theme-argon -> luci-theme-design（本仓库已弃 argon）；
#   * wpad 用 basic-mbedtls（与 R10/.config 一致，避免与 wpad-openssl 抢包；
#     xcc 原配置用 wpad-openssl，如需 WPA3 可自行换）；
#   * 保留 xcc 的调试工具（iperf3/ethtool/ip-full/curl/htop/openssl-util/socat，
#     实验板测试 2.5G/WiFi 用得上；spi-nand 251MB UBI 分区，无空间压力）。
# profile 名 youhua_pt1570_h10_cu_2p5g 下划线会被转成 youhua,pt1570,h10,cu，
# 与 compatible（youhua,pt1570-h10-cu-2p5g）对不上，
# 必须显式追加正确值 youhua,pt1570-h10-cu-2p5g。

define Device/youhua_pt1570_h10_cu_2p5g
  DEVICE_VENDOR := Youhua
  DEVICE_MODEL := PT1570-H10-CU
  # 只影响显示文本，不进文件名、不参与 sysupgrade 机型校验（那用 SUPPORTED_DEVICES）。
  DEVICE_VARIANT := UBI
  SUPPORTED_DEVICES += youhua,pt1570-h10-cu-2p5g
  DEVICE_DTS := rtl9617c-pt1570-h10-cu-2p5g
  DEVICE_DTS_DIR := ../dts
  DEVICE_PACKAGES := fitblk rtl9617c-pon-control luci-app-rtl9617c-pon \
	wpad-basic-mbedtls kmod-rtw89-8852ce rtl8852ce-ap-firmware \
	kmod-rtw89-8192xbe rtl8192xbe-ap-firmware \
	ubi-utils nand-utils iw wifi-scripts wireless-regdb \
	kmod-gpio-button-hotplug kmod-usb3 kmod-usb-storage kmod-usb-storage-uas \
	block-mount kmod-fs-vfat kmod-fs-ext4 kmod-nls-utf8 \
	luci luci-ssl luci-proto-ppp luci-app-firewall uhttpd uhttpd-mod-ubus \
	firewall4 dnsmasq luci-theme-design luci-i18n-base-zh-cn luci-i18n-firewall-zh-cn \
	luci-mod-system iperf3 ethtool ip-full curl htop openssl-util socat
  KERNEL := kernel-bin | gzip
  KERNEL_INITRAMFS := kernel-bin | gzip | \
	fit gzip $$(KDIR)/image-rtl9617c-pt1570-h10-cu-2p5g.dtb with-initrd | pad-to 128k
  KERNEL_INITRAMFS_SUFFIX := -recovery.itb
  FILESYSTEMS := squashfs
  IMAGES := sysupgrade.itb
  IMAGE/sysupgrade.itb := append-kernel | \
	fit gzip $$(KDIR)/image-rtl9617c-pt1570-h10-cu-2p5g.dtb external-static-with-rootfs | \
	pad-rootfs | append-metadata
endef
TARGET_DEVICES += youhua_pt1570_h10_cu_2p5g
