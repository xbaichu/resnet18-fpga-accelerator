# Measuring ResNet-18 on ZYBO through J11

Run the commands from the repository root with Python 3.9 or later. Linux needs only the standard library. Vivado is not needed. The result directory **must not exist yet** and should be outside the repository. Each round runs DENSE, MAC20 and MAC30 on image 0 and then on image 3. The default of 10 rounds is the boot round plus 9 rounds started by sending `R`, for 60 network runs in total.

The command words, options, messages and output file names of the scripts are in Vietnamese. They are explained here.

| Command | Meaning |
|---|---|
| `chay` | Check the card, capture UART, analyze and export |
| `the` | Check the card only |
| `thu` | Capture UART only |
| `doc` | Read a saved log again |
| `so` | Compare a 100 MHz session with a 125 MHz session |
| `dien` | Compute power from a meter file |

| Option | Meaning |
|---|---|
| `--nguon` | Power source: `WALL`, `USB` or `khac` (other) |
| `--cu` | Old 100 MHz session to compare with |
| `--dien` | CSV file from a power meter |
| `--ghi-chu` | Free note about the conditions |
| `--thu-nghiem` | Label the data as a test |

## 1. Try it without a board

```sh
python3 zybo/measure/test_measure.py
python3 zybo/measure/measure.py doc zybo/measure/samples/test125.txt --thu-nghiem -o ../example-125
```

The Linux tests use a PTY pair and a temporary directory. The two `samples/test*.txt` files are **only for testing** and say nothing about speed. Their first line labels them as test data. The boot and READY parts come from `board/zynq.c`. The network lines are the output of `board/app.c` compiled on a computer.

- The 100 MHz file uses revision `647b9e24` and the baseline card set. Fake I/O functions copy the reference output of each layer into the buffer, with a fake counter and a fake clock. The application itself computes GAP, the final scores and the self-test, and prints the log.
- The 125 MHz file uses six saved `run_network` logs from the `board/host.cpp` test of revision `6cd0d06d`. They are joined in the order of `run_all` with the closing lines of that function added and the diagnostic lines of the test program removed. The ARM times here are also simulated.

## 2. One command per card set

1. Read [how to prepare the card, jumpers and power](board.md). Keep one source directory for each set. Copy the set you want to measure to a FAT32 card. Leave `INPUT.BIN` off. Keep the card mounted on the computer so that the script can check it.
2. Replace the first two paths in the command with the source directory that holds `BOOT.BIN` and the root of the mounted card. Do not give a block device name. Set `--nguon` to the real power source. Close every program that has the UART open.
3. When the script reports that SHA-256 matches, eject the card, insert it into J4 with SW4 OFF, connect the data cable to J11 and press Enter. Turn SW4 on only after the line **Đã mở … 115200 8N1** (port opened). You do not have to press R.
4. Wait for the count of passed and failed rounds. Turn the board off before you change the card. Keep the same supply and conditions so that the two measurements can be compared.

This Linux example has the card mounted at `/mnt/sd` and the source directories next to the repository. Run each command after copying its card set.

```sh
python3 zybo/measure/measure.py chay ../zybo-sd-20261229 /mnt/sd --mhz 100 --nguon WALL -o ../do-100
python3 zybo/measure/measure.py chay ../zybo-sd-20261230 /mnt/sd --mhz 125 --nguon WALL -o ../do-125 --cu ../do-100
```

To measure only the new version, leave out `--cu ../do-100`. Add `-n 2` for a quick try, `--timeout 180` to allow up to 180 seconds per round (the default is 120 seconds, including the wait for power-up), and `--ghi-chu "second card"` to note the conditions. Leave out names of people and computers, serial numbers and private paths. The port is not stored in the session data. If you have a power file from the same measurement, add `--dien ../meter.csv`.

### Running the steps separately

```sh
python3 zybo/measure/measure.py the ../zybo-sd-20261230 /mnt/sd
python3 zybo/measure/measure.py thu --mhz 125 --nguon USB --port /dev/ttyUSB1 -o ../session
python3 zybo/measure/measure.py doc ../session/uart.bin -o ../reread
python3 zybo/measure/measure.py so ../do-100 ../do-125 -o ../compare
```

- `the` only reads the two directories. It compares the SHA-256 of every file and reports missing files, wrong files and a leftover `INPUT.BIN`. Other extra items, such as the system folder that Windows creates, are only mentioned, because the board does not read them. Names are compared without regard to case, as on FAT. Hidden files are checked too. If something differs, look at the list and check how the card was copied. The script never deletes or formats anything. Use a source set you trust, because comparing two copies cannot reveal an error they share.
- `thu` is for a card that has already been checked. It opens the port before boot to catch the banner. `--mhz` is the **expected** value. Times are computed from `FCLK` as printed on UART. If you missed the banner, start a new session and restart the board to capture everything from the beginning.
- `doc` takes a raw log or ASCII UART text with LF or CRLF, including the banner, `SD0 OK` and the rounds. Keep `phien.json` next to `uart.bin` so that the requested number of rounds, the session state and the test label can be checked. Do not use `gio.txt` as input.
- `so` takes two directories that contain `ket_qua.json`, first 100 and then 125 MHz. Test sessions and measured sessions cannot be mixed. The reduction in % is 100 times (before minus after) divided by before. It is empty when the denominator is 0. Time columns in the CSV files are in microseconds.

### Port J11 and common problems

On Linux the script looks for an FTDI device with two interfaces and prefers interface B (01) when exactly one port matches. If there are several candidates, choose one by number or give `--port`. Look at `ls -l /dev/serial/by-id/` before and after connecting the cable. Use the UART port, usually `if01`. Do not guess from the last digit when several devices are connected. If the port does not appear, check the cable and driver. If it appears only with power on, keep the port open and restart the board to catch the banner.

