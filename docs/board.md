# Running ResNet-18 on ZYBO rev. B

These steps are for the **original ZYBO with XC7Z010**. Use the `sd/` directory made by the [card build](system.md#building-on-a-pc). You do not need Vivado, and the board does not need Linux.
The lines below are what to look for on the first run. They have not been tried on a real board.

To [check the card, repeat 10 rounds and export the measurement tables](measurement.md), run the `chay` command after copying the card and before removing it from the computer. Close any other serial terminal during the capture.

## 1. Copy the card

1. Use a microSD card whose first partition is FAT32 with at least 128 MiB free. If the card must be formatted, back it up first, because formatting erases its data. Do not use exFAT.
2. Copy the **contents** of `sd/` to the root of the card. When you open the card you should see `BOOT.BIN`, `DENSE/`, `MAC20/`, `MAC30/` and `IMG3/`. Each network has six files. `IMG3/` also has three network directories. For the first run, leave `INPUT.BIN` off the card.
3. Eject the card safely. Set **SW4 to OFF**. Insert the card into **J4** on the underside of the board.

## 2. Connect cables and set jumpers

A jumper is a small plastic cap that connects two pins. Change jumpers only with the power off.

- **JP5** takes one jumper on the pair marked **SD** (the two pins on the left in figure 4 of the manual). Leave **JP6** open. The board reads JP5 at power-up, so turn it off and on again after a change.
- **JP7** selects the power source. **WALL** is recommended, with a regulated 5 V DC supply of at least 2.5 A and a 2.1 mm center-positive plug in **J15**. Do not use a 9 V or 12 V supply. To power the board from the computer cable, choose **USB**. A weak USB port can make the board restart.
- Connect a **Micro USB data cable** from the computer to **J11**, the port marked USB-JTAG/UART. It is still needed with WALL power. No separate UART cable is needed.

See [Digilent's ZYBO manual, figures 1, 2 and 4 and sections 3.1, 5 and 6](https://digilent.com/reference/_media/zybo/zybo_rm.pdf) for the exact positions.

## 3. Read the result

1. Open PuTTY or Tera Term in Serial mode and choose the COM port that appears when J11 is connected. On Linux, find the new port with `ls /dev/ttyUSB*`, then run for example `picocom -b 115200 /dev/ttyUSB1` if the new port is ttyUSB1. Use **115200 baud, 8 data bits, no parity, 1 stop bit, no flow control**. Log the whole session to a file if you can.
2. Set SW4 to ON. The power LED LD11 must light up. If the port appears only after power-up, open it and press **R** once the program has finished to see the run again.
3. The FSBL is a small program that reads the card and loads the FPGA. Look for these lines, possibly mixed with version information.

```text
Xilinx First Stage Boot Loader
Boot mode is SD
ZYBO B R18 P=32 DEPTH=2304 FCLK=125MHz
SD0 OK
BEGIN net=DENSE image=0
```

Each network run prints 21 `LAYER` lines, one `IMAGE` line, one `TOP5` line and
`SELFTEST PASS layers=21 bytes=1885600 gap=512 scores=1000`.
In the form `class=score`, the class is a number from 0 to 999. The score is an integer after FC, not a percentage.
According to the reference checked on a PC, all three networks put class **91** first for image 0 and **218** for image 3.
Wait for all six runs. They end with

```text
ALL PASS runs=6
READY press R to repeat
```

`core_cycles` counts the busy cycles of the core. `arm_us` is the software time outside the wait for the core.
`total_us` includes the wait. The `IMAGE` line also adds memory preparation, GAP and scoring.
The time to read the network files is reported separately as `sd_us`. Printing and comparing with the reference are not part of `total_us`.

## 4. Run your own JPG

On the PC, replace the JPG path in this command. The output goes to the working directory, outside the self-test set.

```sh
python3 -B zybo/board/picture.py photo.jpg INPUT.BIN
```

Turn SW4 off, take the card out and copy `INPUT.BIN` to its root. The file has 200,704 bytes
because the image columns are paired. Keep all other files.
Eject the card safely, insert it again and turn the board on. Each network prints `INFERENCE OK`, and the last line is `ALL OK runs=3`.
A new image has no reference answer. To return to the self-test, turn the power off and remove `INPUT.BIN` from the card.
Never remove the card while the board has power.

## 5. If it does not work

| Symptom | What to check |
|---|---|
| LD11 is off, or the banner keeps restarting | Turn SW4 off and check JP7 and the supply. If you use USB power, try a WALL supply with the correct rating. |
| No serial port | Check that the cable carries data, that it is in J11 and that the FTDI driver is installed. Close any program that holds the port. |
| Blank screen or garbage characters | Check the COM port, 115200 8N1 and that flow control is off. Check JP5, FAT32 and BOOT.BIN at the root. Turn the board fully off and on. |
| FSBL text but no ZYBO line | Note the last line and the DONE LED, then copy the whole card set again. |
| `ERROR mount`, `SD_INIT_FAIL`, `SD rc` or code 1 | Check the card and the file names, especially the IMG3 directory. Do not mix files from two builds. |
| Code 2 or 3 | Check that ops.txt and BOOT.BIN come from the same set with P=32 and depth 2304. |
| Code 4, 5 or 6 | The core is busy, reported an error or exceeded two seconds in one layer. Save the log before turning the power off. |
| `MISMATCH` or code 7, 8, 9 | A layer output, GAP or FC score is wrong. Keep the name of the first wrong layer, the position and the two values. |

**When reporting a problem**, send the whole log from power-up if possible. Send at least the banner, the lines `BEGIN`, `IMAGE`, `TOP5`,
`SELFTEST` and `ALL`, and every line with `SD rc`, `ERROR`, `MISMATCH` or `STOP`. If the board hangs, send the last 10 lines, the state of LD11 and DONE, the JP5/JP7 positions, and the kind of supply and card. If there is no text at all, send a clear photo of the jumpers and the name of the port you opened.
