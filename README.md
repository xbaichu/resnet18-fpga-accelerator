# Lõi tăng tốc ResNet-18 INT8 với cắt tỉa N:4 hỗn hợp trên FPGA

Kho này chứa một bản thiết kế duy nhất: một lõi SystemVerilog chạy trọn mạng ResNet-18, từ ảnh 224 × 224 tới 1.000 điểm số ở đầu ra. Mỗi lần chạy một ảnh. Trọng số được cắt theo mẫu N:4, tức giữ N số trong mỗi nhóm 4 số, và N được phép khác nhau giữa các lớp.

## Kết quả

Chip đích `xczu7ev-ffvc1156-2-e`, Vivado 2025.2, clock 150 MHz. Số gốc nằm trong [results/ket_qua.json](results/ket_qua.json).

| Mạng | Cycle một ảnh | Thời gian ở 150 MHz | Top-1 INT8, 50.000 ảnh ImageNet |
|---|---:|---:|---:|
| Chưa cắt (4:4) | 5.321.531 | 35,477 ms | 69,250% |
| MAC20, giảm 20,00% phép nhân | 4.432.884 | 29,553 ms | 69,496% |
| MAC30, giảm 30,48% phép nhân | 4.086.806 | 27,245 ms | 69,254% |

| LUT | FF | DSP | BRAM36 | URAM | WNS | WHS | Công suất ước tính |
|---:|---:|---:|---:|---:|---:|---:|---:|
| 26.393 | 19.223 | 270 | 79 | 38 | +0,091 ns | +0,009 ns | 1,178 W |

- **Cycle** đo bằng mô phỏng RTL, từ word đầu tiên đi vào tới điểm số thứ 1.000 đi ra. Cổng vào 64 bit luôn có sẵn dữ liệu.
- **Tài nguyên và timing** lấy sau khi đi dây, lõi tách rời, chưa gắn với bo mạch.
- **Top-1** chấm bằng phần mềm số nguyên cho cùng phép tính, không phải chạy 50.000 ảnh trên RTL.

Mỗi tối ưu, lợi ích và cái giá của nó: [docs/TOI_UU.md](docs/TOI_UU.md).

## Trong kho có gì

| Thư mục | Nội dung |
|---|---|
| `rtl/` | 24 file nguồn và một file include. Khối trên cùng là `r18_dense_top` trong `r18_p256_link.sv` |
| `sim/` | Testbench, so từng giá trị trung gian với đáp án |
| `tools/r18.py` | Cắt và nén trọng số, tính đáp án, biên dịch, mô phỏng |
| `tests/` | Kiểm bộ nén bằng một bộ giải nén viết riêng |
| `vivado/` | Ràng buộc clock và script tổng hợp, đi dây |
| `results/` | Số liệu đã đo |

## Chạy lại

Cần Python 3.10 trở lên với `numpy` và `pytest`, cùng Verilator 5.052.

```bash
python -m pytest tests
python tools/r18.py build build
python tools/r18.py vectors data/dense 3223333223333 data/thu
python tools/r18.py simulate build data/thu
```

`data/dense` là mạng INT8 chưa cắt và một ảnh, gồm sáu file `program`, `weights`, `stem-weights`, `stem-coefficients`, `coefficients`, `initial-memory` có đuôi `.hex`. Trọng số không được đưa vào kho.

Lệnh cuối phải báo khớp mọi giá trị và 4.160.130 cycle. Thay mã bằng mười ba số 4 để chạy mạng chưa cắt, 5.321.531 cycle.

Mỗi chữ số trong `3223333223333` là N của một lớp chập 3 × 3 stride 1, theo thứ tự trong mạng. Công cụ cắt theo độ lớn và không huấn luyện lại, nên bước này chỉ kiểm mạch và đếm cycle. Mạch chạy được 2:4 ở layer1 và layer3, chạy được 3:4 và 4:4 ở cả 13 lớp.

Đi dây lại, từ một thư mục trống:

```bash
vivado -mode batch -source <kho>/vivado/run.tcl
```

## Giới hạn

- Chưa chạy trên bo mạch. Chưa có bộ điều khiển DDR, DMA hay phần mềm trên ARM, nên thời gian ở trên chưa gồm các phần đó.
- Công suất do Vivado ước tính với hệ số chuyển mạch mặc định 12,5%, không phải số đo.
- Chương trình trong mạch viết riêng cho ResNet-18 với ảnh 224 × 224.
- Hai mạng MAC20 và MAC30 đã huấn luyện được đo ngày 18/12/2026. Công cụ trong kho không tạo lại đúng hai mạng này vì chúng còn cắt thêm vài lớp ngoài 13 lớp trên.
- Lượt đi dây dùng danh sách 84 file nguồn. Kho này bỏ 60 file mà khối trên cùng không dùng tới và chưa đi dây lại sau khi bỏ.

## Nguồn gốc và giấy phép

Dự án phát triển từ [OpenEye](https://github.com/Learning-Chips-Lab/OpenEye), nhưng lõi tính đã được viết lại. File `rtl/af_cluster.v` là của OpenEye, đã sửa ba dòng (cú pháp chọn bit và phép thử dấu), theo giấy phép [SHL-2.1](licenses/OpenEye-SHL-2.1.txt). Cách chọn N khác nhau giữa các lớp dựa trên bài báo *DominoSearch: Find layer-wise fine-grained N:M sparse schemes from dense neural networks* (Sun và cộng sự, NeurIPS 2021).
