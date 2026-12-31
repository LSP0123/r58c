# ETSME ME-A02（Realtek RTD1296PB）Armbian 编译产物包 V1

日期：2026-12-31 ｜ 路线：Armbian 官方 build 框架 + `realtek-rtd129x` 家族
（mainline 内核 7.3 current / 7.4 edge + mainline U-Boot v2026.10）

> 合规约定：本包所有文件仅在本地生成。放进哪个仓库、何时 push，由你决定；
> 未经你同意不向任何仓库提交内容（包括你自己的 fork）。

---

## 一、文件清单（SHA-256）

| 文件 | 说明 | SHA-256（前 16 位） |
|---|---|---|
| `armbian-build/config/boards/etsme-mea02.csc` | 板卡配置（挂靠官方 realtek-rtd129x 家族） | `62A99B59E58F1834` |
| `armbian-build/patch/kernel/archive/realtek-rtd129x-7.3/0063-arm64-dts-realtek-add-ETSME-ME-A02-board.patch` | 板级 DTS 内核补丁（current） | `8F8D496CF2C5D3BE` |
| `armbian-build/patch/kernel/archive/realtek-rtd129x-7.4/0063-…patch` | 同上（edge，内容一致） | `8F8D496CF2C5D3BE` |
| `dts/rtd1296-etsme-mea02.dts` | 板级 DTS 原始文件（470 行，供审阅/diff） | `3C3F895ECF6E09C6` |
| `.github/workflows/armbian-image-mea02.yml` | GHA 构建工作流（workflow_dispatch） | `3C734BDA61A3238B` |
| `tools/mkbootarea-mea02.py` | eMMC 启动区提取/重组工具 | `093005CDA9A81022` |

完整校验和见本文件所在目录，交付前已逐一核对。

## 二、已完成的本地验证

1. **DTS 语法校验**：用 stub `rtd1296.dtsi`（含全部被引用的标签与常量）+
   pcpp 替代链路预处理 + dtc 编译，**exit 0、0 error**（29 条 warning 全部来自
   stub 环境的 address-cells 假设，与官方 BPI-W2 DTS 在真实树上的表现同类）。
   产物 `rtd1296-etsme-mea02.dtb`（stub 校验用，非上板件）。
2. **补丁格式**：`git am` 格式，diffstat 行数按实际文件生成（Makefile +1 /
   DTS +470）；Makefile hunk 上下文取自「上游 Makefile + 官方补丁 0001 插入
   bananapi-w2 之后」的最终状态，插入点在 `rtd1296-ds418.dtb` 与
   `rtd1395-bpi-m4.dtb` 之间（字母序）。
3. **mkbootarea-mea02.py 回环测试**：用官方 mkbootarea.py 算法生成参考启动区
   → `info`/`extract` 解析 → `build` 重组 → **字节级一致**；篡改 1 字节后
   extract 以非零退出。测试脚本在 `.temp/rtd1296/bootarea-test/roundtrip.py`。
4. **armbian/build 钉死 commit**：workflow 里的 `77c6b5db09a0…`（2026-12-31
   当时的 main HEAD）已核验包含 `realtek-rtd129x` 家族（current=7.3 / edge=7.4、
   U-Boot v2026.10）及 `realtek-rtd129x-7.3/7.4` 两个补丁目录。
   注意：最初的 pin `6e6e3d09` 过旧（只有 6.18/7.3 目录、无 7.4，首次构建
   即失败），已换；补丁注入改为遍历 `realtek-rtd129x-*` 目录，防再漂移。

> 未做（需要真实环境）：补丁在完整内核树上的 `git am` 实跑、Armbian 全量
> 构建、上板。这些由 GHA 构建 + 上板验收覆盖。

## 三、怎么用

### 1. 放进你的仓库（二选一）

- **并入 r58c**：把 `armbian-build/config/boards/etsme-mea02.csc`、
  `armbian-build/patch/…`、`tools/` 复制进 r58c 对应位置，workflow 放
  `.github/workflows/`（与现有 yml 并存）；
- **独立仓库**：整个 `rtd1296-mea02-armbian/` 目录即仓库根，直接 push。

### 2. 触发构建

GitHub → Actions → **Build ME-A02 (RTD1296) Armbian image (manual)** →
Run workflow，选 `release`（默认 trixie，可逗号分隔多个）与 `branch`
（current=内核 7.3 / edge=7.4）。产物自动发布到本仓库 Releases：
`*.img.xz`（SD 布局镜像）、`*.dtb`、`linux-u-boot-*` 等 deb 包。

### 3. 里程碑 0：备份（上板第一步，不改动任何字节）

在设备原厂系统（iStoreOS）shell 里：

```bash
dd if=/dev/mmcblk0 of=emmc_head.bin bs=512 count=131072   # 前 64MiB，含启动区
```

（只剩 U-Boot 时：`rtkemmc` 分段读出 0x20000 起约 2MB 即可，参考
langger8888/rtd1296-fnos-port 的 tools/transfer 流程。）

### 4. 里程碑 1：SD 卡试启动（零风险）

`xz -d` 解压镜像 → dd / balenaEtcher 写入 SD 卡（U-Boot 在 40KiB 扇区 80，
Realtek 加载器原生支持 SD 引导）。插入上电，串口 115200 观察。
**此步不碰 eMMC**，原厂系统随时可用。若 BootROM 不从 SD 引导，直接走里程碑 2。

