# SPDX-License-Identifier: GPL-2.0-only

PART_NAME=firmware
REQUIRE_IMAGE_METADATA=1
# stage2 switches to a RAM rootfs before running platform_check_image() and
# platform_do_upgrade(); copy the helpers not present in the default RAMFS list.
RAMFS_COPY_BIN="sha256sum mktemp head nanddump"

# ZTE ZXHN F680 V6 (zte,zxhn-f680-v6): single sysupgrade tar carrying the
# kernel2 payload, openwrt squashfs and vendor_header; written
# kernel2 -> rootfs -> vendor_header with read-back checks while
# Bootloader, kernel1, rootfs_data and other stock partitions are left untouched.
ZTE_F680_V6_BOARD_DIR="sysupgrade-zte_zxhn-f680-v6"
ZTE_F680_V6_KERNEL_SIZE=$((0x380000))
ZTE_F680_V6_ROOT_MAX=$((0x800000))
ZTE_F680_V6_VHDR_SIZE=512
ZTE_F680_V6_TMPDIR="/tmp/zxf680-upgrade"

ZTE_F680_V6_KERNEL_CRC_LEN=$((0x37fdcc))

# Same write-permission check as target/linux/zte/base-files/lib/upgrade/platform.sh.
zte_mtd_is_writeable() {
	local idx="$1" flags

	[ -n "$idx" ] && [ -r "/sys/class/mtd/mtd${idx}/flags" ] || return 1
	flags="$(cat "/sys/class/mtd/mtd${idx}/flags" 2>/dev/null)"
	[ -n "$flags" ] && [ $(( flags & 0x400 )) -ne 0 ]
}

# gzip's trailer stores the IEEE/zlib CRC32 of its input in little-endian
# byte order, matching the on-flash vendor_header fields.  BusyBox gzip is
# always present in the base rootfs, so this avoids a separate crc32 applet.
zte_f680_v6_crc32_pipe() {
	gzip -c | tail -c 8 | dd bs=1 count=4 2>/dev/null | \
		hexdump -v -n 4 -e '1/1 "%02x"'
}

zte_f680_v6_check_part() {
	local name="$1" want_size="$2" want_ofs="$3"
	local idx size ofs

	ZTE_F680_V6_IDX=""
	idx="$(find_mtd_index "$name")"
	case "$idx" in
	""|*[!0-9]*)
		v "ZXHN F680 V6: \"$name\" MTD partition not found (or not unique)"
		return 1
		;;
	esac

	size="$(sed -n "s/^mtd${idx}: \([0-9a-fA-F]*\) .*/\1/p" /proc/mtd)"
	if [ -z "$size" ] || [ $((0x$size)) -ne $((want_size)) ]; then
		v "ZXHN F680 V6: mtd${idx} \"$name\" size 0x${size:-?} is not $want_size"
		return 1
	fi

	ofs="$(cat "/sys/class/mtd/mtd${idx}/offset" 2>/dev/null)"
	case "$ofs" in
	""|*[!0-9]*)
		v "ZXHN F680 V6: cannot read the offset of mtd${idx} \"$name\""
		return 1
		;;
	esac
	if [ "$ofs" -ne $((want_ofs)) ]; then
		v "ZXHN F680 V6: mtd${idx} \"$name\" offset $ofs is not $((want_ofs)) ($want_ofs)"
		return 1
	fi

	if ! zte_mtd_is_writeable "$idx" || [ ! -c "/dev/mtd${idx}" ]; then
		v "ZXHN F680 V6: mtd${idx} \"$name\" is read-only or has no /dev node"
		return 1
	fi

	ZTE_F680_V6_IDX="$idx"
}

# Sets ZTE_F680_V6_KMTD, ZTE_F680_V6_RMTD and ZTE_F680_V6_VMTD.
zte_f680_v6_check_layout() {
	ZTE_F680_V6_KMTD=""
	ZTE_F680_V6_RMTD=""
	ZTE_F680_V6_VMTD=""

	zte_f680_v6_check_part kernel2 0x380000 0x2000000 || return 1
	ZTE_F680_V6_KMTD="$ZTE_F680_V6_IDX"
	zte_f680_v6_check_part openwrt 0x800000 0x3400000 || return 1
	ZTE_F680_V6_RMTD="$ZTE_F680_V6_IDX"
	zte_f680_v6_check_part vendor_header 0x20000 0x33e0000 || return 1
	ZTE_F680_V6_VMTD="$ZTE_F680_V6_IDX"
}

