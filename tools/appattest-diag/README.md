# S9 Check trên HakiOS 16.5

Ứng dụng độc lập cho Galaxy S9. P1 đọc hai thuộc tính `isSupported`. P2 thu lỗi
trong tiến trình của ứng dụng và có thêm bộ lọc log trên máy tính. Không cần
thay đổi kernel, boot-args, installer hay tiến trình hệ thống. Không có dịch vụ
mạng, không tạo khóa, token hoặc yêu cầu chứng thực.

## Chạy trên máy

1. Dùng gói `build/S9Check.ipa` của công cụ này. Nếu bản HakiOS hiện tại đã có
   trình cài IPA, chuyển gói lên máy và cài theo [hướng dẫn của dự án](../../docs/IPA.md).
   Gói dành cho HakiOS, không có hồ sơ cấp phép của Apple. Không cần flash lại.
2. Mở **S9 Check**. Hai phép đọc chạy song song, mỗi phép đợi tối đa 6 giây.
   Sau đó ứng dụng đợi tối đa 4 giây để đọc lỗi từ lúc bắt đầu lần kiểm tra.
3. Nhấn **Sao chép kết quả** để lấy bản ghi đã lọc vào clipboard cục bộ.
   Chọn **Kiểm tra lại** để thực hiện một lần mới. Nếu một lời gọi bị treo,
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

## Đọc log trên máy tính

Dùng Python 3.10+ từ thư mục chứa tài liệu này. Không cần cài thư viện ngoài.
Đọc bản ghi UTF-8 đã có hoặc kết quả sao chép từ ứng dụng lưu thành file.
Ví dụ PowerShell tại workspace xnu-s9

```powershell
Set-Location D:\sss9\_s9_appattest_diag\tools\appattest-diag
python .\collect.py --log D:\sss9\logs\putty-Ci63.log
python .\collect.py --log .\build\copied.txt -o .\build\report.jsonl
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
- Dòng cuối `summary` cho biết số dòng, số dòng vượt 64 KiB bị bỏ qua và số
  lần gặp từng loại sự kiện. Thiếu dòng cuối nghĩa là báo cáo chưa hoàn tất.
  Không cộng gộp báo cáo từ nhiều nguồn nếu có thể trùng sự kiện.

## Build và kiểm thử độc lập

Từ PowerShell tại máy xnu-s9, dùng SDK và compiler có sẵn trong workspace.

```powershell
Set-Location D:\sss9
wsl.exe -d Ubuntu-22.04 --exec python3 _s9_appattest_diag/tools/appattest-diag/build.py --sdk _p1596_offline_toolchain/sdk/iPhoneOS16.5.sdk --cc _p1596_offline_toolchain/compiler/linux/iphone/bin/clang
python -m unittest discover -v -s _s9_appattest_diag/tools/appattest-diag
```

Ở bản checkout khác, chạy `python3 build.py --cc /path/to/clang --sdk /path/to/iPhoneOS16.5.sdk`
trong thư mục này bằng bộ công cụ iOS có linker tương ứng. Kiểm tra gói chỉ
cho phép Mach-O arm64 và yêu cầu liên kết yếu với DeviceCheck và OSLog để báo
thiếu API khi framework vắng mặt. File IPA và log cục bộ trong `build/` được
loại khỏi Git. Bộ test Python kiểm tra phần thu log và các tình huống lỗi giả lập.

### Kiểm tra trực tiếp sau khi cài

- Xác nhận có đủ hai kết quả và một trạng thái nhật ký sau mỗi lần chạy.
- Dán bản ghi vào file UTF-8, đọc bằng `collect.py`, đối chiếu trạng thái với UI.
- Đọc log USB cùng thời điểm nếu có. Ghi riêng trạng thái dịch vụ, mã lỗi thực tế
  và trường hợp chưa quan sát được dữ liệu.
- Đóng và mở lại ứng dụng để kiểm tra khả năng chạy lặp. Khi cần gỡ, chỉ gỡ
  ứng dụng S9 Check, bundle ID `org.hakios.tools.s9check`.

Tài liệu API của Apple gồm [App Attest](https://developer.apple.com/documentation/devicecheck/dcappattestservice/issupported),
[DCError](https://developer.apple.com/documentation/devicecheck/dcerror-swift.struct/code)
và [OSLogStore](https://developer.apple.com/documentation/oslog/oslogstore).
