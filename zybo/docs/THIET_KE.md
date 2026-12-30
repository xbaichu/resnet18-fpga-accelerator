# Lõi ResNet-18 INT8 cho ZYBO rev. B

Đích chính là `xc7z010clg400-1`. Lõi nhận một bộ mô tả mỗi lần chạy.
`zybo_core` mặc định `P=32, DEPTH=1728` cho MAC20 và MAC30. Khi dựng bản
chung cho cả ba mạng, đặt rõ `DEPTH=2304`. Khi đổi P phải tạo lại cả dữ liệu
DDR và bộ mô tả. P được hỗ trợ là 16 và 32.

## Nguồn dữ liệu

* Trọng số lấy từ `dense_parameters.npz`, `mac20_parameters.npz` và
  `mac30_fixture.npz`, đúng ba mạng đã chấm Top-1. N của một lớp là số
  phần tử khác 0 lớn nhất trong các bộ bốn kênh liên tiếp tại cùng vị trí kernel
  của từng filter. Với nhóm thiếu phần tử, chọn thêm phần tử có giá trị 0 để đủ N.
  Không xếp hạng theo độ lớn. Mỗi mạng được kiểm vòng đủ 11.678.912 phần tử,
  kể cả phần tử 0. Bộ giải nén cũng kiểm phần đệm và thứ tự chỉ số.
* Ảnh số 0 và các lệnh gốc lấy từ `cases/<mạng>-0/wire.hex`. Chiều ảnh
  giữ nguyên như `r18.expected`. Với dense, hệ số trong NPZ trùng
  với luồng. MAC20 và MAC30 dùng hệ số của luồng như cách tạo đáp án mẫu. Có
  125 hệ số stem và 10.488 hệ số còn lại khác NPZ của MAC20. Chọn `--mac20-coeff npz`
  nếu cần kiểm độc lập bộ hệ số đó.
* Hàm `r18.expected` chạy riêng để đối chứng tất cả sự kiện, địa chỉ và giá trị
  trong `full.hex`, tổng stem, kết quả pool và 1.000 điểm FC. Cả ba mạng
  còn so SHA-256 của năm tệp, kể cả `psum.hex`, với dữ liệu mẫu.
  Không dùng hàm cắt tỉa khi đọc hoặc đóng gói.

## Thứ tự và lưu trữ

Các địa chỉ là byte, thứ tự little-endian. `ddr.bin` bắt đầu ở `0x10000000`.
Đây là địa chỉ thử trong miền 512 MiB. ARM phải dành riêng vùng bộ nhớ trước
khi chép dữ liệu, hoặc dịch đồng nhất các địa chỉ khác 0 trong bộ mô tả.
`layers.json` có cả tên nguồn chính và nhánh tắt. `ops.txt` có mỗi dòng gồm
tên lớp, 14 word thanh ghi theo thứ tự tăng địa chỉ và số byte đầu ra.
Chỉ `ddr.bin`, hệ số FC và bộ mô tả là dữ liệu chạy. Các tệp đáp án tách riêng.

* Feature map INT8 xếp theo `[nhóm P][hàng][cột][P]`, đệm phần còn thiếu
  trong nhóm bằng 0. Riêng đầu vào stem (C=3, K=7, W=224, bước 2, N=3)
  dùng word 64 bit gồm RGB0 của cột chẵn rồi RGB0 của cột lẻ, mỗi hàng
  112 word. Ảnh dài 200.704 byte thay cho 1.605.632 byte ở P=32.
* Với tâm x chẵn, bốn word bắt đầu ở x−4, x−2, x, x+2. Cặp trọng số
  tương ứng là (0,w−3), (w−2,w−1), (w0,w1), (w2,w3). Do đó mỗi cột
  của cửa sổ đóng góp đúng một lần. Tâm 0 dùng các word −2, −1, 0, 1,
  tâm 222 dùng 109, 110, 111, 112. Word ngoài 0..111 và hàng ngoài
  0..223 đều trả 0 cho cả hai nửa. Điểm kế tiếp dịch một word.
  Gói trọng số xếp hết từng nhóm P filter, trong nhóm lần lượt theo
  hàng kernel, cặp cột và kênh RGB. Hai nửa dùng cùng chỉ số kênh.