# Read a byte range from a file inside the sysupgrade tar as lowercase hex.
zte_f680_v6_tar_hex() {
	local img="$1" cmd="$2" path="$3" skip="$4" count="$5"

	($cmd < "$img" | tar xOf - "$path" 2>/dev/null | \
		dd bs=1 skip="$skip" count="$count" 2>/dev/null | \
		hexdump -v -n "$count" -e '1/1 "%02x"') 2>/dev/null
}

zte_f680_v6_check_image() {
	local img="$1"
	local cmd ftype ksz kmagic umagic rsz rtype vsz vmagic vklen
	local vtmp k_crc hcrc1 hcrc2 v_crc

	zte_f680_v6_check_layout || {
		v "ZXHN F680 V6: flash layout check failed; refusing"
		return 1
	}

	cmd="$(identify_if_gzip "$img")cat"
	ftype="$(identify "$img" "$cmd" "")"
	case "$ftype" in
	fit|ubi|ubifs|squashfs)
		v "ZXHN F680 V6: refusing a bare $ftype image; use the *-squashfs-sysupgrade.bin"
		return 1
		;;
	esac

	if ! ($cmd < "$img" | tar tf - 2>/dev/null) | grep -qx "$ZTE_F680_V6_BOARD_DIR/"; then
		v "ZXHN F680 V6: not a sysupgrade tar for this board (no $ZTE_F680_V6_BOARD_DIR/)"
		return 1
	fi

	nand_verify_tar_file "$img" "$cmd" || {
		v "ZXHN F680 V6: sysupgrade tar is damaged"
		return 1
	}

	if ! ($cmd < "$img" | tar xOf - "$ZTE_F680_V6_BOARD_DIR/CONTROL" 2>/dev/null) | \
			grep -qx "BOARD=zte_zxhn-f680-v6"; then
		v "ZXHN F680 V6: missing or mismatched CONTROL"
		return 1
	fi

	ksz="$( ($cmd < "$img" | tar xOf - "$ZTE_F680_V6_BOARD_DIR/kernel" 2>/dev/null | wc -c) 2>/dev/null )"
	case "$ksz" in
	""|*[!0-9]*) ksz=0 ;;
	esac
	if [ "$ksz" -ne "$ZTE_F680_V6_KERNEL_SIZE" ]; then
		v "ZXHN F680 V6: kernel is $ksz bytes, expected kernel2 payload ($ZTE_F680_V6_KERNEL_SIZE bytes)"
		return 1
	fi

	kmagic="$(zte_f680_v6_tar_hex "$img" "$cmd" "$ZTE_F680_V6_BOARD_DIR/kernel" 0 4)"
	if [ "$kmagic" != "33333333" ]; then
		v "ZXHN F680 V6: kernel2 payload has no ZTE slot marker (${kmagic:-missing})"
		return 1
	fi

	umagic="$(zte_f680_v6_tar_hex "$img" "$cmd" "$ZTE_F680_V6_BOARD_DIR/kernel" 32 4)"
	if [ "$umagic" != "27051956" ]; then
		v "ZXHN F680 V6: kernel2 payload has no legacy uImage header at +0x20 (${umagic:-missing})"
		return 1
	fi

	rsz="$( ($cmd < "$img" | tar xOf - "$ZTE_F680_V6_BOARD_DIR/root" 2>/dev/null | wc -c) 2>/dev/null )"
	rtype="$(identify_tar "$img" "$cmd" "$ZTE_F680_V6_BOARD_DIR/root")"
	case "$rsz" in
	""|*[!0-9]*) rsz=0 ;;
	esac
	if [ "$rsz" -le 0 ] || [ "$rsz" -gt "$ZTE_F680_V6_ROOT_MAX" ] || \
			[ "$rtype" != "squashfs" ]; then
		v "ZXHN F680 V6: root in the image is not squashfs or exceeds openwrt max (${rtype:-missing}, $rsz bytes)"
		return 1
	fi

	vsz="$( ($cmd < "$img" | tar xOf - "$ZTE_F680_V6_BOARD_DIR/vendor_header" 2>/dev/null | wc -c) 2>/dev/null )"
	case "$vsz" in
	""|*[!0-9]*) vsz=0 ;;
	esac
	if [ "$vsz" -ne "$ZTE_F680_V6_VHDR_SIZE" ]; then
		v "ZXHN F680 V6: vendor_header is $vsz bytes, expected $ZTE_F680_V6_VHDR_SIZE"
		return 1
	fi

	vmagic="$(zte_f680_v6_tar_hex "$img" "$cmd" "$ZTE_F680_V6_BOARD_DIR/vendor_header" 244 16)"
	if [ "$vmagic" != "333333336666666699999999cccccccc" ]; then
		v "ZXHN F680 V6: vendor_header has an unexpected slot marker (${vmagic:-missing})"
		return 1
	fi

	vklen="$(zte_f680_v6_tar_hex "$img" "$cmd" "$ZTE_F680_V6_BOARD_DIR/vendor_header" 52 4)"
	if [ "$vklen" != "ccfd3700" ]; then
		v "ZXHN F680 V6: vendor_header kernel CRC length is not 0x37fdcc (${vklen:-missing})"
		return 1
	fi

	vtmp="$(mktemp /tmp/zxf680-vhdr.XXXXXX)" || {
		v "ZXHN F680 V6: cannot create temporary file for CRC validation"
		return 1
	}
	if ! ($cmd < "$img" | tar xOf - "$ZTE_F680_V6_BOARD_DIR/vendor_header" > "$vtmp" 2>/dev/null); then
		rm -f "$vtmp"
		v "ZXHN F680 V6: cannot extract vendor_header for CRC validation"
		return 1
	fi

	v_crc="$(dd if="$vtmp" bs=1 skip=60 count=4 2>/dev/null | \
		hexdump -v -n 4 -e '1/1 "%02x"')"
	k_crc="$( ($cmd < "$img" | tar xOf - "$ZTE_F680_V6_BOARD_DIR/kernel" 2>/dev/null | \
		tail -c +33 | head -c "$ZTE_F680_V6_KERNEL_CRC_LEN" | \
		zte_f680_v6_crc32_pipe) 2>/dev/null )"
	if [ -z "$k_crc" ] || [ "$k_crc" != "$v_crc" ]; then
		rm -f "$vtmp"
		v "ZXHN F680 V6: kernel2 CRC32 $k_crc does not match vendor_header $v_crc"
		return 1
	fi

	hcrc1="$(head -c 164 "$vtmp" | zte_f680_v6_crc32_pipe)"
	v_crc="$(dd if="$vtmp" bs=1 skip=164 count=4 2>/dev/null | \
		hexdump -v -n 4 -e '1/1 "%02x"')"
	if [ "$hcrc1" != "$v_crc" ]; then
		rm -f "$vtmp"
		v "ZXHN F680 V6: vendor_header CRC1 $hcrc1 does not match $v_crc"
		return 1
	fi

	hcrc2="$(head -c 508 "$vtmp" | zte_f680_v6_crc32_pipe)"
	v_crc="$(dd if="$vtmp" bs=1 skip=508 count=4 2>/dev/null | \
		hexdump -v -n 4 -e '1/1 "%02x"')"
	if [ "$hcrc2" != "$v_crc" ]; then
		rm -f "$vtmp"
		v "ZXHN F680 V6: vendor_header CRC2 $hcrc2 does not match $v_crc"
		return 1
	fi
	rm -f "$vtmp"

	return 0
}

