# Đo ResNet-18 trên ZYBO qua J11

Chạy các lệnh từ gốc kho bằng Python 3.9 trở lên. Trên Linux chỉ cần thư viện chuẩn. Không cần Vivado. Thư mục kết quả phải **chưa tồn tại** và nên ở ngoài kho. Mỗi lượt chạy đủ DENSE, MAC20, MAC30 trên ảnh 0, sau đó trên ảnh 3. Mặc định 10 lượt gồm lượt khởi động và 9 lần gửi `R`, tổng cộng 60 lần chạy mạng.

## 1. Thử khi chưa có bo

```sh
python3 zybo/do_bo/kiem_thu.py
python3 zybo/do_bo/do.py doc zybo/do_bo/mau/thu125.txt --thu-nghiem -o ../vi-du-125
```

Bộ thử Linux dùng cặp cổng giả PTY và thư mục tạm. Hai tệp `mau/thu*.txt` **chỉ dùng để thử**, không dùng để kết luận về tốc độ. Dòng đầu gắn nhãn thử. Phần khởi động và READY lấy từ `board/zynq.c`. Các dòng mạng là đầu ra của `board/app.c` biên dịch trên máy tính.

- 100 MHz dùng bản `647b9e24` và bộ thẻ mốc. Hàm I/O giả chép đáp án từng lớp vào bộ đệm, dùng bộ đếm giả và đồng hồ giả. Các phép tính GAP, điểm cuối, tự kiểm và in log do ứng dụng thực hiện.
- 125 MHz dùng sáu log `run_network` đã lưu từ phép thử `board/host.cpp` của bản `6cd0d06d`. Ghép đúng thứ tự `run_all`, thêm dòng kết thúc của hàm đó, bỏ dòng chẩn đoán riêng của máy thử. Thời gian ARM ở đây cũng là giả lập.

## 2. Một lệnh cho mỗi bộ thẻ

1. Đọc [cách chuẩn bị thẻ, jumper và nguồn](../docs/CHAY_TREN_BO.md). Giữ một thư mục gốc cho mỗi bộ. Chép nội dung bộ cần đo vào thẻ FAT32. Không để `INPUT.BIN`. Giữ nguyên thẻ đang gắn trên máy để script kiểm.
2. Thay hai đường dẫn đầu trong lệnh bằng thư mục gốc có `BOOT.BIN` và thư mục gốc thẻ đang gắn. Không nhập tên thiết bị khối. Chọn `--nguon WALL`, `USB` hoặc `khac` theo nguồn thật. Đóng mọi chương trình đang mở UART.
3. Khi script báo khớp SHA-256, tháo thẻ an toàn, lắp vào J4 khi SW4 đang OFF, nối cáp dữ liệu J11 rồi nhấn Enter. Chờ dòng **Đã mở … 115200 8N1** mới bật SW4. Không cần tự nhấn R.
4. Chờ thông báo số lượt đạt và lỗi. Khi đổi thẻ, tắt bo trước. Giữ nguyên nguồn và điều kiện thử để hai lần đo dễ so sánh.

Ví dụ Linux, với thẻ đã gắn ở `/mnt/sd` và các thư mục gốc nằm cạnh kho. Chạy từng lệnh sau khi chép đúng bộ tương ứng.

```sh
python3 zybo/do_bo/do.py chay ../zybo-sd-20261229 /mnt/sd --mhz 100 --nguon WALL -o ../do-100
python3 zybo/do_bo/do.py chay ../zybo-sd-20261230 /mnt/sd --mhz 125 --nguon WALL -o ../do-125 --cu ../do-100
```

Nếu chỉ đo bản mới, bỏ `--cu ../do-100`. Thêm `-n 2` để thử nhanh, `--timeout 180` để cho phép tối đa 180 giây mỗi lượt (mặc định 120 giây kể cả thời gian chờ bật bo), `--ghi-chu "thẻ lần 2"` để ghi điều kiện đo. Tránh ghi tên người, máy, số seri hoặc đường dẫn riêng. Cổng không được lưu vào thông tin phiên. Nếu đã có tệp công suất từ cùng phép đo, thêm `--dien ../dong-ho.csv`.

### Dùng từng bước riêng

```sh
python3 zybo/do_bo/do.py the ../zybo-sd-20261230 /mnt/sd
python3 zybo/do_bo/do.py thu --mhz 125 --nguon USB --port /dev/ttyUSB1 -o ../phien
python3 zybo/do_bo/do.py doc ../phien/uart.bin -o ../doc-lai
python3 zybo/do_bo/do.py so ../do-100 ../do-125 -o ../doi-chieu
```

