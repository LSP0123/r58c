#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
mkbootarea-mea02.py —— ETSME ME-A02 (RTD1296) eMMC 启动区提取 / 重组工具

布局与 armbian/build 仓库 packages/blobs/rtd129x/mkbootarea.py 完全一致：
  启动区写在 eMMC 用户区 0x20000（512 字节扇区 256），
  内容 = 尺寸表(0x40) + 表头 SHA-256(0x20)
        + [hwsetting, U-Boot(固定槽 0x93780), FSBL, TEE, BL31]
        （FSBL 之后的分区按 512 对齐；每个分区 = 数据+填充 + 数据的 SHA-256）
  填充规则：b"\\x80" + 0x00*((55-len)%64) + 大端 64bit 比特长。

与官方工具的区别：官方 blobs 里的 hwsetting.bin 来自 BPI-W2（2GB），
ME-A02 是 4GB DDR4，**必须**用本机 eMMC 提取的 hwsetting/FSBL/TEE/BL31，
只把 U-Boot 槽换成新编译的 mainline u-boot.bin。

用法：
  1) 备份（在设备原厂系统 shell 里）：
       dd if=/dev/mmcblk0 of=emmc_head.bin bs=512 count=131072   # 前 64MiB
     （若设备只剩 U-Boot：rtkemmc read 0x20000 0x100000 tftp://.../head.bin
       之类分段读出，或直接读 0x20000 起 1MiB）
  2) 提取本机启动区组件：
       python mkbootarea-mea02.py extract emmc_head.bin -o parts/
       （默认从偏移 0x20000 解析；文件本身已从 0x20000 切出时加 --offset 0）
  3) 用新 U-Boot 重组：
       python mkbootarea-mea02.py build \
         --hwsetting parts/hwsetting.bin --fsbl parts/fsbl.bin \
         --tee parts/tee.bin --bl31 parts/bl31.bin \
         --uboot u-boot.bin -o rtd129x-mea02-emmc-boot.bin
  4) 写回 eMMC（在设备 Linux shell 里）：
       dd if=rtd129x-mea02-emmc-boot.bin of=/dev/mmcblk0 bs=512 seek=256 conv=notrunc
     回退：dd if=emmc_head.bin of=/dev/mmcblk0 bs=512 seek=0 conv=notrunc

