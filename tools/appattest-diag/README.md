# S9 Check 1.4 trên HakiOS 16.5

Ứng dụng độc lập cho Galaxy S9, bản 1.3 (build 4). P1 và P2 tiếp tục kiểm tra
App Attest, DeviceCheck và nhật ký ứng dụng. P3–P6 bổ sung iCloud và phép thử
Keychain cục bộ. P7 kiểm tra ghi và đọc lại một mục thử trong container riêng
được cấp quyền. P8 xuất JSONL ngay trên máy hoặc gộp log trên máy tính. P9 giữ
lịch sử cục bộ. P10 so sánh hai lần kiểm tra trên máy hoặc từ hai báo cáo JSONL.
S9 Check không yêu cầu mật khẩu hay tự đăng nhập. Giữ nguyên kernel, boot-args và installer.

## Chạy trên máy

1. Dùng gói `build/S9Check-v1.3.ipa` của công cụ này. Nếu bản HakiOS hiện tại đã có
   trình cài IPA, chuyển gói lên máy và cài theo [hướng dẫn của dự án](../../docs/IPA.md).
   Gói dành cho HakiOS, không có hồ sơ cấp phép của Apple. Không cần flash lại.
2. Mở **S9 Check**. Sáu phép kiểm tra chạy song song, mỗi phép đợi tối đa 6 giây.
   Sau đó ứng dụng đợi tối đa 4 giây để đọc lỗi từ lúc bắt đầu lần kiểm tra.
3. Nếu có nút **Thử đồng bộ CloudKit**, nhấn và xác nhận khi muốn thử P7.
   Bản HakiOS độc lập không có quyền CloudKit sẽ hiển thị lý do bỏ qua thay cho nút.
4. Nhấn **Xuất JSONL** để lưu tệp hoặc sao chép JSONL. Nút **Sao chép**
   vẫn xuất định dạng văn bản của bản trước.
5. Chọn **Lịch sử và so sánh** để xem các lần đã lưu trên S9.
   Chọn **Kiểm tra lại** ở màn hình chính để thực hiện một lần mới. Nếu một lời gọi bị treo,
   đóng hẳn ứng dụng và mở lại để tránh chồng thêm các lời gọi chưa trả về.

| Kết quả | Cách hiểu |
| --- | --- |
| `supported` hoặc `unsupported` | Giá trị hệ thống báo cho từng API. Hai API có thể khác nhau. |
| `missing` | Không có lớp, đối tượng hoặc thuộc tính cần đọc. |
| `exception` hoặc `timeout` | Chưa lấy được kết quả. |
| `log=ok` | Đã đọc được nhật ký ứng dụng. Không có lỗi được ghi vẫn chưa chứng minh đã xác thực. |
| `log=partial` | Đã chạm giới hạn 2.048 mục, 32 lỗi hoặc không thể đọc hết. |
| `log=unavailable` hoặc `log=timeout` | Thiếu quyền, thiếu API, dịch vụ chưa sẵn sàng hoặc quá hạn. Kiểm tra thêm log ngoài. |

`DCAppAttestService` và `DCDevice` chỉ báo khả năng sử dụng. Hai thuộc tính này
không trả về `NSError`. P2 chỉ ghi nhận lỗi thực sự xuất hiện trong log.
`OSLogStore` chỉ đọc tiến trình của S9 Check. Log hệ thống có thể bị ẩn, bị
trễ hoặc không được chuyển qua USB. Kết quả không xác nhận Apple đã chứng thực
thiết bị hay máy chủ sẽ chấp nhận yêu cầu.

## Ý nghĩa các phép kiểm tra mới

