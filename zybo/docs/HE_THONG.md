# Hệ thống PS7 và bộ thẻ SD

[Hướng dẫn sử dụng](CHAY_TREN_BO.md) dành cho người đã có bộ thẻ.
[Kết quả giai đoạn 2](KET_QUA_BO.json) tách riêng khỏi số OOC giai đoạn 1.

Các số đi dây và bộ thẻ trong JSON thuộc bản gốc trước A và B.

## Nguồn cấu hình

- [Tài liệu ZYBO rev. B của Digilent](https://digilent.com/reference/_media/zybo/zybo_rm.pdf) mô tả chip, sơ đồ chân MIO ở bảng 3, bộ nhớ ở mục 4, UART, microSD và nguồn xung PS. [board.xml](https://github.com/Digilent/vivado-boards/blob/d8d43ed9f3f7e367ee3de82782ed601d88305677/new/board_files/zybo/B.4/board.xml) chọn xc7z010clg400-1 và PS7 FIXED_IO. B.4 là thư mục định nghĩa bo ZYBO, phiên bản board_part 2.0.
- [Preset ps7_preset](https://github.com/Digilent/vivado-boards/blob/d8d43ed9f3f7e367ee3de82782ed601d88305677/new/board_files/zybo/B.4/preset.xml) cấp toàn bộ tham số PS7 của bo, gồm PLL, MIO, mức áp, tốc độ cạnh, điện trở kéo, DDR, SD và UART. Các tham số khác giữ mặc định của IP processing_system7 5.5. Tất cả thay đổi sau preset nằm trong [board.tcl](../board/board.tcl). Bản dựng ghi giá trị thực áp dụng vào `build/hw/ps.tsv`. Các chân PS chuyên dụng đi thẳng qua DDR và FIXED_IO. Không dùng clock PL 125 MHz hay gán MIO bằng XDC.
- Theo preset, PS_CLK 50 MHz, CPU 650 MHz, DDR3 x32 một rank 512 MiB ở 525 MHz. Tài liệu liệt kê cả MT41J128M16JT-125 và MT41K128M16JT-125. Bo khai báo hai chip J. Vivado 2025.2 không có đúng chuỗi J JT-125 trong danh sách PS7 nên giữ lựa chọn K JT-125 của Digilent. Các trễ đường bo theo lane 0 đến 3 lần lượt là 0,176 / 0,159 / 0,162 / 0,187 ns. DQS so với CLK là −0,073 / −0,034 / −0,030 / −0,082 ns. Bật cả write leveling, read gate và data eye như preset. Vivado cảnh báo **PSU-1 đến PSU-4** khi kiểm BD do bốn giá trị âm. Giữ nguyên cảnh báo này. DRC sau route đánh giá thiết kế FPGA, chưa xác nhận được DDR vật lý.
- Theo bảng chân và preset, SD0 50 MHz qua MIO 40–45, phát hiện thẻ MIO 47. Tắt đầu WP qua EMIO vì khe microSD không có công tắc chống ghi. Tắt USB0 và TTC0 không dùng. UART1 dùng MIO 48–49, clock 100 MHz, 115200 8N1. Cầu UART USB tại J11 hoạt động độc lập với USB0 của PS.
- FCLK0 125 MHz (IO PLL 1.000 MHz chia 8) cấp GP0, HP0, HP1, bộ đổi giao thức và lõi. FCLK_RESET0_N vào proc_sys_reset 5.0, cực tính do Vivado suy ra và kiểm lại bằng Tcl. Dùng peripheral_reset cùng clock cho lõi và peripheral_aresetn cho bộ đổi. dcm_locked buộc 1 vì lấy FCLK trực tiếp. GP0 qua axi_protocol_converter 2.1 từ AXI3 sang AXI4-Lite, vùng 4 KiB tại `0x43C00000`. HP0 và HP1 nối thẳng AXI3 64 bit, tối đa 16 beat, DDR thấp qua địa chỉ 0 đến 0x1fffffff. HP1 chỉ đọc trọng số. IRQ mức cao vào IRQ_F2P[0]. Phần mềm dùng polling bit done và xóa bằng ghi 2, không cần bật ngắt GIC.

## Xung lõi

[DS187, bảng 44 và 47](https://www.bdtic.com/DataSheet/XILINX/DS187.pdf#page=23)
ghi 150 MHz là mức điển hình của GP master và HP slave. Đây không phải
bảo đảm định thời. [Bảng 62](https://www.bdtic.com/DataSheet/XILINX/DS187.pdf#page=38)
ghi 464 MHz cho DSP48E1 loại −1 khi dùng đủ thanh ghi. Kiểm cả đường đi
thực của hệ thống bằng Vivado. Đọc tần số từ PCW_ACT_FPGA0_PERIPHERAL_FREQMHZ
trong XSA, đối chiếu chu kỳ sau đi dây và in lên UART.

## Mã ARM

[UG585 của AMD](https://docs.amd.com/r/en-US/ug585-zynq-7000-SoC-TRM) mô tả các địa chỉ cố định của PS7, SDIO0, UART1, DevCfg và Global Timer. [xparameters.h](../board/bsp/xparameters.h) chọn một bộ điều khiển cho mỗi thiết bị dùng trong BSP, SD bốn đường dữ liệu, không coherent, FatFs một volume chỉ đọc. XSA cung cấp cấu hình clock, trích xuất `ps7_init.c/h` và bản đồ địa chỉ. FSBL ở OCM, chương trình ARM bắt đầu tại 0x01000000, stack từ vùng 0x02000000. Dành riêng 16 MiB từ 0x10000000 cho DMA.

PC có Clang và LLD, thiếu Vitis, arm-none-eabi-gcc và newlib. [arm.py](../board/arm.py) dùng Clang cho Cortex-A9, mã startup, trình điều khiển, xilffs và [FSBL chính thức AMD xilinx_v2025.2](https://github.com/Xilinx/embeddedsw/tree/xilinx_v2025.2/lib/sw_apps/zynq_fsbl). Chuyển cú pháp GNU as trong bản sao tại build/arm, đặt SIM_MODE=0 và đánh dấu section vector có mã thực thi. Các hàm C và chia số nguyên cần cho bản freestanding nằm trong [bsp](../board/bsp). Bootgen ghép FSBL, bitstream và ứng dụng theo thứ tự đó.

[app.c](../board/app.c) kiểm độ dài, hình dạng và giới hạn địa chỉ trước khi ghi thanh ghi. CPU flush ảnh DDR trước khi giao cho PL, invalidate đầu ra từng lớp sau done và flush GAP trước FC. Với ảnh mới, thay đầu vào stem bằng dữ liệu [picture.py](../board/picture.py) gọi trực tiếp load_image và pack_image. Dừng khi có lỗi hoặc quá hạn để không ghi đè vùng DMA đang bận. Dữ liệu mẫu có 21 đầu ra, gồm cả 1.000 tổng FC thô. GAP làm tròn bằng (tổng + 24) chia nguyên cho 49. Tính M × tổng + B bằng int64, xếp điểm giảm dần, ưu tiên chỉ số nhỏ khi bằng điểm.

[Thanh ghi 0x40](../board/zybo_board_core.v) đếm nhịp FCLK từ BVALID đầu tiên của START thành công tới khi IRQ lên. Verilator so với từng chu kỳ busy của lõi. Global Timer chạy ở CPU/2, 325 tick/µs. Mỗi lớp đo từ trước kiểm busy đến sau invalidate. arm_us trừ khoảng từ ghi START đến khi đọc được done, gồm cả việc loại thời gian polling. total_us của ảnh cộng các khoảng đo lớp, chuẩn bị bộ nhớ, GAP và FC. sd_us chỉ đo tải tệp mạng. Không cộng in UART hay so đáp án. Mọi số µs do host in ra chỉ phục vụ mô phỏng.

## Dựng lại trên PC

Chép `tools/r18.py`, `zybo/rtl`, `zybo/sim`, `zybo/tools` và `zybo/board` từ cùng bản mã vào đúng cấu trúc thư mục trên PC. Không đồng bộ lại các tệp nguồn trong khi Vivado đang chạy.

```sh
bash zybo/board/sd.sh
```

Script kiểm SHA-256 nguồn Digilent và AMD, dùng Vivado và Bootgen 2025.2, Clang/LLD, GCC/G++, Verilator, Python của môi trường thesis-20261225, mkfs.fat và mcopy. Dùng tối đa bốn luồng Vivado và bốn tác vụ kiểm thử song song. Chỉ định dạng tệp tạm, không ghi thiết bị. Sau khi có dữ liệu, log và XSA đúng cùng bản mã, có thể chạy `bash zybo/board/sd.sh pack` để dựng lại ARM và đóng gói. Chế độ này không chạy lại Vivado hay mô phỏng. Kiểm kết quả ở `build/KET_QUA_BO.json`, phần cứng ở `build/hw/zybo.bit` và `build/hw/zybo.xsa`. Chỉ chép nội dung `sd/` lên thẻ.

## Phạm vi kiểm tra

- Sáu ca dùng cùng mã C trên PC, thanh ghi nối vào Verilator sau bộ chuyển GP0, dùng chung bộ nhớ với mô hình HP0 và HP1. Độ trễ đọc ngẫu nhiên 0–15, phản hồi ghi 0–7 chu kỳ, backpressure ngẫu nhiên, seed 5061. Chế độ cố định 8 nhịp đọc ở giai đoạn 1 là giả định mô phỏng. Chưa đo PS7 hoặc DDR3.
- Chín ca lỗi ban đầu gồm ID cấu hình, tệp ngắn, địa chỉ sai, timeout, RRESP, BRESP, RID, BID và sửa byte đáp án. Thử thêm RRESP, RID của HP1, RLAST sớm và muộn của từng cổng, giữ AR tại mỗi cổng khi cổng kia báo lỗi. Ca timeout giữ RVALID thấp và tăng tốc đồng hồ giả. Ca sửa đáp án phải báo layer1.0.conv1 byte 7.
- Kiểm đường ảnh mới bằng cách lấy phần ảnh 3 làm INPUT.BIN giả lập và chạy cả ba mạng của bộ ảnh 0. Kiểm tệp XSA chứa cùng bitstream, bảng phân vùng và các đoạn ELF trong BOOT.BIN, rồi chép vào ảnh FAT32 và đọc lại so SHA-256.
- **Chưa thử trên bo** gồm BootROM và FSBL, DDR và training, cache và DMA thật, SD, UART, ngắt, timer, nguồn, thời gian từng lớp và toàn ảnh. Trường `board_measurements` để null tới khi đo.
