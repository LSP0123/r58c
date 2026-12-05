# Rockchip RK3588 octa core 4/8GB RAM SoC eMMC USB3 mini-HDMI eDP touch LTE-modem
BOARD_NAME="LX-R58CH V10"
BOARDFAMILY="rockchip-rk3588"
BOARD_MAINTAINER="" # TODO: set your GitHub handle before submitting
INTRODUCED="2026"
BOOTCONFIG="lz-rk58ch-rk3588_defconfig" # dedicated board U-Boot config (fork: LSP0123/u-boot, branch next-dev-v2024.10-lz-rk58ch)
KERNEL_TARGET="vendor"
KERNEL_TEST_TARGET="vendor"
FULL_DESKTOP="yes"
BOOT_LOGO="desktop"
BOOT_FDT_FILE="rockchip/rk3588-lz-rk58ch.dtb"
BOOT_SCENARIO="spl-blobs"
IMAGE_PARTITION_TABLE="gpt"
# Keep the classic two-partition layout: separate ext4 /boot partition
# (easy to mount/edit boot.scr, armbianEnv.txt, DTBs from any host)
# plus the rootfs partition.
BOOTFS_TYPE="ext4"

# Serial console: UART2 on the M2 pins (GPIO3_B1/B2), fiq-debugger
# (ttyFIQ0 @ 1500000). The rockchip-rk3588 family already defaults SERIALCON
# to ttyFIQ0 on the vendor branch, so no override is needed here.

# Trim the shared vendor kernel config for this board (appended entries
# win in Kconfig): the GPU runs on the mainline Panthor DRM KMD (see the
# board DTS &gpu_panthor), so the whole vendor Mali kbase DDK family is
# unused and only bloats vmlinuz. The append happens before the kernel
# build reads the config file.
function post_family_config__lz_rk58ch_kernel_config_trim() {
	display_alert "$BOARD" "Kernel config trim: vendor Mali kbase off (Panther GPU stack)" "info"
	cat >> "${SRC}/config/kernel/linux-rk35xx-vendor.config" << 'EOF'
# --- lx-rk58ch board trim (appended; later entries win in Kconfig) ---
# GPU runs on the mainline Panthor DRM KMD (&gpu_panthor in the board DTS);
# the vendor Mali kbase DDK (MIDGARD + VALHALL, incl. EXPERT/DEBUG paths)
# is unused dead weight in vmlinuz.
# CONFIG_MALI_MIDGARD is not set
# CONFIG_MALI_VALHALL is not set
EOF
}

# /boot only ever loads rockchip/rk3588-lz-rk58ch.dtb (BOOT_FDT_FILE), but
# the dtb package ships the whole rockchip family (~116 MB), which fills the
# 230 MB ext4 /boot partition to 97%. Keep only this board's dtb so future
# kernel updates still fit. Runs after the kernel deb is installed and
# before update-initramfs.
function pre_update_initramfs__lz_rk58ch_trim_boot_dtb() {
	local root_dir="${MOUNT:-${SDCARD}}"
	local dtb_dir
	display_alert "$BOARD" "Trimming /boot: keep only rk3588-lz-rk58ch.dtb" "info"
	for dtb_dir in "${root_dir}"/boot/dtb-*; do
		[[ -d "${dtb_dir}" ]] || continue
		find "${dtb_dir}" -type f -name '*.dtb' -not -name 'rk3588-lz-rk58ch.dtb' -delete
	done
	return 0
}

function post_family_tweaks__lz_rk58ch_naming_audios() {
	display_alert "$BOARD" "Renaming lz-rk58ch audios" "info"

	mkdir -p $SDCARD/etc/udev/rules.d/
	echo 'SUBSYSTEM=="sound", ENV{ID_PATH}=="platform-es8388-sound", ENV{SOUND_DESCRIPTION}="ES8388 Audio"' > $SDCARD/etc/udev/rules.d/90-naming-audios.rules

	return 0
}

# Belt-and-braces for the vendor U-Boot cmdline fixup: the vendor booti
# merges the kernel-DTB /chosen bootargs into the environment and
# replaces the FIRST root= token (the Android PARTUUID fixup). The board
# kernel DTS already deletes /chosen/bootargs (the primary fix), but if a
# boot path ever merges a DTB that still carries one, this keeps a
# working root: the kernel uses the LAST root= token it sees.
function post_family_tweaks__lz_rk58ch_bootcmd_root_guard() {
	display_alert "$BOARD" "Applying boot.cmd root= guard" "info"

	sed -i 's|setenv bootargs "root=|setenv bootargs "root=/dev/null root=|' $SDCARD/boot/boot.cmd
	mkimage -C none -A arm -T script -d $SDCARD/boot/boot.cmd $SDCARD/boot/boot.scr

	return 0
}