| Phần | Kết quả |
| --- | --- |
| P3 · CloudKit | `present` khi có lớp CKContainer cùng các phương thức cần dùng. `missing` khi không có lớp, `incomplete` khi thiếu phương thức. |
| P4 · Tài khoản | Bản IPA độc lập không có container được Apple cấp nên trả `not_configured` nếu API có mặt. Chỉ kết quả `no_account` từ CloudKit mới được hiểu là chưa đăng nhập. |
| P4 · iCloud Drive | `detected` nếu FileManager báo có danh tính iCloud Drive cho ứng dụng, `indeterminate` nếu chưa xác định. Ứng dụng chỉ ghi nhận có hoặc không có tín hiệu, không lưu mã định danh. |
| P5 · Nhật ký | Đọc lỗi CloudKit trong tiến trình hiện tại cùng đợt với DeviceCheck. Log USB là nguồn độc lập về trạng thái các dịch vụ. |
| P6 · Keychain | `passed` đòi hỏi ghi, đọc đúng dữ liệu thử, xóa và kiểm tra lại thấy mục không còn. Kết quả không phản ánh iCloud Keychain hoặc Secure Enclave. |

### Tài khoản và quyền CloudKit

Bản build qua `build.py` dành cho HakiOS và không chứa hồ sơ cấp phép của Apple.
Đối với target Xcode do bạn sở hữu đã được cấp quyền iCloud, bật CloudKit và chọn
container mặc định tương ứng với App ID trong Signing & Capabilities. Chỉ target
đã cấu hình đó mới khai báo `S9CloudKitProvisioned` dạng Boolean trong Info.plist
với giá trị true. Đây là chỉ báo cấu hình, không cấp quyền. Khi đó ứng dụng gọi
`CKContainer.accountStatus`, không truy vấn bản ghi. Kết quả có thể là
`available`, `restricted`, `no_account`, `temporarily_unavailable`, `indeterminate`
hoặc `error`. Mã lỗi được ghi riêng nếu thuộc CKErrorDomain.

### Phạm vi Keychain

Ứng dụng tạo một giá trị thử ngẫu nhiên, dùng tên mục duy nhất cho mỗi lần chạy,
phạm vi cục bộ và chỉ truy cập khi mở khóa. Nếu thêm thất bại, ứng dụng không
đọc hoặc xóa gì. Sau khi thêm thành công, ứng dụng thử xóa cả khi đọc lỗi hoặc
dữ liệu không khớp. `cleanup_failed`, `cleanup_unconfirmed` hoặc `timeout` cho
biết không thể chắc chắn mục thử đã được xóa. Nếu buộc đóng ứng dụng giữa chừng,
mục thử cũng có thể còn lại. Không có dữ liệu người dùng trong mục này.

## P7 · Kiểm tra CloudKit

Gói HakiOS tạo bởi `build.py` không chứa cấu hình cấp quyền iCloud. Khi có API
nhưng chưa có container được cấp quyền, P4 và P7 báo `not_configured`. Không
phát sinh thao tác ghi trên đám mây. Có thể dùng P8 trong trường hợp này.

Để kiểm tra trên ứng dụng được cấp quyền, dùng một target iOS 16.5 trở lên
thuộc tài khoản phát triển của bạn, thêm các tệp Objective-C trong `SOURCES`
của `build.py` cùng các tệp tiêu đề. Dùng UIKit với app delegate, ARC và
cấu hình ký hợp lệ theo mục quyền CloudKit bên trên. Target cần container riêng
mặc định, kiểu bản ghi `S9CheckProbe` với trường `sample` kiểu String. Xác nhận
schema tồn tại trong môi trường tương ứng trước khi triển khai bản production.
Không đặt thông tin tài khoản hay hồ sơ ký vào Git.

- P4 phải báo `available`. Ứng dụng kiểm tra lại quyền và tình trạng tài khoản sau
  khi người dùng xác nhận. Không có lần ghi tự động khi mở ứng dụng.
- Mỗi lần thử tạo một ID ngẫu nhiên và một chuỗi ngẫu nhiên trong cơ sở dữ liệu
  riêng. Ứng dụng đọc đúng ID vừa ghi, kiểm tra kiểu và giá trị, rồi yêu cầu xóa.
  Chỉ xử lý bản ghi do lần thử này tạo và được máy chủ xác nhận, kể cả khi đọc lỗi.
- Để đạt `passed`, cần ghi thành công, đọc khớp, nhận xác nhận xóa đúng ID và
  nhận CKErrorUnknownItem khi đọc lại. Kết quả chỉ chứng minh phép thử với máy
  chủ trên cùng thiết bị. Chưa kiểm tra việc nhận dữ liệu ở thiết bị thứ hai.
