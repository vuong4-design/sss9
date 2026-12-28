# Đăng nhập Apple ID/iCloud trên S9 qua donor iPhone (P1606)

Phương án tích hợp `GiordanoSconti/vphone-icloud` (MIT) và
`regulad/aaoracled` (AGPL-3.0) vào HakiOS trên Galaxy S9. S9 không có
Secure Enclave (`MiniAppleKeyStore` chỉ làm keybag, không làm UIK/SEP
key — `docs/keystore.md` trong kernel), nên mọi giá trị gắn với thiết bị
(Anisette/ADI, Absinthe/NAC, APNs push token, BAA, Mescal/FPDI) đều do
một **iPhone thật đã jailbreak (donor)** tính trên PC host bridge rồi
đưa vào `akd`/`Preferences` của S9. Không có donor thì không có đường
này; không có bước nào trong phương án giả lập SEP trên S9.

## Trạng thái triển khai

| Phần | Vị trí | Trạng thái |
|---|---|---|
| S9 Check 1.4, probe P11 (generate→attest→assert, tường minh) | `tools/appattest-diag/` | Đã có — dùng để đo bước lỗi đầu tiên trên S9 |
| Host bridges cho Windows (`mint/nac/baa/mescal/fpdi`) | `tools/donor-bridge/` | Đã có — chạy kiểm tra được bằng `-CheckOnly` |
| Tweak AuthKit trong máy | s-kernel `userland/src/inject_anisette.m` → `libhakios.anisette.dylib`, tiêm vào `akd` + `Preferences` | Đã có trong nhánh `s9/p1606-icloud-donor` (P1605 nền) |
| Đường App Store "Get" (Mescal) | Tiêm thêm vào `accountsd` + `appstored` | **Chưa bật** — làm sau khi đăng nhập (legacy) được xác minh trên máy |
| App Attest qua donor (aaoracled) | aaoracled `.deb` chạy **trên donor**; S9 cần proxy trong `devicecheckd` | **Chưa làm** — Pha 3; xem cuối tài liệu |

## Điều kiện tiên quyết

1. **Donor iPhone của chính bạn**, jailbroken, chạy `frida-server`,
   mở khoá và mở màn hình trong suốt quá trình đăng nhập. Ghi địa chỉ
   Frida dạng `<ip>:27042`. Toàn bộ thao tác chuẩn bị trên máy donor
   (cài frida-server, cách PC nối tới, trạng thái máy trước mỗi
   phiên, kiểm tra và sự cố thường gặp): [donor-iphone.md](donor-iphone.md).
2. PC Windows cùng LAN với S9 và donor: Python + package `frida` khớp
   bản `frida-server` trên donor, và AnisetteMiddleware
   (`AnisetteMiddleware.dll --headless`, repo iCloudKitExtractor) nghe
   ở `127.0.0.1:6971` với `fridaHost` trong `middleware.json` trỏ đúng
   donor.
3. **Tài khoản Apple phụ** dùng riêng cho S9. Thử sai lặp lại đã từng
   bị Apple khoá account (`ec=-20209`); mỗi lần chỉ thử một lần, không
   tự động retry.
4. `adid` và `absd` **phải tắt** trên S9 khi dùng bridge (chạy chúng sẽ
   provisioning bằng identity giả → lỗi đóng account). Kiểm tra:
   `launchctl print system/com.apple.adid` phải trả
   `Could not find service`. Nếu chúng đang chạy:
   `launchctl disable system/com.apple.adid; launchctl disable system/com.apple.absd`
   rồi khởi động lại.

## Thứ tự chạy

```powershell
# 1) Kiểm tra điều kiện (không khởi động gì):
.\tools\donor-bridge\start-donor-bridges.ps1 -PhoneFrida 192.168.0.216:27042 -CheckOnly

# 2) Khởi động mint :6972 + NAC :6973 (legacy — mặc định an toàn nhất):
.\tools\donor-bridge\start-donor-bridges.ps1 -PhoneFrida 192.168.0.216:27042
# dừng: .\tools\donor-bridge\start-donor-bridges.ps1 -Stop
```

Mở App Store một lần trên donor trước để SEP của nó có SAP certificate
(cần cho đường Mescal về sau).

Trên S9 (root shell qua NewTerm hoặc SSH của bản `ssh_debug`), ghi cấu
hình bridge với IP LAN của PC — script ở bước 2 đã in sẵn nội dung —
vào **cả hai** đường dẫn, rồi khởi động lại `akd`:

```sh
# /var/mobile/Library/Caches/com.vphone.anisette-remote.plist (bản dự phòng
# mà akd đọc khi không thấy bản chính) và
# /Library/Preferences/com.vphone.anisette-remote.plist:
#   bridgeURL        http://<PC-LAN>:6972
#   nacBridgeURL     http://<PC-LAN>:6973
#   attestationMode  legacy
launchctl kickstart -k system/com.apple.akd
```

`libhakios.anisette.dylib` chỉ hoạt động khi có file cấu hình này;
không có nó, `akd` giữ nguyên hành vi cũ (chỉ tốn một lần đọc file
thiếu). Nếu máy có passcode, `akd` của lượt boot đầu vẫn có thể thiếu
tweak cho tới lần mở khoá đầu tiên — kickstart ở trên sau khi mở khoá
là đủ.

Sau đó đăng nhập trong **Settings** của S9 bằng tài khoản phụ. Chuẩn
để qua: log của tweak (`/var/mobile/Library/Caches/anisette_remote.log`
trên S9) có `mint OK` và không có `MidService`/`-22406`/`-20209`;
S9 Check báo tài khoản CloudKit `available` và keychain cục bộ
`passed`. Các mã lỗi thường gặp xem bảng trong
`tools/appattest-diag/README.md` và `docs/RUNBOOK.md` của
vphone-icloud (bản sao host bridge ở `tools/donor-bridge/NOTICE.md`).

## Giới hạn đã biết

- App Store "Get"/buyProduct cần thêm `mescal` (+ tuỳ chọn `baa`,
  `fpdi`) và tiêm tweak vào `accountsd`/`appstored`: chưa bật ở bản
  này. Duyệt storefront và đăng nhập Media & Purchases đi qua
  `accountsd` có thể cần bước đó cho riêng store.
- iCloud Keychain trust/Advanced Data Protection, Find My, IDS,
  FaceTime: chưa xác minh được trên guest tương tự.
- Token hết hạn: Anisette là one-time password, bridge làm tươi 10 giây
  một lần khi đang chạy; tắt bridge thì các lần xin token sau đó lỗi,
  nhưng phiên đăng nhập đã cấp thường sống qua đó tới lần refresh GSA
  tiếp theo — cần xác minh trên máy sau một lần reboot.
- Log bridge và `deploy/diag` của bản gốc chứa token/push token dạng
  rõ: không commit, không chia sẻ. Thư mục log của bản port này đã
  gitignore (`tools/donor-bridge/build/`).

## Pha 3 (App Attest qua donor) — chưa triển khai

`aaoracled` chạy `.deb` upstream **trên donor** (AGPL-3.0: không vendor
source vào repo này; chỉ gọi HTTP theo `openapi.yaml` của nó). Phía S9
cần một thư viện tiêm vào `devicecheckd` chuyển ba thao tác
generate/attest/assert sang donor thay vì `AppAttestInternal` của máy
(vốn cần SEP). Probe P11 của S9 Check 1.4 là mốc đối chứng cho pha này:
trên S9 thuần nó phải dừng ở bước `generate` với mã DCError, mọi bước
sau đó chỉ chạy khi đã có proxy.