# Touch-to-wake shim. Touch events reach mutter, but a blank (locked)
# panel ignores touch-type input and only unblanks on key-type events.
# lz-wake-helper watches the ILI2511 touchscreen evdev node and, while
# the panel is blank, injects a KEY_ENTER press through uinput on the
# first touch-down so the lock screen lights up. Validated on hardware.
# Deployed as a Python script + systemd service (no deb package needed;
# .csc hooks write files directly into the image).
function post_family_tweaks__lz_rk58ch_touch_wake_helper() {
	display_alert "$BOARD" "Installing touch-to-wake helper" "info"

	run_host_command_logged mkdir -pv "${SDCARD}/usr/local/sbin"

	cat <<- WAKE_HELPER_SCRIPT > "${SDCARD}/usr/local/sbin/lz-wake-helper.py"
		#!/usr/bin/env python3
		# lz-wake-helper: touch-to-wake shim.
		# The ILI2511 touch events reach mutter, but a blank (locked)
		# screen ignores touch-type events: only key-type events
		# unblank the panel. This daemon watches the touchscreen
		# evdev node and, while the panel is blank, injects a
		# KEY_ENTER press through uinput on the first touch-down.
		import ctypes
		import fcntl
		import os
		import re
		import select
		import struct
		import time

		BL_PATH = "/sys/class/backlight/backlight/bl_power"
		BLANK = "4"
		EV_KEY, EV_SYN = 0x01, 0x00
		BTN_TOUCH = 330
		KEY_ENTER = 28
		DEBOUNCE = 2.0

		INPUT_EVENT = struct.Struct("2QHHi")

		def find_touch_dev():
		    txt = open("/proc/bus/input/devices").read()
		    blocks = txt.split("\n\n")
		    for b in blocks:
		        if "ILI210x Touchscreen" in b:
		            m = re.search(r"Handlers=.*?(event\d+)", b)
		            if m:
		                return "/dev/input/" + m.group(1)
		    return None

		class uinput_user_dev(ctypes.Structure):
		    _fields_ = [
		        ("name", ctypes.c_char * 80),
		        ("id", ctypes.c_uint16 * 4),
		        ("ff_effects_max", ctypes.c_uint32),
		        ("absmax", ctypes.c_int32 * 64),
		        ("absmin", ctypes.c_int32 * 64),
		        ("absfuzz", ctypes.c_int32 * 64),
		        ("absflat", ctypes.c_int32 * 64),
		    ]

		def make_uinput():
		    fd = os.open("/dev/uinput", os.O_RDWR | os.O_NONBLOCK)
		    fcntl.ioctl(fd, 0x40045564, EV_KEY)
		    fcntl.ioctl(fd, 0x40045565, KEY_ENTER)
		    dev = uinput_user_dev()
		    dev.name = b"lz-wake-key"
		    dev.id[0] = 0x06
		    os.write(fd, bytes(dev))
		    fcntl.ioctl(fd, 0x5501, 0)
		    return fd

		def key_tap(kfd):
		    now = time.time()
		    os.write(kfd, INPUT_EVENT.pack(int(now), int((now % 1) * 1e6), EV_KEY, KEY_ENTER, 1))
		    os.write(kfd, INPUT_EVENT.pack(int(time.time()), 0, EV_SYN, 0, 0))
		    time.sleep(0.03)
		    now = time.time()
		    os.write(kfd, INPUT_EVENT.pack(int(now), int((now % 1) * 1e6), EV_KEY, KEY_ENTER, 0))
		    os.write(kfd, INPUT_EVENT.pack(int(time.time()), 0, EV_SYN, 0, 0))

		def blank():
		    try:
		        return open(BL_PATH).read().strip()
		    except OSError:
		        return ""

		def main():
		    while True:
		        dev = find_touch_dev()
		        if dev:
		            break
		        time.sleep(2)
		    t_fd = os.open(dev, os.O_RDONLY | os.O_NONBLOCK)
		    k_fd = make_uinput()
		    print("watching", dev, flush=True)
		    last = 0.0
		    while True:
		        fds, _, _ = select.select([t_fd], [], [], 30)
		        if not fds:
		            continue
		        try:
		            data = os.read(t_fd, 24576)
		        except BlockingIOError:
		            continue
		        for off in range(0, len(data) - 15, 24):
		            _, _, etype, code, value = INPUT_EVENT.unpack_from(data, off)
		            if etype == EV_KEY and code == BTN_TOUCH and value == 1:
		                if time.monotonic() - last < DEBOUNCE:
		                    continue
		                if blank() == BLANK:
		                    key_tap(k_fd)
		                    last = time.monotonic()
		                    print("wake injected", time.strftime("%T"), flush=True)

		if __name__ == "__main__":
		    main()
	WAKE_HELPER_SCRIPT
	run_host_command_logged chmod -v +x "${SDCARD}/usr/local/sbin/lz-wake-helper.py"

	run_host_command_logged mkdir -pv "${SDCARD}/etc/systemd/system"

	cat <<- WAKE_HELPER_SERVICE > "${SDCARD}/etc/systemd/system/lz-wake-helper.service"
		[Unit]
		Description=LX-R58CH Touch-to-Wake Helper
		After=multi-user.target

		[Service]
		Type=simple
		ExecStart=/usr/local/sbin/lz-wake-helper.py
		Restart=on-failure
		RestartSec=3

		[Install]
		WantedBy=multi-user.target
	WAKE_HELPER_SERVICE
	run_host_command_logged chmod -v +x "${SDCARD}/etc/systemd/system/lz-wake-helper.service"

	chroot_sdcard systemctl --no-reload enable "lz-wake-helper.service"

	return 0
}