### 5. 里程碑 2：eMMC 启动区替换（唯一动刀步骤）

```bash
# 本机提取启动区组件（在装了 python 的机器上）
python tools/mkbootarea-mea02.py extract emmc_head.bin -o parts/

# 从 CI 产物 deb 里解出新 u-boot.bin（dpkg-deb -x linux-u-boot-*.deb，取 u-boot.bin）

# 用本机组件 + 新 U-Boot 重组
python tools/mkbootarea-mea02.py build \
    --hwsetting parts/hwsetting.bin --fsbl parts/fsbl.bin \
    --tee parts/tee.bin --bl31 parts/bl31.bin \
    --uboot u-boot.bin -o rtd129x-mea02-emmc-boot.bin

# 写回 eMMC（设备 Linux shell）
dd if=rtd129x-mea02-emmc-boot.bin of=/dev/mmcblk0 bs=512 seek=256 conv=notrunc
```

**绝对不要**刷 Armbian 官方 blobs 的 `rtd129x-emmc-boot.bin`：其 hwsetting
是 BPI-W2 2GB 配置，与本板 4GB DDR4 不匹配。
回退：`dd if=emmc_head.bin of=/dev/mmcblk0 bs=512 count=131072 conv=notrunc`。

### 6. 里程碑 3：rootfs 落盘

- 方案一（推荐先做）：rootfs 写 SATA SSD（M.2 B-key SATA 盘），eMMC 仅作
  引导，原厂 iStoreOS 分区原样保留；
- 方案二（验收后终态）：把镜像里的 rootfs 分区复制到 eMMC（可合并原厂
  p3+p4 ≈ 7GB 单分区），单盘自洽。

## 四、上板验收清单（逐条通过）

- [ ] U-Boot v2026.10 横幅 → boot.scr 输出 → kernel 7.3/7.4 起动，无 panic
- [ ] `nproc` = 4（四核 SMP，官方补丁 0005/0006）
- [ ] `free -h` 约 3.9GiB（三段内存注册；若你机器有坏区，先跑 memtest，
      然后在 DTS 里启用注释掉的 `ramhole@88000000`）
- [ ] eMMC：mmcblk 识别、HS200、dd 读写测速正常（官方补丁 0014）
- [ ] eth0 link up 千兆、DHCP/SSH 可用（r8169soc，补丁 0008）
- [ ] `lsblk` 双 M.2 SATA 槽出 sda/sdb、smartctl 可读（补丁 0020/0022）
- [ ] USB U 盘热插拔（dwc3，补丁 0025–0028/0039）
- [ ] SD 卡可读写（补丁 0007）
- [ ] `reboot` / `poweroff` 正常复位（WDT restart，补丁 0009）
- [ ] `cat /sys/class/thermal/thermal_zone0/temp` 有读数（补丁 0015）
- [ ] Armbian 首启向导、`apt update` 正常

## 五、已知限制（首版）

1. **WiFi 不可用**：RTD1296 无 mainline PCIe host 驱动，RTL8822CE 点不亮
   （仅 RTD1395 有补丁 0056–0058）。坐标已备注在 DTS 尾部注释里。
2. **CPU 定频运行**：本板 CPU 供电 PMIC 未证实型号，首版不出 OPP 表；
   dmesg 查明供电后按 BPI-W2 模式补。
3. **LED / 按键 / 风扇 / IR 未接线**：不影响点亮，验收后按原厂 DTS 逐个补。
4. **USB VBUS** 依赖 bootloader 预置（BSP 的 usb-manager 驱动 ISO GPIO
   1/31/32，mainline 无对应；若某口不通电，先查这里）。
5. **SATA 顺序读偶发旧页**：源机个体现象，验收时用 O_DIRECT 复测。

## 六、DTS 关键决策（便于 review）

| 决策 | 理由 |
|---|---|
| 内存三段 `<0x1f000 0x97fe1000> … <0xff800000 0x7f0000>` | 原厂 DTB 逐值；首段起点 0x1f000 避开 boot ROM（BPI-W2 模式） |
| GMAC 节点逐字段照抄 BPI-W2 | 两板原厂 DTB 网口字段完全一致（ext-phy-id 1、rgmii-voltage 1、VER 42） |
| SATA port0=misc_gpio 56 / port1=iso_gpio 15 | 原厂 DTB「圣旨」；注意 CM360 的 port1=misc 19 是另一块板，勿抄 |
| 保留 bootcode@20000 / firmware@1b00000 保留区 | BPI-W2 实测：不保留会被页分配器吃掉，数秒后崩 |
| 砍掉全部 ACPU/媒体堆保留区（约 250MB） | 本板 headless、RTD129X_AUDIO_FW=no，无固件运行；需要音频时按 W2 模式补回 |
| ramhole 注释掉、默认不启用 | 坏区是个体问题，memtest 确认后再开 |
| USB 三口全开、drd 口 dr_mode=host | 原厂为 otg；NAS 无 gadget 用途 |

## 七、后续迭代（V2 候选）

- 上板验收结果回流：坏区确认、PMIC 型号、USB 实际拓扑、LED/按键坐标
- 内核补丁 0063 若上游合入（需你批准后提 PR），workflow 可去掉注入步骤
- PCIe/WiFi：跟踪社区 rtd129x PCIe host 驱动进展

> AI生成
