# Kế hoạch tăng tốc bản Zybo cho đồ án

**Mục tiêu:** ResNet-18 chạy nhanh hơn trên ZYBO rev. B (xc7z010), vẫn đúng từng byte, và cả báo cáo dùng một thiết kế duy nhất là bản Zybo.

## Hiện trạng (commit `647b9e24`)
- Đã đi dây ở 100 MHz: 7.312/17.600 LUT, 68/80 DSP, 55/60 BRAM36, dư 0,703 ns. Chưa chạy trên bo.
- Mạng MAC30 mất 17.456.826 nhịp, khoảng 175 ms mỗi ảnh, trong mô phỏng với DDR giả định.
- Bộ đọc DDR gửi một yêu cầu rồi chờ xong mới gửi tiếp. Ở độ trễ giả định 8 nhịp, phần chờ là 1.509.364 nhịp.
- Đường chậm nhất không có cổng logic nào: chỉ là dây từ `en_reg[7]` tới các thanh ghi tổng, 94% là trễ dây.

## Các cách giảm độ trễ (số nhịp là ước cho MAC30, chưa thử trên RTL)
- **A. Gửi sẵn yêu cầu đọc DDR.** Sửa `zybo_dma.sv` cho 2 rồi 4 yêu cầu cùng chờ. Bớt tối đa 1,5 triệu nhịp chờ.
- **B. Dùng đủ bộ nhân ở lớp đầu.** Ảnh chỉ có 3 kênh nên một nửa bộ nhân đang nhân với 0, và mỗi điểm ảnh đọc 32 byte mà chỉ dùng 3. Xếp hai điểm ảnh cạnh nhau vào một word: phần nhân còn 84 thay vì 147 nhịp mỗi cặp điểm. Bớt khoảng 1,1 triệu.
- **C. Nạp hàng ảnh kế tiếp trong lúc đang nhân.** Bộ đệm hiện có đủ chỗ cho các lớp 3×3 bước 1, không thêm BRAM. Phải chia cổng ghi với cổng đọc. Bớt tối đa 0,57 triệu.
- **D. Thêm cổng DDR thứ hai (HP1) để nạp trọng số nhanh gấp đôi.** Bớt tối đa 0,67 triệu.
- **E. Tăng xung nhịp** lên 125 MHz, đạt rồi mới thử khoảng 150. Bắt đầu bằng nhân bản thanh ghi cho phép trong `zybo_tile.sv`. Đây là phần lợi nhất.
- **F. Bớt việc của ARM giữa các lớp,** chỉ làm nếu số đo trên bo cho thấy phần này đáng kể.

## Các bước
1. **Đo bản hiện tại trên bo.** Chạy cả ba mạng, lưu log cổng nối tiếp. Đây là số "trước tối ưu", và cho biết DDR thật chậm cỡ nào.
2. **Làm A, B, C, D, từng cái một.** Mỗi cái mô phỏng và ghi số trước, sau. Cái nào không nhanh hơn thì bỏ.
3. **Làm E sau cùng,** khi mạch đã ổn định.
4. **Khóa bản cuối và chạy lại toàn bộ số liệu** (mục dưới), rồi dựng lại thẻ SD.
5. **Đo bản mới trên bo,** cùng ảnh và cùng cách đo với bước 1.
6. **Sửa báo cáo:** đưa thay đổi báo cáo mới nhất từ `main` sang, viết lại kiến trúc, tối ưu và kết quả theo Zybo. Lõi ZU7EV cũ chỉ còn một mục so sánh ngắn.

## Chạy lại toàn bộ số liệu
- **Một bản mã duy nhất.** Khóa một commit sau khi A–E xong. Mã mô phỏng, mã đi dây và mã trên thẻ SD phải trùng SHA-256. Sửa RTL sau đó thì chạy lại từ đầu.
- **Từng bước tối ưu:** bản gốc, thêm A, thêm B, thêm C, thêm D, rồi E. Mỗi bước đủ ba mạng (chưa cắt, MAC20, MAC30), cùng mô hình DDR, để có bảng "mỗi tối ưu bớt bao nhiêu".
- **Số nhịp bản cuối:** tổng mỗi ảnh, từng lớp, và chia theo nhân, nạp trọng số, nạp ảnh, chờ DDR, phần khác. Chạy ba mức DDR: không trễ, trễ cố định, trễ ngẫu nhiên.
- **Độ đúng:** mười ảnh thật × ba mạng, so từng giá trị với phần mềm số nguyên, cộng chín ca lỗi.
- **Phần cứng:** LUT, FF, DSP, BRAM, setup, hold sau đi dây cả hệ thống, và công suất Vivado ước tính theo hoạt động mô phỏng.
- **So sánh:** tính lại bảng so với bản gốc, CPU, GPU và các bộ tăng tốc khác theo số Zybo.
- **Không chạy lại:** huấn luyện và Top-1 trên 50.000 ảnh, vì mạng và phép tính không đổi.
- **Sau khi có số trên bo:** đặt độ trễ DDR của mô phỏng theo số đo rồi chạy lại một lượt, ghi mô phỏng và đo thật ở hai cột riêng.
- **Bảng do script sinh ra** từ một tệp JSON, báo cáo lấy số từ đó. Số cũ của ZU7EV không để lẫn vào.

## Mốc đạt
- Khớp từng byte với bản cũ ở mọi lớp và 1.000 điểm số. Top-1 trên 50.000 ảnh giữ nguyên vì không đổi mạng.
- Đi dây hết, setup và hold không âm, vẫn vừa xc7z010, BRAM không quá 60.
- Ước lạc quan khi mọi cách đều được: khoảng 12,6 triệu nhịp, tức 101 ms ở 125 MHz hoặc 84 ms ở 150 MHz, so với 175 ms nay. DDR thật có thể làm chậm hơn.

## Không làm
- Không thêm bộ nhân, không đổi mạng, không huấn luyện lại. DSP và BRAM đã gần đầy.
- Không gọi số mô phỏng là số đo trên bo.
