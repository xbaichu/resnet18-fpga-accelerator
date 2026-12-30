# Chạy lại phép đo

## So sánh A và B

Dùng bản mã trước khi thêm HP1 để so sánh A và B. Dùng thư mục mới riêng cho từng cấu hình. Giữ cùng `axi.hpp`, `core.cpp`,
seed 5061, ảnh 0, P=32 và DEPTH=2304. Mặc định DDR_DEPTH=4.
Với RTL gốc và A, dùng dữ liệu gốc và đặt `ZYBO_LEGACY=1` để kiểm đúng
bố trí stem cũ. A thay DMA và truyền tham số RDEPTH qua zybo_core,
lần lượt đặt 1, 2 và 4 khi biên dịch. Đối chứng RTL gốc thêm DDR_DEPTH=1.
B dùng dữ liệu mới, bỏ biến ZYBO_LEGACY. Dùng thư mục build riêng khi đổi RTL.

```sh
bash zybo/sim/build.sh core 32 2304
for net in dense mac20 mac30
do
    for mode in fast fixed random
    do
        DDR_DEPTH=4 build/core-p32-d2304/test build/$net-0-p32 "$mode" 5061 none \
            +verilator+rand+reset+2 +verilator+seed+5061
    done
done
bash zybo/vivado/run.sh zybo_core xc7z010clg400-1 32 2304 10.000 synth
```

Chỉ cộng cột cycles của 21 lớp khi dòng cuối là PASS. Dòng DDR cho biết
số burst mở tối đa và số lần AR trùng RLAST. Cột rwait đếm hợp hai
khoảng chờ AR và R vì chúng có thể trùng nhau.

## Hai cổng HP

Trong log, SHARED ghi số word HP1, số nhịp cấp hai beat đọc và số lần
bị giới hạn chung. Kiểm thêm RRESP, RID, RLAST sớm và muộn ở từng cổng,
cùng ca giữ AR của một cổng suốt khi cổng kia báo lỗi. Dùng `sd.sh`
để kiểm các ca này qua ứng dụng C.

## Chuẩn bị

Chạy các lệnh trong thư mục làm việc trên PC. Cây mã cần có
`tools/r18.py` nguyên gốc và các thư mục con của `zybo`. Kết quả trung gian
nằm dưới `build/` trên PC. Không đưa dữ liệu huấn luyện, ảnh, tệp nhị phân
hoặc báo cáo Vivado vào kho mã nguồn.

```sh
cd ~/fpga-runs/zybo-20261229
export REF=$HOME/fpga-runs/thesis-20261225
export PY=$REF/env/bin/python
export OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 MKL_NUM_THREADS=1
export PYTHONDONTWRITEBYTECODE=1
ulimit -c 0
```

Các lệnh sau mô tả một lần dựng mới. Dùng thư mục làm việc trống khi muốn
giữ log cũ. Mỗi lần chạy Vivado dùng tối đa 4 luồng, tối đa hai lần song
song. Không chạy chồng bộ biên dịch với hai lần Vivado.

## 1. Đóng gói và so tham chiếu

```sh
"$PY" zybo/tools/verify.py data
```

Bên trong, lệnh tạo riêng một mạng, một ảnh và hai kích thước P có dạng

```sh
"$PY" zybo/tools/zybo.py "$REF/nets" "$REF/cases" build --net mac30 --image 0 --p 32 16
```

Đầu ra tại `build/<mạng>-0-p<P>/` gồm `ddr.bin`, `layers.json`, `ops.txt`,
`fc_coeff.bin`, đáp án `acc.bin`, `pre.bin`, `gold.bin`, `gap.bin`,
`logits.bin` và `summary.json`. Trong đó `acc.bin` có cả nhóm FC đệm,
`pre.bin` lưu toàn bộ byte sau lần làm tròn thứ nhất trước pool hoặc skip.
`gold.bin` chỉ chứa đúng các byte phải ghi vào DDR. Đối chứng hệ số
MAC20 nằm ở `build/control.json`.

## 2. Thử khối, lớp nhỏ rồi đến toàn mạng

```sh
"$PY" zybo/tools/verify.py blocks
"$PY" zybo/tools/verify.py small
"$PY" zybo/tools/verify.py full
```

Cấu hình 2.304 hàng chạy 40 lớp nhỏ cho mỗi P. Cấu hình 1.728 hàng chạy
39 lớp nhỏ và phải báo lỗi ở lớp cần 2.304 hàng. Các ca gồm N từ 1 đến 4,
K bằng 1, 3 và 7, hai stride, cạnh lẻ, ba kênh thật, F thiếu nhóm, skip,
pool và FC thô. Mô hình kiểm riêng địa chỉ và độ dài từng đoạn đọc, tính
liên tục của đầu ra, WLAST, số BRESP, dữ liệu giữ nguyên khi bị chặn, ngắt,
trạng thái lỗi, WSTRB và thứ tự AW/W. Test DMA quét đủ 512 vị trí word
trong trang 4 KiB với 13 độ dài, hai thứ tự nhận kênh ghi và 19 ca xả.
Thử RLAST sớm và muộn khi đang mở 1–3 burst, có và không có AR bị giữ,
lỗi RRESP, RID và dừng tại burst thứ hai, thứ ba cùng dừng khi AR bị giữ.

Toàn mạng chạy ba chế độ bộ nhớ, một ảnh mỗi mạng, với P = 16 và 32.
Bản 1.728 hàng chỉ chạy hai mạng cắt tỉa. Testbench đối chiếu tổng từng
điểm, byte trước phép cộng hay pool, toàn bộ đầu ra thực trong RAM, GAP,
1.000 tổng FC và 1.000 điểm sau affine. Kiểm âm sửa một byte trong bản sao
DDR của MAC30 ở từng lần độc lập. Với kiểm âm phải thấy dòng
`NEGATIVE_CAUGHT` kèm sai khác ở chính đầu ra DDR. Thất bại vận hành đơn thuần
không tính là bắt đúng lỗi.

