# Lõi trước trên XCZU7EV

Tài liệu này chỉ dùng để đối chiếu. Thiết kế chính hiện nay là [lõi ZYBO](../zybo/docs/README.md). Xem [các tối ưu trên ZYBO](TOI_UU.md). Số liệu bên dưới thuộc mô phỏng lõi trước với đầu vào liên tục và báo cáo đi dây riêng.

Mỗi mục trả lời bốn câu: trước đó mạch làm gì, đổi gì, được gì, mất gì. Trừ khi ghi khác, số cycle đo trên RTL cho một ảnh với mạng **chưa cắt**. Số gốc ở [../results/ket_qua.json](../results/ket_qua.json).

Vài từ dùng nhiều:

- **Cycle**: một nhịp clock. Ở 150 MHz, 150.000 cycle dài 1 ms.
- **Tổng riêng**: tổng đang cộng dở của một điểm đầu ra.
- **Stem**: phần đầu mạng, gồm chập 7 × 7 và max-pool.
- **Hậu xử lý**: nhân hệ số, làm tròn về INT8, cộng nhánh tắt, ReLU.
- **BRAM, URAM, DSP**: khối nhớ nhỏ, khối nhớ lớn và bộ nhân có sẵn trên chip.

## Đường đi của dữ liệu

```
cổng 64 bit ─┬─ chương trình, hệ số ───────────────┐
             ├─ ảnh ── stem ── feature map         │
             └─ trọng số nén ── trang trọng số     │
                                    │              │
   feature map ── chọn kênh ── 512 bộ nhân ── tổng riêng ── hậu xử lý ×2 ─┐
        └────────────────────────────────────────────────────────────────┘
```

| Phần | File chính |
|---|---|
| Khối trên cùng, nhận dữ liệu, giữ chương trình và hệ số | `r18_p256_link.sv` |
| Nối stem, bộ điều khiển và bộ nhớ | `openeye_mac20_resource_top.sv` |
| Bộ điều khiển chạy từng lệnh của mạng | `openeye_graph_engine.sv` |
| Dàn nhân và cộng dồn | `openeye_filter_parallel.sv` |
| Đường tính bỏ lượt cho lớp đã cắt | `openeye_stage2_strip_*.sv` |
| Mở gói trọng số | `openeye_p256_weight_unpack.sv` |
| Tổng riêng | `openeye_dual_lane_scatter.sv` |
| Hậu xử lý | `openeye_postops_*.sv` |
| Stem | `openeye_stem_*.sv`, `openeye_maxpool3_stream.sv` |

## 1. Thay lưới PE bằng một dàn nhân đứng cạnh bộ nhớ

**Trước.** Trong OpenEye, dữ liệu đi qua bộ đệm, router, lưới PE, bộ gom, bộ nhớ tổng riêng, hậu xử lý rồi quay lại bộ đệm. Mỗi chặng đều tốn cycle, còn lưới 48 PE chỉ làm 96 phép nhân mỗi cycle.

**Đổi.** Bỏ router và lưới PE. Bộ nhớ feature map cấp thẳng cho 256 bộ cộng dồn, mỗi bộ hai phép nhân. Tổng riêng đi thẳng qua hậu xử lý về lại bộ nhớ.

**Được.** Cùng mạng, cùng chip, clock 100 MHz:

| | Tích mỗi cycle | Cycle | LUT | DSP | BRAM36 | URAM |
|---|---:|---:|---:|---:|---:|---:|
| OpenEye và khối nối | 96 | 131.346.480 | 89.217 | 20 | 290,5 | 92 |
| Lõi mới, giới hạn 96 tích | 96 | 23.066.656 | 45.473 | 9 | 146 | 38 |
| Lõi mới, đủ 512 tích | 512 | 6.787.360 | 19.607 | 265 | 146 | 38 |

Dòng giữa tách riêng phần lợi của đường đi dữ liệu: cùng số phép nhân mỗi cycle mà bớt 82,44% cycle. Dòng cuối mới thêm bộ nhân.