If access is denied, check `ls -l /dev/ttyUSB*` and `id -nG`. If the group of the device is `dialout` or `uucp`, ask the administrator to add your account to that group with `sudo usermod -aG dialout "$USER"` or `sudo usermod -aG uucp "$USER"`, then log out and in again. Close PuTTY, picocom and other terminals. The script does not need root.

On Windows, use PowerShell and install pyserial. Find the port in Device Manager. This example has the card at E: and the UART at COM6.

```powershell
py -m pip install pyserial
py zybo/measure/measure.py chay ../zybo-sd-20261230 E:/ --mhz 125 --port COM6 --nguon WALL -o ../do-win
```

The port settings are fixed at 115200, 8 bits, no parity, one stop bit and no flow control. A few noise bytes at power-up, before the banner, are ignored. If the board hangs, prints garbage, fails a comparison or reports the wrong frequency, or if the cable is pulled out, the script stops and returns a nonzero code. Ctrl+C keeps the bytes received so far. Look at `luot.csv` and the end of `gio.txt`. If you see STOP, use the [troubleshooting table](board.md#5-if-it-does-not-work). Do not send R to skip an error.

## 3. Read the results

| File | Contents |
|---|---|
| `uart.bin`, `gio.txt`, `phien.json` | Received bytes, UTC time of every line and every R sent, session data with the hash of BOOT.BIN when `chay` is used |
| `ket_qua.json`, `luot.csv` | Passed rounds, errors with their line numbers, captured images and layers, statistics in the JSON file |
| `anh.csv`, `lop.csv` | Data of every round by network, image and layer. Check the ok column before using them |
| `so.csv` | One IMAGE row and 21 layer rows for each network and image. Column n is the number of passed rounds |
| `bang.md`, `bang.tex` | Markdown tables and a LaTeX fragment for the black and white `bang` environment of the report, not yet included in it |
| `hinh.csv` | Data for pgfplots. Filter by net and image. pos 0 is the whole image and 1–21 follow the layer order. Use col sep=comma and unbounded coords=jump |
| `hai_the.csv`, `hai_the.md`, `hai_the.tex` | Comparison of two sessions. The CSV file includes all layers, and the tables summarize core time by image |

A round passes only with the six network/image pairs in the correct order, all 21 layers in each pair, and correct IMAGE, TOP5, SELFTEST, ALL PASS and READY lines. One error fails the whole round. When a log is read again, the reader can continue from READY or a new banner. Only passed rounds enter the statistics. If all rounds fail, only the log and diagnostic data are written. UART has no checksum, so a change that still forms a valid line, such as a lost digit in sd_us, may go unnoticed.

- `meas_*` are measured values with median, minimum and maximum. `core_us` is busy cycles divided by MHz. `arm_us` is the part outside the wait for the core. `total_us` includes the wait, so do not add ARM to it again. `total_sd_us` adds SD to the total of the same image before the median is taken. It excludes UART output and the check against the reference.
- The total cycles must equal the sum of the 21 layers exactly. ARM time and total time must also include prep, GAP and affine, but not SD. The application adds ticks before the integer division by 325. When the 24 divided values are added again, a difference of 0 to 23 microseconds is valid. The reader also checks that one common set of remainders for the three extra terms is possible.
- `sim_fast`, `sim_fixed` and `sim_random` are the simulated cycles in [results/zybo.json](../results/zybo.json). `delta_pct_*` is 100 times (measured median minus simulated) divided by simulated. A positive value means the measurement is slower. Values are never borrowed from another image or frequency. Empty, null, nan and — all mean that **no simulated value exists**.

| Card set | Image 0 | Image 3 |
|---|---|---|
| 100 MHz | steps.Base, network totals in three modes, no layers | No simulated values |
| 125 MHz | cycles, totals and all 21 layers in three modes | images, network totals in random mode only |

## 4. Power of the whole board

Copy [power_template.csv](../zybo/measure/power_template.csv) out of the repository and fill in the **average of each interval** from a USB meter or a supply that measures current. Use a decimal point. If the meter shows only voltage and current, compute W as V times A for each sample before averaging. Measure at the input that really powers the board. With WALL power, a meter on the J11 cable does not see all of it.

- `bat_dau` is the start time in ISO 8601, for example `2026-12-30T09:00:00+07:00`. Intervals must not overlap. `giay` is the duration in seconds, `watt` is the average power in the interval and `so_anh` is the number of images.
- The column `che_do` holds the state. `nghi` (idle) means the board is on and waiting for R, with 0 images. `chay` (running) covers whole rounds from R to READY. Give the number of network runs finished in that window, which is 6 per complete round. Do not count six again for each sample of the same round. Several rounds in a row with the same supply setup are best.
- Run `python3 zybo/measure/measure.py dien --dien ../meter.csv -o ../do-power`. In `dien.json`, idle_w and run_w are averages weighted by duration. delta_w is running minus idle. board_j_per_image is the sum of W × seconds while running, divided by the number of images. extra_j_per_image subtracts the idle level over the same duration before the division.

This is the energy of the whole board per network run in the measured window, including card reads, waiting and UART. The core works only in short periods between card reads, and a slow meter can miss the peaks. The power of the core alone cannot be derived from these columns. Measuring a continuously running core would need a separate loop mode.

## 5. Send the results

Compress each session directory separately and keep `uart.bin`, `gio.txt`, `phien.json`, `ket_qua.json`, the CSV files and the tables. Send failed rounds too. If you measured power, add the original CSV file, `dien.json` and a description of the meter. Check the notes and the log before you share them. Do not send BOOT.BIN or the whole card. Do not put test logs or unchecked measurements in the report.