# Bluetooth: the vendor rfkill_bt driver (hci_rk.c / BT_ROCKCHIP) resets
# the BT chip when GNOME turns off Bluetooth (rfkill_rk_set_power ->
# rk_shutdown pulls the reset GPIO), making re-enable impossible (HCI
# command 0x1003 timeout -110). This is a vendor driver bug, not a DTS
# error -- the BT,reset_gpio and uart_rts_gpios properties are required
# for chip initialization and cannot be removed.
#
# Fix: deploy a bluetooth-hciattach service following the Armbian official
# pattern (same as Mekotronics R58X Pro / Orange Pi 5: RK3588 + AP6256 +
# /dev/ttyS6 + bcm43xx). The service:
# 1. Unbinds the vendor rfkill_bt driver (prevents chip reset on GNOME off)
# 2. GPIO-resets the chip (toggle GPIO0_C6 = gpio 22) for clean state
# 3. Runs hciattach on UART6 (bcm43xx, 1500000, flow nosleep)
#
# With the vendor driver unbound, bluez controls the radio natively and
# GNOME BT on/off works without any chip reset. Validated on hardware.
function post_family_tweaks_bsp__lz_rk58ch_bluetooth_hciattach() {
	display_alert "$BOARD" "Installing bluetooth-hciattach service" "info"
	: "${destination:?destination is not set}"

	declare script_dir="/usr/local/sbin"
	run_host_command_logged mkdir -pv "${destination}${script_dir}"
	declare script_path="${script_dir}/bluetooth-hciattach.sh"

	cat <<- BT_HCIATTACH_SCRIPT > "${destination}${script_path}"
		#!/bin/bash
		# Unbind vendor rfkill_bt driver: it resets the BT chip when
		# GNOME turns off Bluetooth. With the driver unbound, bluez
		# controls the radio natively and on/off works.
		if [ -d /sys/bus/platform/drivers/rfkill_bt/wireless-bluetooth ]; then
		    echo wireless-bluetooth > /sys/bus/platform/drivers/rfkill_bt/unbind 2>/dev/null
		    sleep 1
		fi
		# GPIO reset: toggle BT reset pin (GPIO0_C6 = gpio 22)
		if [ ! -d /sys/class/gpio/gpio22 ]; then
		    echo 22 > /sys/class/gpio/export 2>/dev/null
		    sleep 1
		fi
		echo out > /sys/class/gpio/gpio22/direction 2>/dev/null
		echo 1 > /sys/class/gpio/gpio22/value 2>/dev/null
		sleep 1
		echo 0 > /sys/class/gpio/gpio22/value 2>/dev/null
		sleep 2
		echo 1 > /sys/class/gpio/gpio22/value 2>/dev/null
		sleep 1
		echo 22 > /sys/class/gpio/unexport 2>/dev/null
		# Attach BT chip via UART6
		hciattach -n /dev/ttyS6 bcm43xx 1500000 flow nosleep
	BT_HCIATTACH_SCRIPT
	run_host_command_logged chmod -v +x "${destination}${script_path}"

	cat <<- BT_HCIATTACH_SERVICE > "$destination"/lib/systemd/system/bluetooth-hciattach.service
		[Unit]
		Description=LX-R58CH V10 Bluetooth HCIAttach fix
		After=network.target
		StartLimitIntervalSec=0

		[Service]
		Type=simple
		ExecStart=${script_path}
		Restart=on-failure
		RestartSec=3

		[Install]
		WantedBy=multi-user.target
	BT_HCIATTACH_SERVICE

	return 0
}

function post_family_tweaks__lz_rk58ch_enable_bt_service() {
	display_alert "$BOARD" "Enabling bluetooth-hciattach service" "info"
	chroot_sdcard systemctl --no-reload enable "bluetooth-hciattach.service"
	return 0
}
