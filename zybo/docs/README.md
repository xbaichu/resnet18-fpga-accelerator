# ResNet-18 INT8 N:4 trên ZYBO rev. B

Chọn **P = 32, DEPTH = 2.304** để chạy dense, MAC20 và MAC30 bằng cùng
một lõi trên xc7z010clg400-1. Bản 1.728 hàng tiết kiệm 9 BRAM36 khi chỉ
cần hai mạng cắt tỉa. P = 16 để dành thêm tài nguyên nếu tích hợp hệ thống
cần nhiều chỗ hơn. Đã kiểm bằng Verilator và route cả hệ thống PS7 trong
Vivado. Chưa chạy trên bo.

* [Chép thẻ SD và mở cổng nối tiếp](CHAY_TREN_BO.md)
* [Nguồn cấu hình PS7 và cách dựng bộ thẻ](HE_THONG.md)
* [Kết quả toàn hệ thống và SHA-256](KET_QUA_BO.json)

* [Thiết kế, chứng minh độ rộng và thanh ghi](THIET_KE.md)
* [Cách dựng, chạy lại và tích hợp PS7](CHAY_LAI.md)
* [Kết quả, lệnh và SHA-256](KET_QUA.json)
* [Kế hoạch giảm độ trễ](KE_HOACH_TOI_UU.md)

## Phiên bản

Mỗi DMA đọc gối tối đa bốn burst. Stem ghép hai cột. HP0 và HP1 cùng
đọc trọng số. Khi bộ đệm còn chỗ, nạp hàng kế tiếp trong lúc tính.
Bản này đi dây cả PS7 ở 125 MHz, dùng 8.221 LUT, 12.535 FF, 68 DSP,
55 BRAM36. WNS +0,115 ns, WHS +0,015 ns. Mô phỏng ảnh 0 ở P=32,
DEPTH=2.304, DDR sâu 4, chung băng thông và seed gốc 5061 cho kết quả sau.

| Mạng | fast | fixed | random |
|---|---:|---:|---:|
| Dense | 16.528.023 | 16.593.365 | 16.930.828 |
| MAC20 | 13.569.615 | 13.634.950 | 13.966.275 |
| MAC30 | 12.291.615 | 12.356.566 | 12.684.675 |

## Mốc so sánh

Cần tạo lại dữ liệu và ứng dụng cùng RTL. Các bảng từ mục toàn hệ thống và hai JSON
giữ số **bản gốc** trước A và B, gồm cả kết quả đi dây hệ thống.

Ở P=32, DEPTH=2.304, ảnh 0, DDR sâu 4, seed 5061, số nhịp
`random` của gốc và A+B lần lượt như sau.

| Mạng | Gốc | A+B |
|---|---:|---:|
| dense | 21.878.259 | 18.858.676 |
| MAC20 | 18.821.107 | 15.839.052 |
| MAC30 | 17.460.066 | 14.511.000 |

Cả ba mạng khớp từng byte ở `fast`, `fixed` và `random`. Khi hàng
đợi DDR sâu 1, bản gốc khớp số lịch sử. Độ sâu 4 làm thay đổi thứ tự
lấy số ngẫu nhiên cho ARREADY. Tổng hợp riêng lõi A+B ở 100 MHz trên
xc7z010clg400-1 dùng 7.177 LUT, 10.161 FF, 68 DSP và 55 BRAM36,
WNS ước tính +2,265 ns. Chưa đi dây hệ thống A+B hoặc đo trên bo.

## Toàn hệ thống trên xc7z010 (bản gốc)

Vivado 2025.2 đã route PS7 và lõi ở 100 MHz với 7.312 LUT, 10.719 FF,
68 DSP và 55 BRAM36. WNS +0,703 ns, WHS +0,020 ns. Cả 18.003 net cần
đi dây đã route, không có lỗi định tuyến, DRC nghiêm trọng hay điểm cuối
nội bộ thiếu ràng buộc. Năm cảnh báo DRC liên quan tới pipeline của DSP.
Khi kiểm sơ đồ khối còn bốn cảnh báo DQS của preset DDR, xem [nguồn và giới hạn](HE_THONG.md).

Chương trình C nối với RTL qua Verilator khớp từng byte của 21 lớp, GAP và
1.000 điểm FC ở mỗi lượt. Ảnh 0 có top-1 là 91, ảnh 3 là 218 cho cả ba mạng.
Chín ca lỗi và ba lượt thay ảnh đầu vào đều đạt. Bộ đếm bận trong lớp bọc
đo được 21.883.447, 18.815.534 và 17.456.826 nhịp lần lượt cho dense,
MAC20 và MAC30 ở mỗi ảnh trong sáu ca tự kiểm PC. Thứ tự truy cập thanh ghi
của C làm thay đổi vị trí trong chuỗi trễ ngẫu nhiên so với testbench cũ.

