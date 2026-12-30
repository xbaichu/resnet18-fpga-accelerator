# Tối ưu độ trễ

Bản `6cd0d06d`, ZYBO rev. B, `xc7z010clg400-1`, P = 32, DEPTH = 2.304. Mô phỏng RTL với DDR giả định. Thời gian quy đổi từ nhịp bận ở FCLK0, chưa đo trên bo. Không tính thời gian ARM, GAP, tính điểm cuối, SD hay UART.

## Đã hoàn thành

Số mili giây giảm so với bước liền trước ở chế độ `random`. Mỗi bước giữ các thay đổi của bước trước.

| Mục | Thay đổi | Dense | MAC20 | MAC30 |
| --- | ---: | ---: | ---: | ---: |
| A | Bốn burst đọc | 17,583 | 17,239 | 16,861 |
| B | Ghép cột stem | 12,613 | 12,581 | 12,630 |
| E | Tăng FCLK0 | 37,717 | 31,678 | 29,022 |
| D | Chia trọng số qua HP1 | 6,550 | 6,217 | 5,972 |
| C | Nạp trước hàng | 8,872 | 8,765 | 8,638 |

Gốc → A → B → E → D → C. Đã đối chiếu SHA-256 của cả chín tệp RTL mỗi bước. Gốc, A và B dùng xung 100 MHz theo PS7 trước E. Riêng A dùng cùng cấu hình để quy đổi, chỉ có kết quả tổng hợp lõi. Từ E, PS7 cấp đúng 125 MHz. D và C bắt đầu dùng hai cổng chung băng thông. Số nhịp C được đo lại từ bản khóa.

[Bảng nhịp và thời gian đủ ba chế độ](KET_QUA.md#từng-bước-tối-ưu)

## Còn chờ

F · Đo thời gian ARM giữa các lớp trên bo trước khi quyết định tối ưu.