Ảnh 3 được chạy riêng cho từng mạng, ví dụ MAC30:

```sh
"$PY" zybo/tools/zybo.py "$REF/nets" "$REF/cases" build --net mac30 --image 3 --p 32
build/core-p32-d2304/test build/mac30-3-p32 random 77 none \
    +verilator+rand+reset+2 +verilator+seed+77
```

Để chạy riêng một ca sau khi đã dựng, dùng đúng lệnh `cmd` trong mục
`simulations` của `KET_QUA.json`. Các số đếm trong báo cáo cộng theo lớp
thực chạy. Ở log cũ của ca nhỏ 1.728 hàng, dòng PASS ghi vị trí cuối tệp,
có tính cả đoạn đã bỏ qua cho lớp bị từ chối. Trình tổng hợp dùng các dòng
từng lớp, bản mã bàn giao cũng trừ phần bỏ qua ở dòng PASS.

## 3. Đo OOC

Tổng hợp thử tile độc lập được tiến hành ngay sau khi qua tham chiếu.

```sh
bash zybo/vivado/run.sh zybo_tile xc7z010clg400-1 32 1728 10.000 synth
```

Các lệnh sau dùng `synth_design -mode out_of_context` rồi `opt_design`,
`place_design`, `route_design`. Mỗi lần có báo cáo tài nguyên, phân cấp,
setup, hold, DRC, trạng thái đi dây và checkpoint tổng hợp, sau route.
Bản `zybo_ps_ooc` để đo đường đồng bộ gồm lõi, phần tử PS7, BUFG, hai
thanh ghi đồng bộ reset và thanh ghi trả ID của GP0. HP0 và HP1 nối thẳng vào AXI3.
Các trường SIZE hằng bằng 3, dùng hai bit thấp của cổng phần cứng PS7.
Không chèn bộ đổi giao thức trên đường HP. Cấu hình đo giả định GP0 truy
cập từng word, không giải mã vùng địa chỉ và không xử lý burst GP0. Cần
dùng kết nối điều khiển và giải mã địa chỉ đúng trong thiết kế board.

```sh
bash zybo/vivado/run.sh zybo_ps_ooc xc7z010clg400-1 32 2304
bash zybo/vivado/run.sh zybo_ps_ooc xc7z010clg400-1 16 2304
bash zybo/vivado/run.sh zybo_ps_ooc xc7z010clg400-1 32 1728
bash zybo/vivado/run.sh zybo_ps_ooc xc7z020clg400-1 32 2304
bash zybo/vivado/run.sh zybo_ps_ooc xc7z020clg400-1 32 1728
```

Clock 10 ns đặt ngay tại FCLKCLK[0] của PS7. Lõi và ba cổng AXI cùng
dùng clock qua BUFG. Báo cáo `*.from_ps.*` và `*.to_ps.*` kiểm riêng các
đường đi từ và đến PS. Dùng số tổng `route.util.rpt` khi tính ngân sách.
Số riêng của lõi trong `route.hier.rpt` được ghi ở khóa `zybo_core` trong JSON.
LUT được ghép khi đi dây nên không cộng thủ công số từng khối.

### Đối chứng khi để cổng hở

`zybo_core` tổng hợp riêng với đầu vào và đầu ra giả định trễ 1 ns, không
có đầu phát PS7. Vivado cảnh báo Route 35-198 do thiếu điểm kết cuối vật lý.
Ba bản trên 010 có WHS âm tại đầu vào. `paths.tcl` đọc lại checkpoint,
không thay ràng buộc, kiểm từng điểm cuối vi phạm. Mọi đường vi phạm đều
đi từ cổng vào. Đường thanh ghi nội bộ có WHS dương. Lần thử
`HD.PARTPIN_LOCS` ở P = 32, sâu 2.304 vẫn có 219 net báo lỗi và WHS âm.
Không dùng lần đó làm kết quả đạt. Khi nối PS7, Vivado tính cả clock
đầu phát và đầu nhận, có các chân thật của GP0, HP0 và HP1. Không đặt
false path hoặc multicycle để bỏ qua vi phạm.

Muốn tái tạo cả phần đối chứng trong JSON, chạy thêm các lệnh sau.

```sh
for cfg in "32 1728" "32 2304" "16 2304"
do
    set -- $cfg
    bash zybo/vivado/run.sh zybo_core xc7z010clg400-1 "$1" "$2"
    (
        cd "build/zybo_core-010-p$1-d$2-10.000"
        TMPDIR=$PWD/tmp ~/.local/bin/vivado -mode batch -nojournal -nolog -notrace \
            -source ../../zybo/vivado/paths.tcl >paths.log 2>&1
    )
done
bash zybo/vivado/ports.sh build/zybo_core-010-p32-d2304-10.000 build/ports-010-p32-d2304-io
"$PY" zybo/tools/results.py
```

`results.py` chỉ đọc log, kiểm tra số lớp, bộ đếm, mô hình và SHA-256 của
dữ liệu. Giá trị băm của log biên dịch, checkpoint và báo cáo có thể thay
đổi theo ngày giờ, đường dẫn và phiên bản công cụ.

## Đưa lên ZYBO rev. B

Giai đoạn 2 dùng `bash zybo/board/sd.sh` trên PC. Xem [cách dựng toàn hệ thống](HE_THONG.md)
và [cách chạy bằng thẻ](CHAY_TREN_BO.md). Các phép đo trong tài liệu giai đoạn 1
vẫn là kết quả mô phỏng và OOC.
