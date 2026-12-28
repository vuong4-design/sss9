# donor-bridge — host bridges cho donor iPhone

Chạy các bridge phía PC (Windows) phục vụ `libhakios.anisette.dylib`
trên S9: mint `:6972`, NAC `:6973`, và tuỳ chọn BAA `:6974`,
Mescal `:6975`, FPDI `:6977`.

```powershell
# Kiểm tra điều kiện (donor + frida + cổng) mà không khởi động gì:
.\start-donor-bridges.ps1 -PhoneFrida <donor-ip>:27042 -CheckOnly

# Khởi động bộ mặc định cho đăng nhập iCloud (legacy):
.\start-donor-bridges.ps1 -PhoneFrida <donor-ip>:27042

# Dừng tất cả:
.\start-donor-bridges.ps1 -Stop
```

Trước tiên hãy chuẩn bị máy donor theo
[../../docs/donor-iphone.md](../../docs/donor-iphone.md) (cài
`frida-server`, nối PC tới donor, cấu hình AnisetteMiddleware
`:6971`), rồi làm theo runbook chính ở
[../../docs/icloud-donor.md](../../docs/icloud-donor.md).

Nguồn gốc và giấy phép của các file bridge: xem `NOTICE.md` và
`LICENSE-vphone-icloud`. Log chạy ghi vào `build\donor-logs\`
(đã gitignore).