zte_f680_v6_write_part() {
	local name="$1" idx="$2" file="$3" size="$4" sha="$5"
	local dev="/dev/mtd${idx}" try=1 actual

	while :; do
		v "ZXHN F680 V6: erasing $dev ($name)..."
		if flash_erase "$dev" 0 0; then
			v "ZXHN F680 V6: writing $name ($size bytes) to $dev, try $try/3..."
			if nandwrite -p "$dev" "$file"; then
				sync
				actual="$(nanddump -q --bb=skipbad "$dev" 2>/dev/null | \
					head -c "$size" | sha256sum | cut -d' ' -f1)"
				if [ "$actual" = "$sha" ]; then
					return 0
				fi
				v "ZXHN F680 V6: $name read-back SHA-256 mismatch (got ${actual:-none}, want $sha)"
			else
				v "ZXHN F680 V6: nandwrite $dev failed"
			fi
		else
			v "ZXHN F680 V6: flash_erase $dev failed"
		fi

		[ "$try" -ge 3 ] && return 1
		try=$((try + 1))
		v "ZXHN F680 V6: retrying $name write ($try/3)..."
	done
}

zte_f680_v6_hold() {
	local msg="$*"

	v "ZXHN F680 V6: $msg"
	v "ZXHN F680 V6: flash may be half written; NOT rebooting."
	v "ZXHN F680 V6: image kept at $ZTE_F680_V6_IMG; extracted files in $ZTE_F680_V6_TMPDIR"
	echo "ZXHN F680 V6 sysupgrade: $msg; flash may be half written, not rebooting" > /dev/kmsg 2>/dev/null
	sync

	while :; do
		if [ -c /dev/console ]; then
			/bin/busybox ash < /dev/console > /dev/console 2>&1
		fi
		sleep 10
	done
}

