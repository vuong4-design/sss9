# Thiết bị donor (iPhone thật) cần làm gì

Donor là một iPhone/iPad **thật của bạn, đã jailbreak, có Secure
Enclave**. Nó không đăng nhập tài khoản hộ S9 và không chứa dữ liệu
của tài khoản phụ; nó chỉ tính các giá trị gắn với phần cứng mà S9
không có, trên PC host bridge, theo từng bridge đang bật:

| Bridge (PC) | Tiến trình trên donor | Giá trị donor tính |
|---|---|---|
| AnisetteMiddleware `:6971` → mint `:6972` | `akd` | Anisette (`X-Apple-I-MD*`), DeviceId, ClientInfo, APNs push token |
| NAC `:6973` | `Settings` (`com.apple.Preferences`) | Ba thao tác Absinthe/NAC (`AAAbsintheContext`: init, key establishment, sign) |
| BAA `:6974` (chỉ `strong`) | `akd` (đọc khoá `com.apple.locationd.BAA.key` trong keychain của nó) | Chữ ký BAA của SEP donor + chứng chỉ lá |
| Mescal `:6975` (chỉ App Store "Get") | `accountsd` | Phiên FairPlay SAP (Mescal): open/exchange/sign/prime/verify — cần donor đã có SAP certificate |
| FPDI `:6977` (buyProduct đời iOS mới) | `fairplaydeviceidentityd` | Chữ ký FairPlay device-identity (`fpdi-rk-ucrt`) của SEP donor |

Tài liệu chính của toàn bộ phương án: [icloud-donor.md](icloud-donor.md).

## 1. Chọn máy và jailbreak

- Bất kỳ iPhone/iPad nào có Secure Enclave và jailbreak cài được
  `frida-server` đều dùng được. Lab của vphone-icloud dùng iPhone 8+
  (iPhone10,5) làm donor cho FPDI và một máy đời mới hơn qua Frida cho
  các bridge còn lại; không có yêu cầu model cụ thể trừ việc các
  class/selector phía donor phải tồn tại ở iOS của máy đó (kiểm tra
  thực tế bằng `-CheckOnly` và log bridge ở bước 4).
- Công cụ jailbreak tuỳ đời máy, ví dụ Dopamine cho các máy arm64e
  đời mới và palera1n cho các máy checkm8 (A11 trở xuống). Điểm cần
  không phải tên công cụ mà là: Sileo/apt hoạt động, có quyền root
  qua `sudo`/SSH, và cài được `frida-server`.
- Jailbreak thuộc loại phải kích hoạt lại sau reboot (semi-tethered)
  thì **mỗi lần máy reboot phải mở app jailbreak, Re-Jailbreak, rồi
  làm lại bước 3** — bridge không tự sống được khi jbroot chưa lên.

## 2. Cài `frida-server` trên donor

1. Trong Sileo/apt của máy, cài gói `frida-server`
   (tên gói thường gặp: `re.frida.server`) đúng biến thể của máy
   (arm64/arm64e, rootless jbroot của jailbreak hiện tại).
2. Kiểm tra nó đang chạy (shell mobile/root trên donor):

   ```sh
   launchctl list | grep -i frida
   ```

   Label của service thường là `re.frida.server`. Nếu không thấy,
   thường là jb chưa inject lại sau reboot (quay lại bước 1) hoặc
   gói sai biến thể cho jbroot.
3. Phiên bản Python `frida` trên PC phải **trùng version** với
   `frida-server` trên donor; lệch version là bị từ chối handshake.
   Kiểm tra ở PC: `python -c "import frida; print(frida.__version__)"`
   và cài lại cho khớp (`python -m pip install frida==<version-đó>`).

### Cách PC nối tới frida-server (chọn một)

Mặc định `frida-server` chỉ nghe `127.0.0.1:27042` trên donor, nên PC
cần một trong hai cách sau:

**Cách A — SSH tunnel (khuyến nghị).** Cài OpenSSH trên donor nếu
chưa có, đổi mật khẩu user `mobile` khỏi mặc định, rồi từ PC:

```powershell
ssh -L 27042:127.0.0.1:27042 mobile@<donor-ip>
```

và dùng `-PhoneFrida 127.0.0.1:27042`. AnisetteMiddleware cũng trỏ về
`127.0.0.1:27042` (bước 4).

**Cách B — nghe trên LAN.** Sửa plist của frida-server, thêm hai
string `-l` và `0.0.0.0` vào `ProgramArguments`, unload/load lại
service, rồi dùng `-PhoneFrida <donor-ip>:27042`. Chỉ làm cách này
trên mạng LAN riêng: frida-server là quyền điều khiển root không xác
thực trên thiết bị, tuyệt đối không forward ra Internet.

## 3. Chuẩn bị trạng thái máy trước mỗi phiên