**Mất.** 256 DSP cho dàn nhân. OpenEye ở đây chạy qua khối nối của dự án, và tổng riêng được chuyển sang URAM để vừa chip, nên con số gắn với đúng cấu hình này.

## 2. Chỉ chạy N lượt cho mỗi nhóm

**Trước.** Bốn kênh trong một nhóm được nhân lần lượt trong bốn lượt. Trọng số đã cắt vẫn chiếm một lượt để nhân với 0.

**Đổi.** Trang trọng số giữ N giá trị kèm số thứ tự kênh. Một bộ chọn trước bộ nhân dùng số thứ tự đó để lấy đúng activation. Lớp 3:4 chạy ba lượt, lớp 2:4 chạy hai lượt.

```
trước       | 8×a0 | 0×a1 | 0×a2 | 11×a3 |
sau, 2:4    | 8×a0 | 11×a3 | nhóm kế tiếp ... |
```

**Được.** Với MAC30, so ba cách chạy cùng một mạng:

| Cách chạy | Cycle |
|---|---:|
| Gửi cả số 0, chạy đủ bốn lượt | 5.321.531 |
| Gửi gói nén, vẫn chạy đủ bốn lượt | 5.054.436 |
| Gửi gói nén, chỉ chạy N lượt | 4.086.806 |

Gói nén bớt 267.095 cycle, bỏ lượt bớt thêm 967.630 cycle. Tổng cộng 23,20%. Phép so này đo trên một bản khác có cùng đường tính. Bản đó cho đúng cùng số cycle với bản trong kho ở cả ba mạng.

**Mất.** Mỗi đường nhân thêm bộ chọn kênh. Mỗi lớp thêm một trường N trong lệnh.

## 3. Nén trọng số không mất dữ liệu

**Trước.** Gói 3:4 cho 16 filter gồm 1 word ghi vị trí và 6 word trọng số. Gói 2:4 gồm 1 và 4 word.

**Đổi.** Phần lớn trọng số đủ nhỏ để viết bằng 6 bit. Khi cả nhóm đều vừa 6 bit thì ghép chúng lại:

- 3:4: mỗi nửa gói (8 filter) còn 2 word thay vì 3. Bit dư nằm trong word vị trí.
- 2:4: cả gói còn 4 word thay vì 5. Vị trí viết bằng số hệ 6, vì có đúng sáu cách chọn 2 trong 4.

Nhóm nào có số vượt 6 bit thì gửi dạng cũ. Mạch tự nhận ra dạng gói từ word đầu, nên giá trị trọng số không đổi một bit nào.

**Được.** Số word trọng số của 20 lớp sau stem: 1.458.688 khi chưa cắt, 1.012.457 với MAC30.

**Mất.** Thêm mạch mở gói. Độ dài mỗi lớp phụ thuộc giá trị trọng số, nên lệnh phải ghi địa chỉ bắt đầu của lớp.

## 4. Hậu xử lý hai giá trị mỗi cycle

**Trước.** Khi dàn nhân đã nhanh, hậu xử lý một giá trị mỗi cycle trở thành chỗ chậm.

**Đổi.** Dựng hai đường hậu xử lý. Để đủ dữ liệu cho cả hai, cổng thứ hai của URAM tổng riêng, vốn rảnh trong lúc này, được dùng để đọc giá trị kế bên. Bộ nhớ feature map cũng nhận hai giá trị mỗi lần ghi.

**Được.** 6.737.184 xuống 5.995.323 cycle.

**Mất.** 4 DSP cho đường thứ hai cùng thanh ghi và FIFO.

## 5. Stem tính hai filter một lượt

**Trước.** Stem quét cả ảnh một lần cho mỗi filter, 64 lần, mỗi lần 114 × 114 cycle. Trong lúc đó dàn nhân của các lớp sau ngồi không.