- Mỗi bước có hạn 12 giây. Nếu phản hồi ghi đến muộn và xác nhận đúng ID, ứng
  dụng cố xóa mục đó, vẫn giữ kết quả quá hạn. Nếu mất mạng, ứng dụng bị đóng
  hoặc kết quả là `save_unconfirmed`, `save_failed` hay `cleanup_unconfirmed`,
  có thể còn mục thử. `delete_unconfirmed` nghĩa là lần đọc cuối cho thấy mục
  không còn nhưng không nhận xác nhận xóa. Giữ ứng dụng ở tiền cảnh trong lúc thử.

## P8 · Xuất JSONL

Mỗi lần **Kiểm tra lại** bắt đầu một báo cáo mới. Xuất riêng những lần cần giữ lâu dài.
Chọn **Xuất JSONL → Lưu tệp…** để chọn nơi lưu bằng trình chọn tài liệu iOS.
Nếu máy chưa có ứng dụng Tệp hoặc trình chọn không mở được, dùng **Sao chép JSONL**
và dán vào tệp UTF-8. Ứng dụng không tự gửi báo cáo đi.

Mỗi dòng chứa một đối tượng JSON. Các dòng `probe` ghi trạng thái sáu phép kiểm tra,
`log` mô tả trạng thái đọc nhật ký, `log_entry` chứa lỗi đã lọc, `sync` ghi các bước
P7. Dòng cuối `summary` chứa phiên bản, thời gian UTC, số dòng từng loại, kết quả
từng phép kiểm tra và trạng thái P7. Báo cáo không chứa tên tài khoản, định danh
thiết bị, giá trị thử, ID bản ghi, token hoặc nội dung lỗi gốc.

## P9 · Lịch sử trên S9

Khi đã có sáu kết quả, hai trạng thái nhật ký và kết quả P7, ứng dụng tự lưu
báo cáo đã lọc, kể cả khi P7 chưa chạy hoặc chưa được cấp quyền. Nếu chạy P7
ngay sau đó, kết quả cập nhật cùng mục trong lịch sử. Hai lần bắt đầu trong
cùng một giây vẫn có hai mục riêng.

- Chọn **Lịch sử và so sánh**, đánh dấu một lần, rồi chọn **Xem kết quả**.
  **Xuất JSONL** tại đây xuất báo cáo của lần đã chọn theo định dạng `s9check/1`.
  Thời điểm bắt đầu được giữ nguyên. Thời điểm xuất được cập nhật.
- Ứng dụng giữ 10 lần gần nhất theo thứ tự chạy trong tệp
  `S9Check-history-v1.json` ở thư mục Caches của ứng dụng. Mỗi lần ghi thay
  cả tệp bằng thao tác nguyên tử. Hệ thống có thể dọn bộ nhớ đệm.
- Nếu không đọc được tệp cũ, ứng dụng giữ các lần mới trong bộ nhớ và tránh
  ghi đè dữ liệu cũ. Nếu gặp cảnh báo lưu, hãy xuất báo cáo trước khi đóng.
  Để đặt lại, chọn **Xóa hết** và xác nhận. Thao tác này chỉ xóa lịch sử
  trong ứng dụng. Kết quả đang mở và các bản đã xuất vẫn còn.
- Lịch sử bắt đầu từ khi chạy v1.3. Báo cáo v1.2 đã xuất có thể được so sánh
  trên máy tính. Ứng dụng không nhập tệp từ ngoài vào lịch sử.

## P10 · So sánh hai lần kiểm tra

Trên S9, chọn **Lịch sử và so sánh**, đánh dấu hai lần rồi nhấn **So sánh hai lần**.
Ứng dụng dùng lần chạy trước làm mốc, kể cả khi chọn lần mới trước. Chạm lại
một mục để bỏ chọn. Màn hình chỉ hiện các mục thay đổi. **Xuất JSONL** từ đây
lưu hoặc sao chép phần chênh lệch.