* Bộ đệm vòng có 2.048 word 64 bit, hai cổng đọc. Ngoài stem, mỗi hàng dùng
  `W × ceil(C/8)` word. Đầu mỗi nhóm filter, đọc lại các hàng cần thiết.
  Ngoài stem, nạp lần lượt `ceil(C/P)` đoạn dài `W × P` byte.
  Địa chỉ trong vòng là `slot + cột × ceil(C/8) + nhóm_8`. Bộ điều khiển
  giữ riêng vị trí đầu cửa sổ và vị trí ghi. Lớp 1×1 bước 2 bỏ qua hàng không dùng.
  Hàng và cột ngoài ảnh có giá trị 0.
* Thứ tự tính là nhóm P filter, hàng, cặp điểm cùng hàng, hàng và cột kernel,
  nhóm 8 kênh, lượt r. Cặp cuối hàng lẻ chỉ xuất điểm thứ nhất. Mỗi filter dùng
  hai DSP cho hai nhóm bốn kênh. Các bộ cộng LUT giữ hai tổng trên thanh ghi
  cho đến lượt cuối. Một thanh ghi dịch giữ cặp đã hoàn tất trong khi tính
  cặp tiếp theo. Không có bộ nhớ tổng riêng.
* Ngoài stem, mỗi nhóm chứa `K² × ceil(C/8) × N` hàng trọng số. Trong hàng, byte
  `2f+g` là trọng số của filter f và nhóm g. Với N < 4, sau 2P byte giá trị
  có P/2 byte chỉ số, bắt đầu từ bit thấp, mỗi chỉ số 2 bit cùng thứ tự.
  Với N = 4, chỉ số bằng r, không gửi qua DDR. Trong chip lưu một hàng
  `20P` bit. Phần 2.048 hàng đầu dùng BRAM36 sâu 2.048, rộng 18 bit.
  Khi cần 2.304 hàng, phần 256 hàng cuối dùng cổng rộng 72 bit. Ở P = 32
  hai phần dùng lần lượt 36 và 9 BRAM36. Bộ điều khiển từ chối mô tả vượt DEPTH.
* Nhánh chiếu 1×1 thực hiện trước conv2 của cùng khối. FIFO skip nhận một hàng
  theo đúng thứ tự phát, tối đa 4.096 byte. Mỗi lượt xuất một giá trị. Lớp
  cuối khối làm tròn riêng kết quả conv2, cộng nhánh tắt rồi làm tròn và ReLU.
  Các giá trị trước và sau phép cộng đều được kiểm.
* Max-pool lấy cửa sổ 3×3, stride 2, đệm 0 sau ReLU. Chỉ cần hai điểm trước
  trên hàng và hai hàng cực đại theo chiều ngang. Cạnh vào pool chẵn, tối đa
  128. GAP và affine FC chạy trên ARM. FC xuất đúng F tổng có dấu 32 bit,
  không ghi phần đệm. Lõi hỗ trợ số điểm FC chẵn, mạng sử dụng 1.000.

## Chứng minh số học

Miền activation của `r18.py` là [−127,127]. Với x, y thuộc miền đó,
`A = x + y × 2^17` có trị tuyệt đối tối đa 16.646.271, vừa số có dấu
25 bit. Khi x âm, 17 bit thấp lưu x modulo 2^17 và phần cao lưu y − 1.
Giá trị nhỏ nhất của phần cao là −128. Trọng số INT8 mở rộng dấu sang cổng
18 bit. Tích `A × w` vừa số có dấu 33 bit, kể cả w = −128.

Gọi tích ghép là t. Vì |xw| ≤ 16.256, 16 bit thấp của t cho đúng xw có
dấu. Dịch phải số học 17 bit cho yw − 1 khi xw âm, còn lại cho yw.
Cộng lại bit 16 của t để thu yw. Cộng hai nhóm trên 17 bit có dấu.
Test riêng duyệt 255 × 255 × 256 bộ ba. Giá trị activation −128 nằm ngoài
miền đã chứng minh và bị trình tạo dữ liệu từ chối.

Với một filter, trị tuyệt đối của mọi tổng bộ phận bị chặn bởi
`127 × Σ|w|`. Tính trên toàn bộ trọng số từng filter cho giới hạn lớn nhất
4.652.518 ở dense và 4.261.612 ở cả MAC20 và MAC30. Cả ba đều dưới 8.388.607.
Đây là chứng minh theo trọng số đã cho, áp dụng cho mọi ảnh hợp lệ. Một mạng
mới phải qua kiểm tra này trước khi chạy 24 bit.

