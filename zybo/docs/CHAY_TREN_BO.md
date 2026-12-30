# Chạy ResNet-18 trên ZYBO rev. B

Dùng bo **ZYBO đời đầu, XC7Z010**. Dùng thư mục `sd/` do [quy trình dựng thẻ](HE_THONG.md) tạo. Không cần mở Vivado hoặc cài Linux trên bo.
Các dòng dưới đây là dấu hiệu cần tìm khi chạy lần đầu. Chưa thử trên bo thật.

Để [kiểm thẻ, tự lặp 10 lượt và xuất bảng đo](../do_bo/README.md), chạy lệnh `chay` sau khi chép thẻ và trước khi tháo thẻ khỏi máy tính. Đóng terminal nối tiếp khác khi thu.

## 1. Chép thẻ

1. Dùng microSD có phân vùng đầu FAT32, còn trống ít nhất 128 MiB. Nếu cần định dạng, sao lưu trước vì định dạng sẽ xóa dữ liệu. Không dùng exFAT.
2. Chép **nội dung** của `sd/` vào gốc thẻ. Mở thẻ phải thấy ngay `BOOT.BIN`, `DENSE/`, `MAC20/`, `MAC30/`, `IMG3/`. Mỗi mạng có sáu tệp. Trong `IMG3/` cũng có ba thư mục mạng. Lần đầu hãy để thẻ không có `INPUT.BIN`.
3. Dùng lệnh tháo thẻ an toàn của máy tính. Gạt **SW4 về OFF**. Cắm thẻ vào **J4** ở mặt dưới bo.

## 2. Cắm dây và đặt jumper

Jumper là miếng nhựa nhỏ nối hai chân. Đổi jumper khi đã ngắt nguồn.

- **JP5** chỉ cắm một jumper vào đôi chân ghi **SD** (hai chân bên trái trong hình 4 của tài liệu). Để **JP6** hở. Bo đọc JP5 khi cấp nguồn, nên phải tắt rồi bật lại sau khi đổi.
- **JP7** chọn nguồn. Khuyến nghị đặt **WALL** và cắm bộ nguồn ổn áp 5 V DC, tối thiểu 2,5 A, đầu 2,1 mm, cực dương ở giữa vào **J15**. Không dùng nguồn 9 V hoặc 12 V. Nếu cấp điện qua cáp máy tính thì đặt **USB**. Cổng USB yếu có thể khiến bo tự khởi động lại.
- Dùng cáp **Micro USB có truyền dữ liệu** từ máy tính tới **J11**, cổng ghi USB-JTAG/UART. Vẫn cắm dây này nếu dùng nguồn WALL. Không cần dây nối UART rời.