Trên máy tính, dùng Python 3.10 trở lên. Đặt hai báo cáo gốc do ứng dụng xuất
cạnh gói so sánh, truyền đường dẫn theo thứ tự trước rồi sau.

```powershell
python .\S9Check-compare-v1.3.pyz .\before.jsonl .\after.jsonl -o .\diff.jsonl
```

Từ mã nguồn trong thư mục công cụ, lệnh tương đương là
`python compare.py before.jsonl after.jsonl -o diff.jsonl`. Bỏ `-o` để in ra
màn hình. Tệp đích phải chưa tồn tại. Hai tệp đầu vào phải là báo cáo ứng dụng
`s9check/1` đầy đủ, mỗi tệp tối đa 64 KiB. Không dùng log USB, báo cáo gộp từ
`collect.py` hoặc kết quả so sánh làm đầu vào. Công cụ tính lại số sự kiện và
trạng thái từ các dòng dữ liệu, kiểm tra với dòng tổng kết và từ chối báo cáo
không nhất quán.

Mỗi dòng `change` có tên mục `field`, giá trị `before` và `after`. Chỉ so sánh
trạng thái, mã số, số lỗi không có mã và danh sách mã lỗi của từng dịch vụ.
Giữ số lần lặp từng mã, bỏ qua thứ tự dòng, phiên bản và chênh lệch thời gian.
Thay đổi số lỗi quan sát được có thể do mức độ truy cập nhật ký khác nhau.

- Có chín mục cơ bản và tối đa năm bước P7. Bước chưa xuất hiện ở cả hai
  lần được bỏ qua. Nếu chỉ một lần có bước đó, phía còn lại ghi `null`.
- Dòng `summary` cuối theo định dạng `s9check-diff/1` chứa mốc thời gian UTC,
  phiên bản của hai lần và số mục `compared`, `changed`, `unchanged`. Khi
  `changed=0` chỉ có dòng tổng kết. Hai lần gặp cùng lỗi cũng có thể cho kết
  quả này. Hãy xem từng báo cáo để đánh giá tình trạng của dịch vụ.

## P11 — Thử tạo khoá App Attest (chỉ khi bấm nút)

Nút **Thử tạo khoá App Attest** chạy chuỗi `generateKey` →
`attestKey` → `generateAssertion` với dữ liệu ngẫu nhiên, dừng ngay tại
bước lỗi đầu tiên và ghi từng bước vào báo cáo (`attest`/`generate`,
`attest`/`attest`, `attest`/`assert`, `attest`/`result`) kèm mã
DCError nếu có. Chỉ số trạng thái `isSupported` ở P1 không nói được
bước nào hỏng; P11 trả lời đúng điểm đó. Ứng dụng không lưu keyId,
không ghi nội dung chứng thực vào báo cáo, và không tự chạy — mỗi lần
kiểm tra phải bấm nút và xác nhận. Lưu ý: nếu `generateKey` thành
công, bước `attestKey` sẽ liên lạc với Apple App Attest CA và khoá tạo
ra có thể còn lại trên máy (API không có thao tác xoá). Trên Galaxy S9
không có Secure Enclave, kỳ vọng là dừng ở bước `generate`. Pha dùng
donor qua proxy `devicecheckd` xem `../../docs/icloud-donor.md`.

## Đọc log trên máy tính

Dùng Python 3.10+ từ thư mục chứa tài liệu này. Không cần cài thư viện ngoài.
Đọc log USB, văn bản đã sao chép hoặc tệp JSONL xuất từ ứng dụng.
Ví dụ PowerShell tại workspace xnu-s9

```powershell
Set-Location D:\sss9\_s9_check_v13\tools\appattest-diag
python .\collect.py --log D:\sss9\logs\putty-Ci63.log
python .\collect.py --log .\build\copied.txt -o .\build\report.jsonl
python .\collect.py --log .\build\run.jsonl -o .\build\filtered.jsonl
python .\collect.py --log D:\sss9\logs\putty-Ci63.log --log D:\sss9\logs\putty-Ci64.log --log D:\sss9\logs\putty-Ci65.log -o .\build\combined.jsonl
```