zte_f680_v6_do_upgrade() {
	local img="$1"
	local cmd ktmp rtmp vtmp ksha rsha vsha rsz

	zte_f680_v6_check_image "$img" || {
		v "ZXHN F680 V6: image validation failed; flash untouched"
		return 1
	}

	cmd="$(identify_if_gzip "$img")cat"
	ZTE_F680_V6_IMG="$img"
	rm -rf "$ZTE_F680_V6_TMPDIR"
	mkdir -p "$ZTE_F680_V6_TMPDIR" || {
		v "ZXHN F680 V6: cannot create $ZTE_F680_V6_TMPDIR; flash untouched"
		return 1
	}
	ktmp="$ZTE_F680_V6_TMPDIR/kernel2.bin"
	rtmp="$ZTE_F680_V6_TMPDIR/root.squashfs"
	vtmp="$ZTE_F680_V6_TMPDIR/vendor_header.bin"

	if ! $cmd < "$img" | tar xOf - "$ZTE_F680_V6_BOARD_DIR/root" > "$rtmp" || \
	   [ ! -s "$rtmp" ]; then
		rm -rf "$ZTE_F680_V6_TMPDIR"
		v "ZXHN F680 V6: cannot extract rootfs; flash untouched"
		return 1
	fi
	if ! $cmd < "$img" | tar xOf - "$ZTE_F680_V6_BOARD_DIR/kernel" > "$ktmp" || \
	   [ ! -s "$ktmp" ]; then
		rm -rf "$ZTE_F680_V6_TMPDIR"
		v "ZXHN F680 V6: cannot extract kernel2; flash untouched"
		return 1
	fi
	if ! $cmd < "$img" | tar xOf - "$ZTE_F680_V6_BOARD_DIR/vendor_header" > "$vtmp" || \
	   [ ! -s "$vtmp" ]; then
		rm -rf "$ZTE_F680_V6_TMPDIR"
		v "ZXHN F680 V6: cannot extract vendor_header; flash untouched"
		return 1
	fi

	rsz="$(wc -c < "$rtmp")"
	ksha="$(sha256sum "$ktmp" | cut -d' ' -f1)"
	rsha="$(sha256sum "$rtmp" | cut -d' ' -f1)"
	vsha="$(sha256sum "$vtmp" | cut -d' ' -f1)"

	zte_f680_v6_write_part kernel2 "$ZTE_F680_V6_KMTD" "$ktmp" "$ZTE_F680_V6_KERNEL_SIZE" "$ksha" || \
		zte_f680_v6_hold "writing kernel2 (mtd$ZTE_F680_V6_KMTD) failed"

	zte_f680_v6_write_part openwrt "$ZTE_F680_V6_RMTD" "$rtmp" "$rsz" "$rsha" || \
		zte_f680_v6_hold "writing rootfs (mtd$ZTE_F680_V6_RMTD openwrt) failed"

	zte_f680_v6_write_part vendor_header "$ZTE_F680_V6_VMTD" "$vtmp" "$ZTE_F680_V6_VHDR_SIZE" "$vsha" || \
		zte_f680_v6_hold "writing vendor_header (mtd$ZTE_F680_V6_VMTD) failed"

	rm -rf "$ZTE_F680_V6_TMPDIR"

	if [ "${SAVE_CONFIG:-1}" -eq 0 ]; then
		local dmts
		dmts="$(find_mtd_index rootfs_data)"
		if [ -n "$dmts" ] && [ -c "/dev/mtd$dmts" ]; then
			v "ZXHN F680 V6: sysupgrade -n requested; wiping rootfs_data (mtd$dmts)"
			command -v ubidetach >/dev/null 2>&1 && ubidetach -m "$dmts" >/dev/null 2>&1 || true
			flash_erase -q "/dev/mtd$dmts" 0 0 || v "ZXHN F680 V6: warning: rootfs_data erase returned $?"
		fi
	fi

	v "ZXHN F680 V6: sysupgrade done, kernel2 sha256 $ksha verified"
	sync
	return 0
}

platform_check_image() {
	[ "$#" -gt 1 ] && return 1

	case "$(board_name)" in
	zte,zxhn-f680-v6)
		zte_f680_v6_check_image "$1"
		;;
	*)
		v "Unsupported zx279128 board: $(board_name)"
		return 1
		;;
	esac
}

platform_do_upgrade() {
	case "$(board_name)" in
	zte,zxhn-f680-v6)
		zte_f680_v6_do_upgrade "$1"
		;;
	*)
		default_do_upgrade "$1"
		;;
	esac
}
