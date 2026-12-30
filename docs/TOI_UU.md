# Tối ưu ResNet-18 trên ZYBO

Mốc chính là ảnh 0, mô phỏng RTL với DDR giả định ở chế độ `random`. Thời gian lấy từ nhịp bận của lõi, loại trừ ARM, GAP, tính điểm cuối, SD và UART. Chưa chạy trên bo. Xem [số liệu gốc](../zybo/docs/KET_QUA.json) và [cách kiểm](../zybo/docs/CHAY_LAI.md).

## Các lựa chọn ở bản gốc

| Trước | Đổi | Được | Mất |
|---|---|---|---|
| Xét đủ bốn kênh | Phát N lượt theo từng lớp | Bỏ lượt của trọng số bị cắt | Cần bộ chọn kênh cho từng bộ lọc |
| Nhân từng điểm | Ghép hai điểm dùng chung trọng số | Hai tích trên một DSP | Phải bù dấu và kiểm miền giá trị |
| Giữ toàn bộ bản đồ | Dùng vòng hàng ảnh | Dùng lại hàng chung giữa các cửa sổ | Đọc lại khi đổi nhóm bộ lọc |
| Truyền đủ bốn vị trí | Khi N nhỏ hơn bốn, gửi giá trị và chỉ số hai bit | Giảm số hàng trọng số | Mỗi hàng phải mang thêm chỉ số |

Các lựa chọn này đã có cùng nhau trong bản gốc. Không có số đo tách riêng từng phần. [Thiết kế lõi](../zybo/docs/THIET_KE.md) trình bày phép nhân ghép và quy tắc lưu trữ.

## Các bước cộng dồn

Bước 1 tới bước 5 lần lượt tương ứng với A, B, E, D, C trong [bảng gốc](../zybo/docs/KET_QUA.md). Mỗi hàng giữ thay đổi của hàng trước. Cột nhịp và ms đều dùng `random`. Bước 1 chỉ tổng hợp lõi, dùng mốc 100 MHz của PS7 trước bước 3 để quy đổi.

| Bước | MHz | Dense nhịp | ms | MAC20 nhịp | ms | MAC30 nhịp | ms |
|---|---:|---:|---:|---:|---:|---:|---:|
| Gốc | 100 | 21.878.259 | 218,783 | 18.821.107 | 188,211 | 17.460.066 | 174,601 |
| 1 | 100 | 20.120.004 | 201,200 | 17.097.160 | 170,972 | 15.773.973 | 157,740 |
| 2 | 100 | 18.858.676 | 188,587 | 15.839.052 | 158,391 | 14.511.000 | 145,110 |
| 3 | 125 | 18.858.676 | 150,869 | 15.839.052 | 126,712 | 14.511.000 | 116,088 |
| 4 | 125 | 18.039.876 | 144,319 | 15.061.947 | 120,496 | 13.764.446 | 110,116 |
| 5 | 125 | 16.930.828 | 135,447 | 13.966.275 | 111,730 | 12.684.675 | 101,477 |

### Bước 1. Bốn cụm đọc đang chờ

**Trước.** DMA đợi hết một cụm mới yêu cầu cụm sau.

**Thay đổi.** Giữ độ dài tối đa bốn cụm trong hàng đợi.

**Lợi ích.** Địa chỉ kế tiếp có thể đi trước dữ liệu cuối.

**Đánh đổi.** Cần thêm logic theo dõi và xả giao dịch khi lỗi.

### Bước 2. Ghép cột ở stem

**Trước.** Ảnh ba kênh không dùng hết hai nhóm bốn.

**Thay đổi.** Đặt hai cột RGB và phần đệm vào một từ 64 bit.

**Lợi ích.** Mỗi hàng kernel chỉ cần bốn cặp cột.

**Đánh đổi.** Cần thêm quy tắc ghép ảnh và ghép trọng số riêng cho hai mép.

### Bước 3. Tăng xung

**Trước.** PS7 cấp 100 MHz.

**Thay đổi.** Đặt thanh ghi điều khiển riêng cho từng bộ lọc và chốt dữ liệu sau DMA.

**Lợi ích.** Hệ thống đạt 125 MHz sau đi dây, số nhịp giữ nguyên.

**Đánh đổi.** Cần thêm thanh ghi và phần dư định thời bị giới hạn. Độ trễ DDR giả định theo nhịp vẫn cần kiểm trên bo.

### Bước 4. Thêm HP1

**Trước.** HP0 nhận toàn bộ trọng số.

**Thay đổi.** Để HP0 đọc nửa đầu làm tròn lên và HP1 đọc phần còn lại.

**Lợi ích.** Hai cổng có thể cùng nhận dữ liệu.

**Đánh đổi.** Cần thêm DMA, khối ghép hàng và xử lý tranh chấp cổng ghi. Cả hai cùng dùng một DDR.

### Bước 5. Nạp trước hàng

**Trước.** Mạch đợi hết hàng mới nạp tiếp.

**Thay đổi.** Dùng cổng nhớ rảnh sau lượt đầu khi N từ hai trở lên và vòng đủ chỗ.

**Lợi ích.** Một phần nạp ảnh trùng lúc nhân mà không tăng BRAM.

**Đánh đổi.** Cần thêm hàng đợi và logic kiểm địa chỉ. Lớp chập 3×3 bước hai vẫn nạp tuần tự.

Ở `random`, giữ MAC30 và đi từ gốc tới bước 5 giảm 27,35% số nhịp và 41,88% thời gian. Giữ nguyên bản sau bước 5 rồi đổi Dense sang MAC30 giảm 25,08% thời gian. Đây là hai phép so khác nhau.

Xem [phân chia nhịp và ba chế độ DDR](../zybo/docs/KET_QUA.md) hoặc [lõi trước dùng đối chiếu](LOI_ZU7EV.md).