Để đọc trực tiếp trên Windows, xác định đúng cổng của S9. Nếu không tìm thấy
cổng tương ứng thì dùng log có sẵn. Đóng PuTTY trên cổng đó trước khi thu.
Trong ví dụ dưới đây, thay `COM5` bằng cổng vừa xác nhận, mở ứng dụng khi bắt
đầu thu và chờ kết thúc.

```powershell
Get-CimInstance Win32_SerialPort | Where-Object { $_.PNPDeviceID -match 'VID_1209&PID_0001' } | Select-Object DeviceID,Name
python .\collect.py --port COM5 --seconds 60 -o .\build\live.jsonl
```

Bộ thu sử dụng Windows PowerShell 5.1, 115200 8N1, chỉ đọc và không gửi lệnh.
`--log -` nhận dữ liệu từ stdin. Khi chưa có thư mục `build`, có thể bỏ
`-o` để in ra màn hình. Nếu chỉ định file đầu ra thì file đó phải chưa tồn tại.

- Mỗi dòng JSON chỉ chứa trường được cho phép. Bộ lọc loại nội dung log gốc,
  thông tin người dùng, ID thiết bị và chuỗi lỗi chi tiết.
- `support` ghi kết quả của từng phép đọc. `app_log` ghi trạng thái truy cập nhật ký.
- `dc_error` cần đúng tên miền lỗi và mã số. Các mã 0–4 theo SDK 16.5 lần lượt là
  `unknownSystemFailure`, `featureUnsupported`, `invalidInput`, `invalidKey` và
  `serverUnavailable`. Mã chưa biết giữ nguyên số và nhãn `unknownCode`.
- `related_failure` chỉ là dấu hiệu cần xem xét. `daemon_running` và
  `daemon_spawned` là hai loại thông báo vòng đời, có thể ứng với cùng một lần khởi động.
- `cloud_probe`, `keychain_probe` và `cloud_log` ghi kết quả S9 Check. Các bản ghi
  dùng tiền tố `S9IC/1`. Tiền tố `S9DC/1` của bản 1.0 vẫn được hỗ trợ.
- `cloud_error` giữ mã CKErrorDomain. `cloud_failure` chỉ biểu thị dấu hiệu lỗi
  liên quan đến dịch vụ. Ví dụ `service_code=3` của searchpartyd không phải CKError 3.
  `cloud_service` ghi trạng thái tiến trình iCloud. `auth_service` và
  `auth_failure` theo dõi chỉ đọc vòng đời (`running`, `spawned`, `stopped`,
  `exited`) và dấu hiệu lỗi của `akd`, `securityd`, `trustd`. Một lần khởi
  động có thể phát nhiều dòng.
- `cloud_sync` ghi các bước của P7. `not_observed` cho biết không thấy sự kiện P7,
  `not_run` cho biết đã sẵn sàng nhưng chưa chạy, `incomplete` cho biết chưa
  nhận được kết quả cuối của lần thử đã bắt đầu.
- Lặp tùy chọn `--log` để gộp nhiều nguồn. `source` đánh số từ 1 theo thứ tự đầu
  vào. Số dòng gốc và trạng thái được giữ riêng cho từng nguồn. Khi đọc JSONL,
  bộ lọc chỉ nhận các trường đã định nghĩa và tự tính lại dòng tổng kết.
- Dòng cuối `summary` cho biết số dòng, số dòng vượt 64 KiB bị bỏ qua và số
  lần gặp từng loại sự kiện. Thiếu dòng cuối nghĩa là báo cáo chưa hoàn tất.
  Không cộng gộp báo cáo từ nhiều nguồn nếu có thể trùng sự kiện.

## Build và kiểm thử độc lập

Từ PowerShell tại máy xnu-s9, dùng SDK và compiler có sẵn trong workspace.

