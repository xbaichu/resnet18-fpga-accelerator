# PS7 system and SD card set

The [board guide](board.md) is for readers who already have the card files.
The [results](results.md) include the numbers after routing and the application tests.

## Configuration sources

- [Digilent's ZYBO rev. B manual](https://digilent.com/reference/_media/zybo/zybo_rm.pdf) describes the chip, the MIO pins in table 3, the memory in section 4, and the UART, microSD and PS clock. [board.xml](https://github.com/Digilent/vivado-boards/blob/d8d43ed9f3f7e367ee3de82782ed601d88305677/new/board_files/zybo/B.4/board.xml) selects xc7z010clg400-1 and PS7 FIXED_IO. B.4 is the board definition directory of ZYBO, with board_part version 2.0.
- [The ps7_preset preset](https://github.com/Digilent/vivado-boards/blob/d8d43ed9f3f7e367ee3de82782ed601d88305677/new/board_files/zybo/B.4/preset.xml) supplies all PS7 parameters of the board, including PLLs, MIO, voltage levels, slew rates, pull resistors, DDR, SD and UART. Other parameters keep the defaults of the processing_system7 5.5 IP. Every change after the preset is in [board.tcl](../zybo/board/board.tcl). The build writes the values actually applied to `build/hw/ps.tsv`. The dedicated PS pins go straight through DDR and FIXED_IO. The 125 MHz PL clock is not used, and no MIO pin is assigned in XDC.
- The preset sets PS_CLK to 50 MHz, the CPU to 650 MHz, and one 512 MiB rank of x32 DDR3 at 525 MHz. The manual lists both MT41J128M16JT-125 and MT41K128M16JT-125. The board declares two J chips. Vivado 2025.2 has no exact J JT-125 entry in its PS7 list, so the build keeps Digilent's choice of K JT-125. The board delays for lanes 0 to 3 are 0.176 / 0.159 / 0.162 / 0.187 ns. DQS relative to CLK is −0.073 / −0.034 / −0.030 / −0.082 ns. Write leveling, read gate and data eye training are on, as in the preset. Vivado gives the warnings **PSU-1 to PSU-4** in block design validation because of the four negative values. They are left as they are. DRC after routing judges the FPGA design and cannot confirm the physical DDR.
- Following the pin table and the preset, SD0 runs at 50 MHz on MIO 40–45, with card detect on MIO 47. The WP input through EMIO is off because the microSD slot has no write-protect switch. USB0 and TTC0 are unused and off. UART1 uses MIO 48–49 with a 100 MHz clock and 115200 8N1. The USB UART bridge at J11 works independently of USB0 in the PS.
- FCLK0 at 125 MHz (IO PLL at 1,000 MHz divided by 8) drives GP0, HP0, HP1, the protocol converter and the core. FCLK_RESET0_N goes to proc_sys_reset 5.0. Vivado infers its polarity, and a Tcl check confirms it. The core uses peripheral_reset on the same clock and the converter uses peripheral_aresetn. dcm_locked is tied to 1 because FCLK is used directly. GP0 passes through axi_protocol_converter 2.1 from AXI3 to AXI4-Lite, with a 4 KiB region at `0x43C00000`. HP0 and HP1 connect directly as 64-bit AXI3 with at most 16 beats, and reach low DDR at addresses 0 to 0x1fffffff. HP1 only reads weights. The active-high IRQ goes to IRQ_F2P[0]. The software polls the done bit and clears it by writing 2, so the GIC interrupt does not have to be enabled.

## Core clock

[AMD DS187, version 1.21](https://docs.amd.com/api/khub/documents/uaBd8Qxmf_K1~~tiVnOxrw/content)
gives the limits of the AXI interfaces and DSP48E1. The real paths of the system are checked
in Vivado for speed grade −1. The frequency is read from PCW_ACT_FPGA0_PERIPHERAL_FREQMHZ
in the XSA file, compared with the clock period after routing and printed on UART.

## ARM code

[AMD UG585](https://docs.amd.com/r/en-US/ug585-zynq-7000-SoC-TRM) gives the fixed addresses of PS7, SDIO0, UART1, DevCfg and the Global Timer. [xparameters.h](../zybo/board/bsp/xparameters.h) selects one controller for each device used in the BSP, SD with four data lines, non-coherent access and a read-only FatFs with one volume. The XSA file supplies the clock configuration, the extracted `ps7_init.c/h` and the address map. The FSBL runs in OCM. The ARM program starts at 0x01000000 and its stack is in the region at 0x02000000. 16 MiB from 0x10000000 are reserved for DMA.

[arm.py](../zybo/board/arm.py) uses Clang for the Cortex-A9, the startup code, drivers, xilffs and the [official AMD FSBL xilinx_v2025.2](https://github.com/Xilinx/embeddedsw/tree/xilinx_v2025.2/lib/sw_apps/zynq_fsbl). In the copy under build/arm it converts the GNU as syntax, sets SIM_MODE=0 and marks the vector section as executable code. The C and integer division functions needed by the freestanding build are in [bsp](../zybo/board/bsp). Bootgen joins the FSBL, the bitstream and the application in that order.

[app.c](../zybo/board/app.c) checks lengths, shapes and address limits before it writes the registers. The CPU flushes the DDR image before handing it to the PL, invalidates the output of each layer after done and flushes GAP before FC. For a new image, the stem input is replaced by the data of [picture.py](../zybo/board/picture.py), which calls load_image and pack_image directly. The program stops on an error or a timeout, so it never overwrites a DMA region that is still in use. The reference data covers 21 outputs, including the 1,000 raw FC sums. GAP rounds as (sum + 24) divided by 49 with integer division. M × sum + B is computed in int64. Scores are sorted in descending order, with the smaller index first on a tie.

[Register 0x40](../zybo/board/zybo_board_core.v) counts FCLK cycles from the first BVALID of a successful START until the IRQ rises. Verilator compares it with every busy cycle of the core. The Global Timer runs at CPU/2, which is 325 ticks/µs. Each layer is timed from before the busy check until after the invalidate. arm_us leaves out the interval from the START write to the read that sees done, so polling time is excluded. total_us of an image adds the layer times, memory preparation, GAP and FC. sd_us covers only the loading of the network files. UART output and the comparison with the reference are not included. All µs values printed by the host build are for simulation only.

## Building on a PC

Copy `tools/r18.py`, `zybo/rtl`, `zybo/sim`, `zybo/tools` and `zybo/board` from the same revision to the PC, with the same directory layout. Do not sync the source files again while Vivado is running.

```sh
bash zybo/board/sd.sh
```

The script checks the SHA-256 of the Digilent and AMD sources. It uses Vivado and Bootgen 2025.2, Clang/LLD, GCC/G++, Verilator, Python with NumPy and Pillow, mkfs.fat and mcopy, with at most four Vivado threads and four parallel test jobs. It formats only a temporary file and never writes to a device. When the data, logs and XSA of the same revision already exist, `bash zybo/board/sd.sh pack` rebuilds the ARM code and packs the card without running Vivado or the simulation again. The temporary manifest is in build/, and the hardware is in `build/hw/zybo.bit` and `build/hw/zybo.xsa`. Copy only the contents of `sd/` to the card.

## Test coverage

- Six cases run the same C code on a PC. The registers connect to Verilator after the GP0 converter and share memory with the HP0 and HP1 models. Read latency is random from 0 to 15 cycles and write response from 0 to 7, with random backpressure and seed 5061. The fixed mode with 8 read cycles is a simulation assumption. PS7 and DDR3 have not been measured.
- Nine basic fault cases cover the configuration ID, a short file, a wrong address, a timeout, RRESP, BRESP, RID, BID and a changed reference byte. Further cases cover RRESP and RID on HP1, an early and a late RLAST on each port, and AR held at each port while the other reports an error. The timeout case keeps RVALID low and speeds up the simulated clock. The changed reference must be reported at layer1.0.conv1 byte 7.
- The new image path is checked by using image 3 as a simulated INPUT.BIN and running all three networks of the image 0 set. The XSA file is checked for the same bitstream, together with the partition table and ELF segments in BOOT.BIN. The files are then copied to a FAT32 image and read back to compare SHA-256.
- **Not tested on a board:** BootROM and FSBL, DDR and its training, real cache and DMA behavior, SD, UART, interrupts, timer, power supply, and the time of each layer and of a whole image. The `board_measurements` field stays null until they are measured.