## Độ đúng (bản gốc)

Giải nén lại khớp cả 11.678.912 trọng số mỗi mạng và mỗi P. Ba mạng
là đúng ba mạng đã chấm Top-1, đáp án trùng cả năm tệp của ca mẫu. MAC20 và
MAC30 dùng hệ số của luồng mẫu như chương trình tạo ca gốc. Đối chứng đổi
hệ số MAC20 nằm trong mục `controls` của JSON.

Có 24 lần chạy toàn mạng cho ảnh 0. Mỗi lần kiểm trước pool, trước khi
cộng nhánh tắt, các đầu ra trong DDR, GAP và FC. Tất cả khớp từng giá trị,
gồm 1.885.600 byte ghi, 1.000 tổng FC và 1.000 điểm sau affine. Cả ba
mạng chọn lớp 91. Ảnh 3 cũng khớp ở cả ba mạng (P = 32, 2.304 hàng, bộ nhớ
ngẫu nhiên, cách chạy trong CHAY_LAI.md, không nằm trong JSON). Đây là phép
thử mạch, không phải phép đo độ chính xác. Chín lần làm hỏng
dữ liệu đều bị phát hiện ở đầu ra DDR, gồm ba kiểu lỗi trên ba cấu hình.

## Chu kỳ đo bằng Verilator (bản gốc)

Tổng cố định bằng năm cột đứng trước nó cộng lại. Thân và FC chỉ tính
nhịp nhân. Tải trọng số tính một nhịp cho mỗi beat 64 bit, kể cả stem.
Chờ là số nhịp tăng thêm khi chèn 8 nhịp trước R đầu và 4 nhịp trước B.
Cột khác gồm truyền dữ liệu còn lại, điều khiển và xả. Hai cột cuối
là hai lần đo riêng. Không tính thời gian của ARM. Các độ trễ bộ nhớ này là
giả định, chưa phải số đo của PS7 hay DDR3 trên board.

| P | Mạng | Thân và FC | Stem | Tải trọng số | Chờ | Khác | Tổng cố định | Tổng ngẫu nhiên |
|---:|---|---:|---:|---:|---:|---:|---:|---:|
| 32 | dense | 13.713.408 | 1.843.968 | 1.463.164 | 1.572.788 | 2.298.901 | 20.892.229 | 21.882.941 |
| 32 | MAC20 | 10.781.696 | 1.843.968 | 1.388.892 | 1.535.780 | 2.300.401 | 17.850.737 | 18.817.998 |
| 32 | MAC30 | 9.525.504 | 1.843.968 | 1.336.316 | 1.509.364 | 2.293.797 | 16.508.949 | 17.456.929 |
| 16 | dense | 27.426.560 | 3.687.936 | 1.462.140 | 2.221.764 | 3.732.244 | 38.530.644 | 39.879.382 |
| 16 | MAC20 | 21.563.136 | 3.687.936 | 1.387.868 | 2.184.340 | 3.722.888 | 32.546.168 | 33.866.710 |
| 16 | MAC30 | 19.050.752 | 3.687.936 | 1.335.292 | 2.158.284 | 3.716.374 | 29.948.638 | 31.254.215 |

So với dự báo P = 32, phần nhân dense thấp hơn 50.176 nhịp và MAC30
thấp hơn 62.720 nhịp. Chênh lệch vừa bằng phần hậu xử lý dài hơn phép nhân
ở các lớp chiếu 1×1. Dự báo stem khớp. Lượng tải của thân và FC, làm tròn đến
0,01 triệu word, là 1,46 và 1,33 triệu như dự báo.

## Sau route OOC, FCLK0 100 MHz (bản gốc)

Bảng tính cả thanh ghi ở biên đo GP0 và đồng bộ reset. Cả hai cổng AXI
và lõi cùng dùng FCLK0 qua BUFG, master AXI3 nối trực tiếp HP0 của PS7.
Các số riêng của lõi nằm trong `measurement.zybo_core`. BRAM36 là số quy
đổi, trong đó hai RAMB18 tính bằng một RAMB36.

| Chip | P | Hàng | LUT | FF | DSP | BRAM36 | WNS (ns) | WHS (ns) |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| xc7z010clg400-1 | 32 | 2.304 | 6.881 | 10.175 | 68 | 55 | +1,061 | +0,017 |
| xc7z010clg400-1 | 32 | 1.728 | 6.566 | 9.492 | 68 | 46 | +0,322 | +0,023 |
| xc7z010clg400-1 | 16 | 2.304 | 4.274 | 5.873 | 36 | 32 | +0,603 | +0,018 |
