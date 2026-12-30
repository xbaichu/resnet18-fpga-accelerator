# ResNet-18 INT8 trên ZYBO

Bản `6cd0d06d`, ZYBO rev. B, `xc7z010clg400-1`, P = 32, DEPTH = 2.304. Mô phỏng RTL với DDR giả định. Thời gian quy đổi từ nhịp bận ở FCLK0, chưa đo trên bo. Không tính thời gian ARM, GAP, tính điểm cuối, SD hay UART.

## Thời gian lõi với ảnh 0

| Mạng | fast (ms) | fixed (ms) | random (ms) |
| --- | ---: | ---: | ---: |
| dense | 132,224 | 132,747 | 135,447 |
| mac20 | 108,557 | 109,080 | 111,730 |
| mac30 | 98,333 | 98,853 | 101,477 |

## Tài liệu

* [Số nhịp, kiểm chứng, đi dây, công suất và so sánh](KET_QUA.md)
* [Dữ liệu gốc của các bảng](KET_QUA.json) và [cách chạy lại](CHAY_LAI.md)
* [Thiết kế lõi và ánh xạ thanh ghi](THIET_KE.md)
* [Kiểm thẻ, thu UART và so sánh hai bản ZYBO](../do_bo/README.md)
* [PS7 và ứng dụng ARM](HE_THONG.md) và [hướng dẫn dùng thẻ](CHAY_TREN_BO.md)
* [Mức giảm sau từng thay đổi](KE_HOACH_TOI_UU.md)
