# ETSME ME-A02 (Realtek RTD1296PB quad core 4GB eMMC 2x M.2 SATA NAS)
#
# Headless personal-cloud NAS: one RTL8168 GMAC port, 8 GiB eMMC,
# two M.2 B-key SATA slots, USB host ports, SD card slot.
# No display output, no audio codec, no WiFi on mainline (RTD1296 has
# no PCIe host driver on this kernel line).
#
# The board DTS arrives as a kernel patch: 0063-arm64-dts-realtek-
# add-ETSME-ME-A02-board.patch, to be copied into
# patch/kernel/archive/realtek-rtd129x-7.3/ (and realtek-rtd129x-7.4/
# for the edge branch) before the build. The workflow does that
# automatically.
#
# BOOTCONFIG reuses the BPI-W2 one: same SoC, same eMMC-boot-area
# flow. If DRAM size detection misbehaves on this 4 GiB board, split
# out an etsme-mea02_defconfig later.
BOARD_NAME="ETSME ME-A02"
BOARD_VENDOR="etsme"
BOARDFAMILY="realtek-rtd129x"
BOARD_MAINTAINER=""
INTRODUCED="2026"
BOOTCONFIG="bananapi-w2_defconfig"
KERNEL_TARGET="current,edge"
KERNEL_TEST_TARGET="current"
BOOT_FDT_FILE="realtek/rtd1296-etsme-mea02.dtb"

# Family notes that matter for this board:
#  - SERIALCON is set by the family (ttyS0:115200) -- matches the
#    board's console.
#  - Build with RTD129X_AUDIO_FW=no: no display, no audio, and it
#    saves ~4 MiB of bluecore firmware and the ACPU reserved memory.
#    Desktop variants therefore work only via VNC/xrdp (no video out).
#  - The Armbian image is SD-shaped (U-Boot at 40 KiB, sector 80).
#    For eMMC, write the boot area at 0x20000 with YOUR OWN
#    hwsetting/fsbl/tee/bl31 -- see tools/mkbootarea-mea02.py in this
#    submission pack. Never flash the stock rtd129x-emmc-boot.bin:
#    its hwsetting is the BPI-W2 2 GiB one.
