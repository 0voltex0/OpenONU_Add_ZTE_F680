# SPDX-License-Identifier: GPL-2.0-only
#
# ZTE ZXHN F680 V6 (AC2100 GPON Gateway):
#  - ZX279128S (dual ARMv7 Cortex-A9), DDR3, NAND flash
#  - GPON WAN, 4x GE LAN switch ports, 1x FXS, 1x USB host port
#  - Dual-band Wi-Fi (2.4 GHz 2x2 + 5 GHz 4x4 802.11ac) on PCIe

# Stock zxboot keeps its Ethernet DMA rings at 0x41000000 / 0x41800000 while
# booting a TFTP'd uImage. Load at 0x42800040 (+64B uImage header) so bootm
# enters the payload cleanly without overlapping zxboot DMA rings.
RAMBOOT_ADDR := 0x42800040

define Build/uImage-ramboot-zx128
	$(if $(UIMAGE_TIME),SOURCE_DATE_EPOCH="$(UIMAGE_TIME)") \
	mkimage -A $(LINUX_KARCH) -O linux -T kernel -C none \
		-a $(RAMBOOT_ADDR) -e $(RAMBOOT_ADDR) \
		-n '$(call toupper,$(LINUX_KARCH)) $(VERSION_DIST) Linux-$(LINUX_VERSION)' \
		-d $@ $@.new
	mv $@.new $@
endef

ZTE_F680_V6_COMMON_PACKAGES := \
	kmod-mt7603 \
	kmod-mt7615e \
	kmod-mt7615-firmware \
	kmod-mt7663-firmware-ap \
	kmod-usb2 \
	kmod-usb3 \
	wpad-basic-mbedtls \
	nand-utils \
	ubi-utils \
	kmod-nft-fullcone \
	kmod-nft-tproxy \
	kmod-nft-socket \
	kmod-nf-tproxy \
	kmod-tun \
	kmod-tcp-bbr \
	luci-light \
	luci-app-package-manager \
	luci-theme-openonu \
	luci-i18n-base-zh-cn \
	luci-i18n-firewall-zh-cn \
	luci-i18n-package-manager-zh-cn

define Device/zte_zxhn-f680-v6
  DEVICE_VENDOR := ZTE
  DEVICE_MODEL := ZXHN F680 V6
  DEVICE_DTS := zx279128s-zte-f680-v6
  SUPPORTED_DEVICES := zte,zxhn-f680-v6 zte,f680-v6 zte,f680
  KERNEL_NAME := zImage
  KERNEL_LOADADDR := 0x40008000
  KERNEL_ENTRY := 0x40008000
  KERNEL = kernel-bin | append-dtb | uImage none
  KERNEL_INITRAMFS = kernel-bin | append-dtb | uImage-ramboot-zx128
  KERNEL_INITRAMFS_SUFFIX := .uImage
  IMAGE_SIZE := 8192k
  DEVICE_PACKAGES := $(ZTE_F680_V6_COMMON_PACKAGES)
  IMAGES := sysupgrade.bin
  IMAGE/sysupgrade.bin := zx279128-sysupgrade | append-metadata
endef
TARGET_DEVICES += zte_zxhn-f680-v6