1. Nối donor vào **cùng Wi-Fi/LAN** với PC và S9. Xem địa chỉ IPv4 của
   donor ở Settings → Wi-Fi → biểu tượng (i) của mạng đang nối. Địa
   chỉ DHCP có thể đổi sau này; khi đổi phải cập nhật **hai nơi**:
   `fridaHost` trong `middleware.json` của AnisetteMiddleware (trên
   PC) và `-PhoneFrida` khi chạy launcher.
2. Mở khoá donor, cắm sạc, và tạm đặt **Auto-Lock: Never**
   (Settings → Display & Brightness) trong lúc làm. Absinthe bridge
   mở Settings trên donor lên foreground; máy khoá/màn hình tắt là
   bridge mất signer ngay giữa phiên đăng nhập.
3. Không cần đăng nhập Apple ID trên donor cho mint/NAC — upstream
   không yêu cầu; máy chỉ cần đang hoạt động bình thường để ADI
   trong `akd` của nó đã được provision. **Đừng nhập mật khẩu tài
   khoản phụ lên donor**: mật khẩu chỉ nhập một lần trên S9.
4. Chỉ khi dùng Mescal (App Store "Get"): mở App Store trên donor,
   lướt qua một trang rồi để yên — SEP của donor cần có SAP
   certificate sẵn thì `mescal open` mới thành công.
5. Trong lúc S9 đang đăng nhập, không dùng donor cho việc khác:
   Settings trên donor sẽ bị bridge spawn lên foreground.

## 4. Kiểm tra từ PC trước khi chạm vào S9

```powershell
# frida-server của donor có nối được không (không khởi động bridge):
.\tools\donor-bridge\start-donor-bridges.ps1 -PhoneFrida <donor-ip>:27042 -CheckOnly
# nếu dùng SSH tunnel ở bước 2: -PhoneFrida 127.0.0.1:27042

# AnisetteMiddleware có mint được từ akd của donor không:
curl.exe -s -i http://127.0.0.1:6971/v1/get_headers
```

Dấu hiệu đạt: JSON trả về có `X-Mme-Device-Id` là UDID 40 ký tự hex
**khác** dãy `0000FE01-…` của guest và `X-Apple-I-Client-Time` hiện
tại. Nếu `curl` timeout — gần như luôn là `fridaHost` trong
`middleware.json` sai địa chỉ (IP donor đã đổi) — dừng middleware,
sửa `fridaHost`, chạy lại.

File `middleware.json` thường nằm ở nơi đầu tiên tồn tại trong số
các đường dẫn sau (thư mục dữ liệu ứng dụng của .NET trên Windows;
nếu không thấy file nào, tìm `middleware.json` trong thư mục dữ
liệu của chính middleware):

1. `$ANISETTE_LICENSE_ROOT/middleware.json` (nếu biến này có đặt)
2. `%APPDATA%\iCloudKitExtractor\AnisetteMiddleware\middleware.json`
3. `%APPDATA%\ForensisLab\AnisetteMiddleware\middleware.json` (cũ)

## 5. Sự cố thường gặp ở phía donor

| Hiện tượng | Nguyên nhân hay gặp | Cách xử lý |
|---|---|---|
| `-CheckOnly` báo không nối được `…:27042` | jb chưa inject lại sau reboot; frida-server chưa chạy; sai IP | Mở app jailbreak → Re-Jailbreak → kiểm tra `launchctl list` ở bước 2 |
| `connection is closed` khi bridge attach | Máy đang khoá/màn hình tắt; version `frida` lệch | Mở khoá, sáng màn hình; khớp version Python `frida` với server |
| `curl :6971` timeout, hoặc headers rỗng | `fridaHost` sai/thừa sau khi IP donor đổi | Cập nhật `middleware.json`, khởi động lại middleware |
| `mescal open` lỗi | Donor chưa có SAP certificate | Mở App Store trên donor một lượt (bước 3.4) rồi thử lại |
| Cầu NAC báo signer không sẵn sàng | Settings trên donor không lên foreground được | Mở khoá donor, đóng ứng dụng đang che, chạy lại từ bước 3 |

## 6. An toàn khi không dùng nữa

- Tắt `frida-server` khi kết thúc phiên (unload service của nó hoặc
  gỡ gói), đặc biệt nếu đã chọn cách B nghe `0.0.0.0`.
- Donor chỉ nên ở trên LAN riêng dùng cho lab, cùng PC và S9.
- Log bridge không in token, nhưng log chẩn đoán của bản gốc
  (`deploy/diag/`) có; thư mục log của bản port này đã gitignore —
  không chia sẻ các file đó.

## Chưa thuộc bước này

`aaoracled` (App Attest oracle) không chạy trên donor trong phạm vi
đã triển khai: đó là Pha 3, cần `.deb` upstream cài trên donor kèm
điều kiện riêng của nó (bản dựng tham chiếu iPad mini 4 / iPadOS
15.8.8) và một proxy phía S9 chưa viết. Xem mục cuối
[icloud-donor.md](icloud-donor.md).
