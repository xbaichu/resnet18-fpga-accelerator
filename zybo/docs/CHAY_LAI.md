# Chạy lại bản khóa

## Mã và dữ liệu

Bản đo dùng `6cd0d06d`. Giải nén trong thư mục trống, giữ nguyên RTL,
testbench, ứng dụng C và mã tạo ảnh DDR. Dùng Python với NumPy, Pillow,
GCC, Verilator 5.054 và Vivado 2025.2. Các biến NETS và CASES trỏ đến
ba tệp tham số và các thư mục `<mạng>-<ảnh>` có luồng lệnh và đáp án mẫu.
Ảnh là mười dòng đầu của phần validation-00000-of-00014. Không lưu ảnh
trong kho.

```sh
git archive 6cd0d06d zybo tools/r18.py | tar -x -C "$WORK"
cp zybo/tools/observe.py zybo/tools/saif.py zybo/vivado/power.tcl "$WORK/"
cd "$WORK"
export PYTHONDONTWRITEBYTECODE=1 OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1
find zybo tools -type f | sort | xargs sha256sum >locked.sha
mkdir -p build
for n in dense mac20 mac30
do
    for i in {0..9}
    do
        python3 zybo/tools/zybo.py "$NETS" "$CASES" build --net "$n" --image "$i" --p 32
    done
done
bash zybo/sim/build.sh core 32 2304
for n in dense mac20 mac30
do
    for i in {0..9}
    do
        build/core-p32-d2304/test "build/$n-$i-p32" random 5061 none \
            +verilator+rand+reset+2 +verilator+seed+5061
    done
done
```

Kiểm dòng PASS, số phần tử đã so, tất cả cờ same_as_sample và SHA-256
từng tệp dữ liệu. Kiểm riêng cả năm chỉ số đầu bằng cách sắp xếp 1.000
điểm int64 trong logits.bin giảm dần, ưu tiên chỉ số nhỏ khi hòa.

## Đếm nhịp và lấy mẫu

Chỉ thay bản sao C++ trong build. Đối chiếu đầu ra khi bỏ dòng COST
và SAMPLES với lượt không gắn bộ đếm. Giữ DDR_DEPTH mặc định bằng 4.
Dùng Bash, chạy từ cùng thư mục.

```sh
python3 observe.py
sed 's!$PWD/zybo/sim/$target.cpp!$PWD/build/observed.cpp!;s!-march=native!-march=native -I$PWD/zybo/sim!;s!dir=build/.*!dir=build/profile!' \
    zybo/sim/build.sh >build/profile.sh
bash build/profile.sh core 32 2304
sed 's!dir=build/profile!dir=build/saif!;s/verilator --cc/verilator --trace-saif --trace-max-array 32 --cc/' \
    build/profile.sh >build/trace.sh
bash build/trace.sh core 32 2304
for n in dense mac20 mac30
do
    for mode in fast fixed random
    do
        build/profile/test "build/$n-0-p32" "$mode" 5061 none \
            +verilator+rand+reset+2 +verilator+seed+5061 >"build/$n-$mode.log"
    done
    SAIF="build/$n.saif" build/saif/test "build/$n-0-p32" random 5061 none \
        +verilator+rand+reset+2 +verilator+seed+5061
done
```

COST ghi tên lớp, năm nhóm nhịp theo [thứ tự ưu tiên](THIET_KE.md)
và số lần hai cổng cùng nạp trọng số. Cột cuối chỉ để kiểm tra.
Tổng năm nhóm bằng cycles. Kiểm fast và fixed bằng mô hình từng lớp
trừ số lần nạp đôi.

## Phép thử bổ sung

Trong thư mục dựng riêng, dùng `zybo/tools/verify.py` với các bước
`data`, `blocks`, `small`, `full` theo thứ tự. Cần cấu hình đường dẫn
REF của bộ mẫu trong môi trường chạy. Để chạy từng ca với số luồng
giới hạn, dùng `build`, `cases`, `mutants` và `simulate` trong script.
Đã kiểm product, post, dma, pool ở hai P, tile ở ba cấu hình, các lớp
nhỏ ở fast, fixed, random có lỗi và stress, đổi byte weight, index, skip.
Đối chứng hệ số MAC20 bằng `control.py`. Thử thêm MAC30 random với
DDR_DEPTH=8 và kiểm đóng gói ảnh theo từng điểm RGB.

## Hệ thống và bảng

Dựng theo [hướng dẫn PS7](HE_THONG.md). Kiểm SHA mã trước và sau,
đối chiếu bitstream, báo cáo route, bản đồ địa chỉ, kết quả mô phỏng
C cùng RTL và bản sao FAT32. Không chạy thêm Vivado trong lúc đi dây.

Chạy các lệnh sau khi `system_wrapper_routed.dcp` đã được tạo. Script
giữ nguyên T0, T1 và TC, bỏ bản sao cổng ngoài TOP, đặt cây zybo_core
dưới `system_i/cnn/inst/core` và nối tên các khối generate bằng dấu chấm
theo phân cấp Vivado. Mỗi lần mở lại checkpoint để gán SAIF độc lập.

```sh
python3 saif.py
for n in dense mac20 mac30
do
    vivado -mode batch -source power.tcl -tclargs "$n"
done
sha256sum -c locked.sha
```

## Vẽ lại hình trong báo cáo

`zybo/tools/zybo_waveforms.py` vẽ bốn hình sóng từ tệp VCD. Ba script `elaborate_zybo.tcl`,
`export_checkpoint.tcl` và `physical_nets.tcl` xuất dữ liệu từ Vivado cho `zybo_diagrams.py`
và `zybo_maps.py`. `render_zybo.sh` đổi các tệp TikZ thành PDF.

## Sinh lại tài liệu

Tại gốc kho có thư mục tài liệu hiện tại, dùng Python 3.11 trở lên.
Chỉ [zybo/docs/KET_QUA.json](KET_QUA.json) cấp dữ liệu cho các bảng. SHA trong trường
`source_sha256` nhận dạng tệp trong archive, gồm cả tài liệu tại thời
điểm khóa. Các script quan sát và tạo bảng được ghi riêng.

```sh
python3 zybo/tools/tables.py
python3 zybo/tools/tables.py --check
```