M và B nằm trong cùng một word, lần lượt 24 bit thấp và 40 bit cao, có dấu.
Tích 24 × 24 và tổng với B vừa 48 bit. Hệ số a, b của khối là số có dấu
26 bit, hai tích 8 × 26 cộng trên 35 bit. Mỗi lần `requant` lấy q bằng
chia sàn cho 2^24, cộng 1 nếu phần dư lớn hơn nửa đơn vị hoặc đúng nửa và q lẻ.
Chặn vào [−127,127] hay [0,127]. Cả hai lần dùng cùng quy tắc, kể cả khi q âm.
Hệ số nhánh cố định trong suốt lớp. Testbench tính GAP bằng
`(sum + 24) / 49` trên giá trị sau ReLU, dùng int64 cho điểm FC, chọn chỉ số
nhỏ nhất khi bằng điểm.

## Thanh ghi AXI4-Lite

Độ rộng 32 bit, địa chỉ tính từ base của IP, địa chỉ ghi phải chia hết cho 4.
AW và W được nhận độc lập, có WSTRB. Trong lõi chỉ đọc được 0x00 và 0x3c.
Khi tích hợp PS7, [lớp bọc](HE_THONG.md) thêm thanh ghi chỉ đọc 0x40
đếm chu kỳ bận. Địa chỉ gốc trên GP0 là 0x43C00000.
Ghi khi đang chạy, địa chỉ lệch hoặc không hợp lệ trả SLVERR.

| Offset | Trường | Ý nghĩa |
|---|---|---|
| 0x00 | điều khiển | Ghi 1 khởi động, ghi 2 xóa done và lỗi. Đọc bit 0 busy, bit 1 done/IRQ, bit 2 error |
| 0x04 | input | Địa chỉ feature map đầu vào |
| 0x08 | weights | Địa chỉ trọng số nhóm đầu |
| 0x0c | coeff | Địa chỉ các cặp M,B, đệm theo P. FC dùng 0 |
| 0x10 | skip | Địa chỉ nhánh tắt, 0 nếu bỏ qua |
| 0x14 | output | Địa chỉ kết quả |
| 0x18 | C | Số kênh đầu vào, 1 đến 512 |
| 0x1c | F | Số filter, 1 đến 1.024 |
| 0x20 | W | Cạnh đầu vào, 1 đến 224 |
| 0x24 | K | 1, 3 hoặc 7 |
| 0x28 | stride | 1 hoặc 2 |
| 0x2c | N | 1 đến 4 |
| 0x30 | flags | Bit 0 ReLU, bit 1 cộng skip, bit 2 pool, bit 3 tổng FC thô |
| 0x34, 0x38 | a, b | Hệ số nhánh theo lớp |
| 0x3c | cấu hình | 16 bit cao DEPTH, 16 bit thấp P |