```powershell
Set-Location D:\sss9
wsl.exe -d Ubuntu-22.04 --exec python3 _s9_check_v13/tools/appattest-diag/build.py --sdk _p1596_offline_toolchain/sdk/iPhoneOS16.5.sdk --cc _p1596_offline_toolchain/compiler/linux/iphone/bin/clang
python -m unittest discover -v -s _s9_check_v13/tools/appattest-diag
wsl.exe -d Ubuntu --exec bash -c 'set -eu; cd _s9_check_v13/tools/appattest-diag; mkdir -p build; export TMPDIR=$PWD/build; for t in policy sync history; do cc -std=c11 -pedantic -Wall -Wextra -Werror test_$t.c -o build/test_$t; ./build/test_$t; done'
wsl.exe -d Ubuntu --exec bash -c 'set -eu; cd _s9_check_v13/tools/appattest-diag; export TMPDIR=$PWD/build; S9_HISTORY_TEST=$PWD/build/test_history python3 -m unittest discover -v'
```

Ở bản checkout khác, chạy `python3 build.py --cc /path/to/clang --sdk /path/to/iPhoneOS16.5.sdk`
trong thư mục này bằng bộ công cụ iOS có linker tương ứng. Kiểm tra gói chỉ
cho phép Mach-O arm64 iOS 16.5, kiểm tra liên kết Security và liên kết yếu với
CloudKit, DeviceCheck, OSLog. IPA, công cụ `.pyz` và log trong `build/` được loại
khỏi Git. Chạy bộ test Python sau khi build để kiểm tra cả gói IPA. Test C11
dùng dữ liệu giả lập để kiểm tra trạng thái tài khoản, trình tự thao tác và
các trường hợp dọn dẹp Keychain cùng 14 kịch bản P7. Test lịch sử kiểm tra giới
hạn 10 lần, cập nhật P7, phát hiện dữ liệu không đầy đủ và so sánh mã lỗi.
Biến `S9_HISTORY_TEST` trỏ tới chương trình C để đối chiếu các mục thay đổi
giữa Python và mã dùng trong ứng dụng. Các bài test dùng dữ liệu giả lập.

### Kiểm tra trực tiếp sau khi cài

- Xác nhận có sáu kết quả, hai trạng thái nhật ký và một kết quả P7 sau mỗi lần chạy.
- Xuất JSONL bằng cả hai cách. Đối chiếu các trường `probes`, `logs` và `sync`
  trong dòng tổng kết với màn hình ứng dụng.
- Đối chiếu P3, P4 với cấu hình của bản build. Kiểm tra P6 khi máy đang mở khóa.
  Mã OSStatus `-34018` cho biết thiếu quyền, khác với lỗi đọc lại dữ liệu.
- Dán bản ghi vào file UTF-8, đọc bằng `collect.py`, đối chiếu trạng thái với UI.
- Đọc log USB cùng thời điểm nếu có. Ghi riêng trạng thái dịch vụ, mã lỗi thực tế
  và trường hợp chưa quan sát được dữ liệu.
- Chạy lại, chọn hai lần trong lịch sử rồi xuất từng báo cáo và phần chênh lệch.
  So sánh trên máy tính với cùng thứ tự trước, sau. Đối chiếu các trường JSON.
- Mở lại ứng dụng, kiểm tra mục mới nhất, thử **Hủy** và **Xóa hết** khi đã
  lưu các tệp cần giữ. Đảm bảo báo cáo đang mở vẫn xuất được.
- Đóng và mở lại ứng dụng để kiểm tra khả năng chạy lặp. Khi cần gỡ, chỉ gỡ
  ứng dụng S9 Check, bundle ID `org.hakios.tools.s9check`.

Tài liệu API của Apple gồm [App Attest](https://developer.apple.com/documentation/devicecheck/dcappattestservice/issupported),
[DCError](https://developer.apple.com/documentation/devicecheck/dcerror-swift.struct/code)
[OSLogStore](https://developer.apple.com/documentation/oslog/oslogstore),
[CloudKit](https://developer.apple.com/documentation/cloudkit/ckcontainer/accountstatus%28completionhandler%3A%29),
[cấu hình iCloud](https://developer.apple.com/documentation/xcode/configuring-icloud-services)
[cơ sở dữ liệu riêng](https://developer.apple.com/documentation/cloudkit/ckcontainer/privateclouddatabase) và [Keychain](https://developer.apple.com/documentation/security/updating-and-deleting-keychain-items).
