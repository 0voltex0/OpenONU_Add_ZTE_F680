# SPDX-License-Identifier: GPL-2.0-only
#
# ZTE ZXHN F680 V6 (ZX279128S dual ARMv7 Cortex-A9 @ 800 MHz):
#  - 128 MiB DDR3 (0x40000000-0x48000000), 128 MiB SPI-NAND, GPON WAN, GE LAN switch, USB host
#  - MT7615AN (5 GHz) + MT7603EN (2.4 GHz) on PCIe

# Use 0x40008000 (standard ARM zImage load/entry base inside the 128 MiB
# 0x40000000-0x48000000 RAM window) and stage TFTP/uImage transfers above
# active buffers (e.g. 0x43000000) so U-Boot stack/high RAM and DMA rings
# are not overwritten during decompression.
F680_V6_RAMBOOT_ADDR := 0x40008000

define Build/uImage-ramboot-f680-v6
	$(if $(UIMAGE_TIME),SOURCE_DATE_EPOCH="$(UIMAGE_TIME)") \
	mkimage -A $(LINUX_KARCH) -O linux -T kernel -C none \
		-a $(F680_V6_RAMBOOT_ADDR) -e $(F680_V6_RAMBOOT_ADDR) \
		-n '$(call toupper,$(LINUX_KARCH)) $(VERSION_DIST) Linux-$(LINUX_VERSION)' \
		-d $@ $@.new
	mv $@.new $@
endef

ZTE_F680_V6_COMMON_PACKAGES := \
	kmod-mt7603 \
	kmod-mt7615e \
	kmod-mt7615-firmware \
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
  DEVICE_DTS := zx279128-zte-f680-v6
  SUPPORTED_DEVICES := zte,zxhn-f680-v6 zte,f680-v6 zte,f680
  KERNEL_NAME := zImage
  KERNEL_LOADADDR := 0x40008000
  KERNEL_ENTRY := 0x40008000
  KERNEL = kernel-bin | append-dtb | uImage none
  KERNEL_INITRAMFS = kernel-bin | append-dtb | uImage-ramboot-f680-v6
  KERNEL_INITRAMFS_SUFFIX := .uImage
  IMAGE_SIZE := 8192k
  DEVICE_PACKAGES := $(ZTE_F680_V6_COMMON_PACKAGES)
  IMAGES := sysupgrade.bin
  IMAGE/sysupgrade.bin := zx279128-sysupgrade | append-metadata
endef
TARGET_DEVICES += zte_zxhn-f680-v6