Hai cổng AXI3 master 64 bit nối HP0 và HP1, không chuyển đổi giao thức trên đường
dữ liệu. ID 6 bit bằng 0, INCR, tối đa 16 beat, không vượt 4 KiB, mọi địa chỉ
DDR chia hết cho 8. Chiều ghi mở một burst. Chiều đọc dùng RDEPTH
bằng 1, 2 hoặc 4 (mặc định 4), FIFO giữ độ dài theo thứ tự AR. Khi AR và
RLAST bắt tay cùng nhịp, số burst đang chờ giữ nguyên. [UG585](https://docs.amd.com/r/en-US/ug585-zynq-7000-SoC-TRM/Register-AFI_RDCHAN_ISSUINGCAP-Details)
cho phép đặt giới hạn phát lệnh đọc từ HP tới liên kết PS từ 1 đến 8.
[XAPP792, tr. 6](https://docs.amd.com/api/khub/documents/ASiLExM7IeFBcSm9PQJ9bw/content#page=6)
nêu khả năng nhận 8 yêu cầu đọc trên mỗi HP. Luôn đợi ARREADY. FIFO ghi 64
word có ngưỡng dừng để nhận nốt dữ liệu trong đường ống. Slave có thể nhận
W trước AW. Khi gặp lỗi RRESP, BRESP, sai ID hoặc RLAST, dừng cấp yêu cầu mới,
giữ AR đã phát tới khi nhận và xả đến một RLAST cho từng AR, không
chuyển dữ liệu lỗi hoặc dữ liệu xả cho lõi tính. Chỉ kiểm R khi bắt tay.
Nếu mất RLAST hoặc mất phản hồi, phần mềm dừng khi quá hạn. Phải đặt
lại hệ thống trước khi dùng lại DMA nếu mất ranh giới burst. Đầu ra của lớp bị lỗi
không được sử dụng. IRQ mức cao giữ tới khi ARM xác nhận hoặc khởi động lớp mới.

HP0 đọc ceil(D/2) hàng trọng số đầu của mỗi nhóm, HP1 đọc phần còn lại.
Mỗi cổng có DMA, hàng đợi burst và thanh ghi ghép hàng riêng. Hai cổng
dùng chung một cổng ghi BRAM. Nếu hai hàng hoàn tất cùng nhịp, ghi HP0
trước. Giữ word đầu của HP1 vì word này có thể bị beat sau thay thế.
Mỗi hàng gồm ít nhất bốn beat nên nhịp kế chắc chắn ghi được hàng HP1.
Chờ cả hai xong trước khi đổi loại dữ liệu. Lỗi ở một cổng buộc cả hai
xả, giữ AR đang bị chặn và chỉ báo lỗi khi cả hai đã rảnh.

## Chu kỳ

Gọi O là cạnh ra sau chập, D là độ sâu theo số hàng trọng số. Mỗi cặp
phát đúng D lượt. Số nhịp nhân một lớp là

```
D = K × K × ceil(C/8) × N  (ngoài stem)
MAC = ceil(F/P) × O × ceil(O/2) × D
```

Chỉ đếm nhịp có tín hiệu phát việc. Nếu D nhỏ hơn 2P, các cặp đủ hai điểm
phải cách nhau ít nhất 2P nhịp để khối ra kịp chuyển từng giá trị. Ở P = 32,
lớp chiếu của khối 2 dùng D = 32. Phần chênh 32 nhịp mỗi cặp cho
4 × 28 × 14 cặp bằng 50.176 nhịp. Lớp chiếu của khối 3 trong MAC20 và
MAC30 dùng D = 48, thêm 16 × 8 × 14 × 7 = 12.544 nhịp. Cộng phần chênh
này vào nhịp nhân sau stem cho đúng hai dự báo 13.763.584 và 9.588.224.
Trên P = 16, mọi lớp trong ba mạng có D đủ lớn. Cặp cuối hàng được xả trước
khi thay hàng. Thời gian xả và chờ DMA còn phải tính riêng.

Stem có D = 7 × 4 × 3 = 84 thay cho 147. Hai nhóm filter ở P = 32
cho 2 × 112 × 56 × 84 = 1.053.696 nhịp thay cho 1.843.968. Nhóm cuối
FC được đệm tới 1.024 filter ở P = 32 hoặc 1.008 ở P = 16, nên nạp thêm
1.536 hoặc 512 word so với lưu tròn 1.000 filter. Số word tính trong tổng
bao gồm 1.680 word của stem thay cho 2.940. Mỗi word tải thành công là một nhịp truyền
trên HP 64 bit, thời gian chờ word được đếm riêng.

`timing()` trong `zybo.py` đếm cả số lần chia burst, số hàng cần nạp,
các nhịp chuẩn bị và kết thúc DMA, xả từng hàng, burst cuối, theo đúng máy
trạng thái. Hàm này áp dụng cho hình dạng của 21 lớp thực tế. Trừ số nhịp hai cổng cùng nhận word trọng số
khỏi tổng tuần tự trước khi so với RTL ở hai chế độ `fast` và `fixed`. Chế độ ngẫu nhiên dùng
số đo Verilator. Khoảng đo từ busy đến khi hạ busy, gồm cả đợi B cuối.
Không tính thời gian ARM lập trình thanh ghi, xử lý ngắt, GAP và điểm số.

Mô hình nhận tối đa `DDR_DEPTH` burst (1, 2, 4 hoặc 8, mặc định 4).
AR bắt tay ở t, trễ d nhịp trống thì R sớm nhất ở t+1+d. Từng burst
tính trễ độc lập, chỉ đầu hàng được trả, tối đa một beat mỗi nhịp trên mỗi cổng.
Hai cổng dùng chung một ảnh. Giả định tổng tối đa hai word 64 bit mỗi
nhịp kể cả ghi. Sau khi cấp hai word đọc, nhịp sau chỉ cấp tối đa một.
Nếu tranh chấp thì đổi bên ưu tiên. Ở 125 MHz, trần đọc dài hạn là
1,5 GB/s. Đây là giả định để so sánh, chưa hiệu chuẩn theo DDR trên bo.

* `fast` nhận địa chỉ và dữ liệu ngay khi hợp lệ, không chèn nhịp chờ.
  Vẫn có nhịp bắt tay, giới hạn burst, điều khiển và truyền dữ liệu.
* `fixed` chèn 8 nhịp trống sau AR trước R đầu và 4 nhịp trống sau khi nhận
  đủ AW, WLAST trước B. Không chặn địa chỉ hoặc W. Đọc vẫn chịu giới hạn chung.
* `random` dùng mt19937, seed 5061 cho HP0 và 5062 cho HP1. Mỗi burst chèn 0 đến 15 nhịp trước R và
  0 đến 7 nhịp trước B, chọn đều. Mỗi nhịp đủ điều kiện, xác suất cho qua
  AR, AW, W và phát beat R mới là 3/4 cho từng kênh. Giữ R, B tới bắt tay.
* `stress` thêm khoảng chặn W kéo dài 2.700 nhịp trong mỗi 3.200 nhịp.
  Dùng cho ca nhỏ để ép FIFO đầy tới ngưỡng dừng.

Trường `memory_extra` trong JSON là hiệu hai lần đo của cùng lớp mạng với
chế độ đang xét và `fast`. Nhờ vậy không tính hai lần phần ghi chồng lên
nhân. Hai beat trọng số cùng nhịp chỉ chiếm một nhịp.
`other` gồm các nhịp còn lại trong `fast` sau khi trừ MAC, stem và các beat
trọng số, trong đó có nạp ảnh, hệ số, skip, điều khiển và xả dữ liệu.
Các độ trễ giả định này không đo hiệu năng DDR3 trên bo.

## Nạp trước hàng

Gọi L là số word một hàng, S là số hàng thay sau mỗi bước dọc (S = 1
với K = 1). Khi N ≥ 2 và (K + S) × L ≤ 2.048, cấp K + S ô vòng.
Tại RUN, K ô bắt đầu từ oldest chứa cửa sổ hiện tại. Con trỏ ghi cursor
đứng ngay sau K ô này. Chỉ tiến S lần, kể cả hàng đệm, nên không gặp ô
đang dùng. Sau khi xả xong hàng ra và FIFO nạp rỗng, dịch đầu cửa sổ S ô.
Khi đó cursor lại cách đầu mới K ô theo modulo K + S. Hàng ngoài ảnh
không cần ghi. Kiểm tọa độ trước khi dùng dữ liệu.

Lượt 0 đọc x và y. Các lượt 1 đến N−1 giữ đầu ra RAM, cổng x ghi được
một word mỗi nhịp. Khi mảng ngừng hẳn, ghi nốt dữ liệu còn lại. FIFO
8 phần tử trong LUT giữ địa chỉ và word. Hạ RREADY khi có 6 phần tử
để chừa chỗ cho beat đã chốt. Không tăng số BRAM. Khi lỗi, xóa FIFO
và mở lại cổng nhận để xả. Không nạp trước nhánh tắt.

Stem dùng 9 × 112 = 1.008 word. Lớp 3×3 bước 1 dùng 4 × 448 = 1.792.
Lớp 3×3 bước 2 cần 5 × 448 = 2.240 nên vẫn dùng 3 ô và nạp tuần tự.
Với lớp chiếu, `exposure()` tính riêng phần chờ nạp sau khi mảng xong.

## Định thời tại 125 MHz

Mỗi filter có hai thanh ghi riêng lấy từ tầng 6 của tín hiệu cho phép và
bắt đầu. Chúng thay tầng 7 trên đường cộng. Giữ cả 32 cặp sau tổng hợp.
Chốt dữ liệu và tín hiệu beat hợp lệ ngay sau DMA để cắt đường từ phản hồi
HP0 tới kho trọng số. Beat cuối được ghi cùng cạnh xử lý rd_done. Bộ điều
khiển không thêm trạng thái chờ. Chín lượt toàn mạng giữ nguyên số nhịp.