**Đổi.** Mượn dàn nhân đó để tính hai filter trên cùng cửa sổ ảnh. Còn 32 lần quét.

**Được.** 415.872 cycle, đúng bằng 32 × 114 × 114.

**Mất.** Bộ chọn trước dàn nhân để nó phục vụ được hai nơi.

## 6. Xếp đầy word khi nạp ảnh và trọng số stem

**Trước.** Mỗi word 64 bit chỉ chở một byte. Ảnh tốn 150.528 word, trọng số stem tốn 9.408 word.

**Đổi.** Mỗi word chở bảy byte liền nhau, vừa đúng một hàng của kernel 7 × 7. Còn 21.504 và 1.344 word.

**Được.** 137.088 cycle, đúng bằng số word bớt đi.

**Mất.** Phần mềm phải xếp lại ảnh trước khi gửi. Thời gian này chưa tính vào cycle.

## 7. Đọc cặp activation nằm chung một hàng

**Trước.** Một hàng URAM rộng 72 bit nhưng chỉ dùng 64 bit, nên nhiều cặp activation liền nhau rơi vào hai hàng và phải đọc hai lần.

**Đổi.** Dùng byte thứ chín để nhiều cặp hơn nằm trọn trong một hàng.

**Được.** 40.960 cycle. **Mất.** Phép tính địa chỉ phức tạp hơn.

## 8. Lấy trung bình cuối mạng khi dữ liệu đi qua

**Trước.** Mạch ghi xong bảng 7 × 7 × 512 rồi đọc lại để cộng, mất 80.384 cycle.

**Đổi.** Cộng dồn từng giá trị ngay khi nó ra khỏi hậu xử lý. Chỉ còn 512 cycle để ghi kết quả.

**Được.** 79.872 cycle. **Mất.** Một bộ cộng dồn, một bộ chia tuần tự và bộ đệm 512 byte.

## 9. Cất chương trình và hệ số gọn hơn

**Trước.** Bộ nhớ chương trình giữ đủ 2.454 lệnh, mỗi lệnh 1.024 bit. Hệ số giữ đủ 64 bit.

**Đổi.** Chỉ giữ 50 lệnh thật sự được đọc và các bit thật sự được dùng. Hệ số nhân giữ 31 bit, hệ số cộng giữ 38 bit. Testbench so mỗi lần đọc với bản đầy đủ.

**Được.** Toàn mạch từ 146 xuống 79 BRAM36.

**Mất.** Mạch gắn chặt với chương trình ResNet-18 này. Đổi mạng thì phải tạo lại bảng lệnh.

## Cộng lại

| Sau bước | Cycle, mạng chưa cắt | Bớt được |
|---|---:|---:|
| Lõi mới, 512 tích | 6.787.360 | |
| Ghi hai giá trị ở lớp 1 × 1 của layer2 | 6.737.184 | 50.176 |
| Hậu xử lý hai giá trị | 5.995.323 | 741.861 |
| Stem hai filter | 5.579.451 | 415.872 |
| Xếp đầy word | 5.442.363 | 137.088 |
| Đọc cặp activation | 5.401.403 | 40.960 |
| Trung bình khi đi qua | **5.321.531** | 79.872 |

Ba dòng *Stem*, *Xếp đầy word* và *Đọc cặp* lấy phần bớt đã đo rồi trừ dần. Các dòng còn lại là số đo của cả mạng. Trên bản cuối, cắt tỉa MAC30 đưa 5.321.531 xuống 4.086.806 cycle.

## Kiểm đúng sai thế nào

Testbench dừng ngay khi có một giá trị sai. Mỗi lượt chạy so 802.816 tổng của stem, 200.704 đầu ra sau max-pool, 3.219.264 tổng riêng, mọi giá trị ghi vào feature map và 1.000 điểm số cuối. Đáp án do `tools/r18.py` tính bằng số nguyên, không dùng lại kết quả của mạch. Bộ nén được kiểm riêng bằng một bộ giải nén viết độc lập trong `tests/`.