零依赖（纯标准库）。所有 SHA-256 均校验，任何一段不匹配即报错退出。
"""

import argparse
import hashlib
import struct
import sys
import os

UBOOT_DATA = 0x93780      # U-Boot 槽大小（工厂布局）
PART_NAMES = ["hwsetting", "uboot", "fsbl", "tee", "bl31"]


def pad(data: bytes) -> bytes:
    p = b"\x80" + b"\0" * ((55 - len(data)) % 64) + struct.pack(">Q", len(data) * 8)
    return data + p


def real_len(padded: bytes) -> int:
    """从填充尾部的 64bit 比特长恢复真实数据长度。"""
    return int.from_bytes(padded[-8:], "big") >> 3


def parse_area(blob: bytes):
    """解析启动区，返回 [(name, raw_data, ok), ...] 与各分区文件内偏移。"""
    if len(blob) < 0x60:
        sys.exit("ERROR: 输入太短，不是启动区")
    hdr = blob[0:0x40]
    digest = blob[0x40:0x60]
    if hashlib.sha256(hdr).digest() != digest:
        sys.exit("ERROR: 启动区表头 SHA-256 不匹配（偏移对吗？）")
    sizes = struct.unpack("<8I", hdr[:32])
    if sizes[5:] != (0, 0, 0) or any(s == 0 for s in sizes[:5]):
        sys.exit("ERROR: 尺寸表异常: %r" % (sizes,))

    parts, offsets = [], []
    off = 0x60
    for i, size in enumerate(sizes[:5]):
        if i >= 2:
            off += (-off) % 512
        if off + size + 32 > len(blob):
            sys.exit("ERROR: 第 %d 段（%s）越界，输入不完整" % (i, PART_NAMES[i]))
        entry = blob[off:off + size]
        stored = blob[off + size:off + size + 32]
        n = real_len(entry)
        ok = True
        if n > size or entry[n:n + 1] != b"\x80":
            ok = False
        data = entry[:n]
        if hashlib.sha256(data).digest() != stored:
            ok = False
        parts.append((PART_NAMES[i], data, ok))
        offsets.append(off)
        off += size + 32
    return parts, offsets, off


def cmd_extract(args):
    with open(args.input, "rb") as f:
        blob = f.read()
    if args.offset >= len(blob):
        sys.exit("ERROR: 偏移越界")
    parts, offsets, end = parse_area(blob[args.offset:])
    os.makedirs(args.outdir, exist_ok=True)
    print("boot area at file offset 0x%x, total 0x%x bytes" % (args.offset, end))
    for (name, data, ok), off in zip(parts, offsets):
        out = os.path.join(args.outdir, name + ".bin")
        with open(out, "wb") as f:
            f.write(data)
        print("  %-12s file-off 0x%06x  %-8d bytes  sha256 %s  %s"
              % (name, off + args.offset, len(data),
                 hashlib.sha256(data).hexdigest()[:16],
                 "OK" if ok else "*** SHA/PAD MISMATCH ***"))
        if not ok:
            sys.exit("ERROR: %s 校验失败，停止" % name)
    print("parts written to %s" % args.outdir)


def cmd_build(args):
    raws = []
    for name in PART_NAMES:
        if name == "uboot":
            path = args.uboot
        else:
            path = getattr(args, name)
        if not path:
            sys.exit("ERROR: 缺 --%s" % name)
        with open(path, "rb") as f:
            raws.append(f.read())
    uboot = raws[1]
    if len(uboot) > UBOOT_DATA:
        sys.exit("ERROR: u-boot.bin %d bytes > 槽 0x%x bytes" % (len(uboot), UBOOT_DATA))
    raws[1] = uboot.ljust(UBOOT_DATA, b"\0")

    padded = [pad(p) for p in raws]
    hdr = struct.pack("<8I", *([len(p) for p in padded] + [0, 0, 0])).ljust(0x40, b"\0")
    img = bytearray(hdr + hashlib.sha256(hdr).digest())
    for i, p in enumerate(padded):
        if i >= 2:
            img += b"\0" * (-len(img) % 512)
        img += p + hashlib.sha256(raws[i]).digest()
    img += b"\0" * (-len(img) % 512)

    with open(args.out, "wb") as f:
        f.write(img)
    print("boot area written: %s (%d bytes)" % (args.out, len(img)))

    # 回读自校验
    parts, _, _ = parse_area(bytes(img))
    for name, data, ok in parts:
        print("  verify %-12s %-8d bytes  %s" % (name, len(data), "OK" if ok else "FAIL"))
        if not ok:
            sys.exit("ERROR: 回读校验失败")
    print("self-check passed. 写入命令（设备 Linux shell）：")
    print("  dd if=%s of=/dev/mmcblk0 bs=512 seek=256 conv=notrunc" % args.out)


def cmd_info(args):
    with open(args.input, "rb") as f:
        blob = f.read()
    parts, offsets, end = parse_area(blob[args.offset:])
    print("boot area at file offset 0x%x, total 0x%x bytes" % (args.offset, end))
    for (name, data, ok), off in zip(parts, offsets):
        print("  %-12s file-off 0x%06x  %-8d bytes  %s"
              % (name, off + args.offset, len(data), "OK" if ok else "MISMATCH"))


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[2])
    sub = ap.add_subparsers(dest="cmd", required=True)

    p1 = sub.add_parser("extract", help="从 eMMC 备份中提取 5 个启动区组件")
    p1.add_argument("input", help="备份文件（如前 64MiB 的 emmc_head.bin）")
    p1.add_argument("-o", "--outdir", default="parts", help="输出目录（默认 parts/）")
    p1.add_argument("--offset", type=lambda x: int(x, 0), default=0x20000,
                    help="启动区在文件中的偏移（默认 0x20000；已切头文件用 0）")
    p1.set_defaults(func=cmd_extract)

    p2 = sub.add_parser("build", help="用自机组件 + 新 U-Boot 重组启动区")
    p2.add_argument("--hwsetting", help="本机提取的 hwsetting.bin")
    p2.add_argument("--uboot", help="新编译的 u-boot.bin（≤0x93780 字节）")
    p2.add_argument("--fsbl", help="本机提取的 fsbl.bin")
    p2.add_argument("--tee", help="本机提取的 tee.bin")
    p2.add_argument("--bl31", help="本机提取的 bl31.bin")
    p2.add_argument("-o", "--out", default="rtd129x-mea02-emmc-boot.bin", help="输出文件")
    p2.set_defaults(func=cmd_build)

    p3 = sub.add_parser("info", help="查看启动区布局")
    p3.add_argument("input")
    p3.add_argument("--offset", type=lambda x: int(x, 0), default=0x20000)
    p3.set_defaults(func=cmd_info)

    args = ap.parse_args()
    args.func(args)


if __name__ == "__main__":
    main()