Xem [hướng dẫn ZYBO của Digilent, hình 1, 2, 4 và mục 3.1, 5, 6](https://digilent.com/reference/_media/zybo/zybo_rm.pdf) để nhận ra đúng vị trí.

## 3. Xem kết quả

1. Mở PuTTY hoặc Tera Term ở chế độ Serial. Chọn cổng COM vừa xuất hiện khi cắm J11. Trên Linux, tìm cổng mới bằng `ls /dev/ttyUSB*`, ví dụ `picocom -b 115200 /dev/ttyUSB1` nếu cổng mới là ttyUSB1. Chọn **115200 baud, 8 bit dữ liệu, không parity, 1 stop bit, không flow control**. Bật lưu toàn bộ phiên ra tệp nếu có thể.
2. Gạt SW4 sang ON. Đèn nguồn LD11 phải sáng. Nếu cổng chỉ xuất hiện sau khi bật nguồn, mở cổng rồi nhấn **R** khi chương trình đã chạy xong để xem lại.
3. FSBL là chương trình nhỏ đọc thẻ và nạp FPGA. Tìm các dòng sau, có thể xen kẽ thông tin phiên bản.

```text
Xilinx First Stage Boot Loader
Boot mode is SD
ZYBO B R18 P=32 DEPTH=2304 FCLK=125MHz
SD0 OK
BEGIN net=DENSE image=0
```

Mỗi lượt in 21 dòng `LAYER`, một dòng `IMAGE`, một dòng `TOP5` và
`SELFTEST PASS layers=21 bytes=1885600 gap=512 scores=1000`.
Dạng `số_lớp=điểm` dùng số lớp từ 0 đến 999. Điểm là số nguyên sau FC, không phải phần trăm.
Theo đáp án đã kiểm trên PC, cả ba mạng đều có lớp đầu **91** ở ảnh 0 và **218** ở ảnh 3.
Chờ đủ sáu lượt, kết thúc bằng

```text
ALL PASS runs=6
READY press R to repeat
```

`core_cycles` đếm nhịp lõi khi bận. `arm_us` là thời gian phần mềm ngoài đoạn chờ lõi.
`total_us` gồm cả chờ. Dòng `IMAGE` cộng cả chuẩn bị bộ nhớ, GAP và tính điểm.
Đọc tệp mạng được báo riêng ở `sd_us`. Thời gian in và so đáp án không tính vào `total_us`.

## 4. Chạy ảnh JPG của bạn

Trên PC, thay đường dẫn JPG trong lệnh sau. Tệp xuất ở thư mục làm việc, tách khỏi bộ tự kiểm.

```sh
python3 -B zybo/board/picture.py anh.jpg INPUT.BIN
```

Tắt SW4, tháo thẻ rồi chép `INPUT.BIN` vào gốc thẻ. Dùng 200.704 byte
cho ảnh ghép cột. Giữ nguyên các tệp khác.
Tháo thẻ an toàn, cắm lại, bật bo. Mỗi mạng in `INFERENCE OK`, cuối cùng là `ALL OK runs=3`.
Ảnh mới không có đáp án mẫu. Muốn tự kiểm lại, tắt nguồn và lấy `INPUT.BIN` ra khỏi thẻ.
Không tháo thẻ khi bo còn điện.

## 5. Nếu không chạy

| Hiện tượng | Cách kiểm |
|---|---|
| LD11 tắt, hoặc banner lặp từ đầu | Tắt SW4, kiểm JP7 và nguồn. Nếu đang dùng USB, thử nguồn WALL đúng thông số. |
| Không có cổng nối tiếp | Kiểm tra cáp dữ liệu, J11 và trình điều khiển FTDI. Đóng chương trình khác đang giữ cổng. |
| Trống màn hình hoặc chữ rác | Kiểm tra COM, 115200 8N1, flow control tắt. Kiểm JP5, FAT32 và BOOT.BIN ở gốc. Tắt hẳn rồi bật lại. |
| Có FSBL nhưng thiếu dòng ZYBO | Ghi lại dòng cuối, trạng thái đèn DONE, thử chép lại cả bộ thẻ. |
| `ERROR mount`, `SD_INIT_FAIL`, `SD rc` hoặc mã 1 | Kiểm thẻ và tên tệp, đặc biệt thư mục IMG3. Không trộn dữ liệu hai lần dựng. |
| Mã 2 hoặc 3 | Kiểm tra ops.txt và BOOT.BIN cùng bộ P=32, sâu 2304. |
| Mã 4, 5 hoặc 6 | Lõi bận, báo lỗi hoặc quá hạn hai giây ở một lớp. Lưu log trước khi tắt nguồn. |
| `MISMATCH` hoặc mã 7, 8, 9 | Sai đầu ra lớp, GAP hoặc điểm FC. Giữ lại tên lớp đầu tiên sai, vị trí và hai giá trị. |

**Gửi lại** toàn bộ log từ khi bật nguồn nếu được. Tối thiểu gửi banner, các dòng `BEGIN`, `IMAGE`, `TOP5`,
`SELFTEST`, `ALL` và mọi dòng `SD rc`, `ERROR`, `MISMATCH`, `STOP`. Khi treo, gửi 10 dòng cuối, trạng thái LD11 và DONE, vị trí JP5/JP7, loại nguồn và thẻ. Nếu không có chữ nào, gửi ảnh rõ các jumper và tên cổng đã mở.