- `the` chỉ đọc hai thư mục, so SHA-256 từng tệp và báo thiếu, sai và còn sót `INPUT.BIN`. Mục thừa khác, ví dụ thư mục hệ thống do Windows tự tạo, chỉ được nhắc tên vì bo không đọc. Tên được so không phân biệt hoa thường như FAT. Kiểm cả tệp ẩn. Nếu khác nhau, xem danh sách rồi kiểm tra lại cách chép. Không có bước tự xóa hay định dạng. Hãy dùng bộ gốc tin cậy, vì đối chiếu hai bản sao không xác định được lỗi chung của cả hai.
- `thu` dùng khi đã kiểm thẻ. Mở cổng trước khi khởi động để nhận banner. `--mhz` là giá trị **mong đợi**, số dùng tính thời gian lấy từ `FCLK` trên UART. Nếu lỡ banner, mở lại phiên mới và khởi động lại bo để thu đủ từ đầu.
- `doc` nhận log nguyên byte hoặc văn bản UART ASCII dùng LF hay CRLF, gồm banner, `SD0 OK` và các lượt. Giữ `phien.json` cạnh `uart.bin` để kiểm cả số lượt yêu cầu, trạng thái phiên và nhãn thử. Không dùng `gio.txt` làm đầu vào.
- `so` nhận hai thư mục có `ket_qua.json` theo thứ tự 100 rồi 125 MHz. Không trộn phiên thử với phiên đo. Giảm (%) bằng 100 nhân (trước trừ sau) chia trước. Để trống nếu mẫu số bằng 0. Các cột thời gian trong CSV dùng microgiây.

### Cổng J11 và lỗi thường gặp

Linux tự tìm FTDI hai giao diện, ưu tiên giao diện B (01) khi nhận ra duy nhất một cổng. Nếu có nhiều lựa chọn, chọn theo số thứ tự hoặc chỉ định `--port`. Xem `ls -l /dev/serial/by-id/` trước và sau khi cắm. Dùng cổng UART, thường là `if01`. Không đoán theo số cuối nếu có nhiều thiết bị. Nếu cổng chưa hiện, kiểm cáp và trình điều khiển. Nếu chỉ hiện khi cấp nguồn, giữ cổng mở rồi khởi động lại bo để bắt banner.

Khi thiếu quyền, kiểm `ls -l /dev/ttyUSB*` và `id -nG`. Nếu nhóm của thiết bị là `dialout` hoặc `uucp`, nhờ quản trị viên thêm tài khoản vào đúng nhóm bằng `sudo usermod -aG dialout "$USER"` hoặc `sudo usermod -aG uucp "$USER"`, rồi đăng xuất và đăng nhập lại. Đóng PuTTY, picocom hoặc terminal khác. Không cần chạy script bằng quyền root.

Windows dùng PowerShell, cài thêm pyserial. Xem cổng trong Device Manager. Ví dụ với thẻ E: và UART COM6

```powershell
py -m pip install pyserial
py zybo/do_bo/do.py chay ../zybo-sd-20261230 E:/ --mhz 125 --port COM6 --nguon WALL -o ../do-win
```

Cấu hình cố định 115200, 8 bit, không parity, một bit dừng, không điều khiển luồng. Vài byte nhiễu lúc bật nguồn, trước banner, được bỏ qua. Khi treo, chữ rác, lỗi so sánh, sai tần số hoặc rút cáp, script dừng và trả mã khác 0. Ctrl+C vẫn giữ byte đã thu. Xem `luot.csv` và phần cuối `gio.txt`. Khi gặp STOP, xem [bảng xử lý lỗi](../docs/CHAY_TREN_BO.md). Không phát tiếp R để bỏ qua lỗi.

## 3. Đọc kết quả

| Tệp | Nội dung |
|---|---|
| `uart.bin`, `gio.txt`, `phien.json` | Byte nhận, thời điểm UTC khi nhận dòng và gửi R, thông tin phiên và băm BOOT.BIN khi dùng chay |
| `ket_qua.json`, `luot.csv` | Lượt đạt, lỗi và số dòng phát hiện, ảnh và lớp đã thu, thống kê trong JSON |
| `anh.csv`, `lop.csv` | Dữ liệu từng lượt theo mạng, ảnh và lớp. Xem cột ok trước khi dùng |
| `so.csv` | Mỗi mạng và ảnh có một dòng IMAGE và 21 dòng lớp. Cột n là số lượt đạt |
| `bang.md`, `bang.tex` | Bảng Markdown và mảnh LaTeX cho môi trường bang đen trắng, chưa chèn vào báo cáo |
| `hinh.csv` | Dữ liệu pgfplots. Lọc theo net và image. pos bằng 0 là cả ảnh, 1–21 theo thứ tự lớp. Dùng col sep=comma và unbounded coords=jump |
| `hai_the.csv`, `hai_the.md`, `hai_the.tex` | So hai phiên. CSV gồm cả các lớp, bảng tóm tắt thời gian lõi theo ảnh |

