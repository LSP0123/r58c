# Rockchip RK3566 hexa-core eMMC box board - Armbian board file
# Board: RK3566 BOX DEMO V10 (hd50 custom) - vendor BSP 5.10 kernel
BOARD_NAME="RK3566 BOX DEMO V10 (5.10)"
BOARDFAMILY="rk35xx"
BOARD_MAINTAINER=""
INTRODUCED="2026"
HAS_VIDEO_OUTPUT="yes"
BOOTCONFIG="rk3566-box-demo-v10-hd50-rk3566_defconfig" # dedicated board U-Boot config (fork: LSP0123/u-boot, branch next-dev-v2024.10-rk3566-box-HD50-5.10)
KERNEL_TARGET="vendor"
KERNEL_TEST_TARGET="vendor"
FULL_DESKTOP="yes"
BOOT_LOGO="desktop"
BOOT_FDT_FILE="rockchip/rk3566-box-demo-v10-hd50.dtb"
BOOT_SCENARIO="spl-blobs"
IMAGE_PARTITION_TABLE="gpt"
# Two-partition layout: separate ext4 /boot (mountable, editable DTBs) + rootfs.
BOOTFS_TYPE="ext4"

# Serial console: UART2 (0xfe660000) @ 1500000 (fiq-debugger ttyFIQ0).
# The rk35xx vendor family already defaults SERIALCON to ttyFIQ0, no override needed.

# Board-specific U-Boot: UART2 console, console enabled, device tree
# rk3566-box-demo-v10-hd50 (configs/rk3566-box-demo-v10-hd50-rk3566_defconfig
# in the fork branch next-dev-v2024.10-rk3566-box-HD50-5.10).
function post_family_config__rk3566_box_uboot_source() {
	display_alert "$BOARD" "Board-specific U-Boot (UART2 console @1500000)" "info"
	declare -g BOOTSOURCE="https://github.com/LSP0123/u-boot.git"
	declare -g BOOTBRANCH="branch:next-dev-v2024.10-rk3566-box-HD50-5.10"
	declare -g BOOTCONFIG="rk3566-box-demo-v10-hd50-rk3566_defconfig"
}

# /boot ships the whole rockchip dtb family; keep only this board's dtb so
# kernel updates still fit the /boot partition.
function pre_update_initramfs__rk3566_box_trim_boot_dtb() {
	local root_dir="${MOUNT:-${SDCARD}}"
	local dtb_dir
	display_alert "$BOARD" "Trimming /boot: keep only rk3566-box-demo-v10-hd50.dtb" "info"
	for dtb_dir in "${root_dir}"/boot/dtb-*; do
		[[ -d "${dtb_dir}" ]] || continue
		find "${dtb_dir}" -type f -name '*.dtb' -not -name 'rk3566-box-demo-v10-hd50.dtb' -delete
	done
	return 0
}