Một lượt đạt phải đúng thứ tự sáu cặp mạng/ảnh, đủ 21 lớp mỗi cặp, đúng IMAGE, TOP5, SELFTEST, ALL PASS và READY. Các lỗi làm hỏng cả lượt. Khi đọc lại, bộ đọc có thể tiếp tục từ READY hoặc banner mới. Chỉ lượt đạt được tổng hợp. Nếu tất cả lỗi thì chỉ có log và dữ liệu chẩn đoán. UART không kèm checksum, nên không thể phát hiện mọi thay đổi vẫn tạo dòng hợp lệ, ví dụ mất một chữ số của sd_us.

- `meas_*` là số đo, gồm trung vị, nhỏ nhất, lớn nhất. `core_us` bằng nhịp bận chia MHz. `arm_us` là phần ngoài khoảng đợi lõi. `total_us` gồm khoảng đợi. Không cộng thêm ARM vào tổng. `total_sd_us` cộng SD và tổng của cùng ảnh trước khi lấy trung vị. Chưa gồm thời gian in UART và kiểm đáp án.
- Tổng nhịp phải khớp chính xác với 21 lớp. Cả thời gian ARM và tổng phải cộng thêm prep, GAP và affine, không cộng SD. Ứng dụng cộng tick trước khi chia nguyên cho 325. Khi cộng lại 24 số đã chia, chênh lệch hợp lệ từ 0 đến 23 microgiây. Bộ đọc còn kiểm khả năng có chung phần dư của ba khoản bổ sung.
- `sim_fast`, `sim_fixed`, `sim_random` là nhịp mô phỏng trong [KET_QUA.json](../docs/KET_QUA.json). `delta_pct_*` bằng 100 nhân (trung vị đo trừ mô phỏng) chia mô phỏng. Dương là đo chậm hơn. Không mượn số từ ảnh hoặc tần số khác. Trống, null, nan hay dấu — đều nghĩa là **không có số mô phỏng**.

| Bộ thẻ | Ảnh 0 | Ảnh 3 |
|---|---|---|
| 100 MHz | steps.Gốc, tổng mạng cho ba chế độ, thiếu từng lớp | Không có số mô phỏng |
| 125 MHz | cycles, tổng và đủ 21 lớp ở cả ba chế độ | images, chỉ tổng mạng random |

## 4. Công suất cả bo

Sao chép [dien.csv](dien.csv) ra ngoài kho và điền **trung bình từng khoảng** từ đồng hồ USB hoặc nguồn đo được dòng điện, dùng dấu chấm thập phân. Nếu chỉ đọc điện áp và dòng điện, tính W bằng V nhân A tại từng mẫu trước khi lấy trung bình. Đo ở đầu cấp nguồn thực sự cho bo. Khi cấp nguồn WALL, đồng hồ trên cáp J11 không đo toàn bộ nguồn đó.

- `bat_dau` là giờ bắt đầu theo ISO 8601, ví dụ `2026-12-30T09:00:00+07:00`. Các khoảng không chồng lên nhau. `giay` là thời lượng và `watt` là công suất trung bình trong khoảng.
- `nghi` là bo đã bật nhưng đang đợi R, số ảnh bằng 0. `chay` là khoảng đo trọn lượt từ R tới READY. Ghi số lần chạy mạng hoàn tất trong cửa sổ đó, mỗi lượt đủ là 6. Không đếm sáu lần cho từng mẫu trong cùng lượt. Nên dùng nhiều lượt liên tiếp và cùng cấu hình nguồn.
- Chạy `python3 zybo/do_bo/do.py dien --dien ../dong-ho.csv -o ../do-dien`. Trong `dien.json`, idle_w và run_w là trung bình có trọng số theo thời lượng. delta_w bằng chạy trừ nghỉ. board_j_per_image bằng tổng W × giây lúc chạy chia số ảnh. extra_j_per_image trừ phần nền nghỉ trong cùng thời lượng trước khi chia.

Đây là năng lượng cả bo trên mỗi lần chạy mạng trong cửa sổ đo, kể cả đọc thẻ, chờ và UART. Lõi chỉ hoạt động từng đợt ngắn xen giữa các lần đọc thẻ. Đồng hồ chậm có thể bỏ lỡ đỉnh. Không suy ra công suất riêng của lõi từ các cột này. Đo lõi liên tục cần một chế độ lặp riêng trong tương lai.

## 5. Gửi kết quả

Nén riêng thư mục mỗi phiên, giữ `uart.bin`, `gio.txt`, `phien.json`, `ket_qua.json`, các CSV và bảng. Gửi cả lượt lỗi. Nếu đo điện, kèm CSV gốc, `dien.json` và mô tả loại đồng hồ. Kiểm tra ghi chú và log trước khi chia sẻ. Không gửi BOOT.BIN hay toàn bộ thẻ. Không đưa log thử hoặc số đo chưa kiểm vào báo cáo.
