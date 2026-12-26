# Nguồn gốc các bridge trong thư mục này

Các file `mint_bridge.py` (từ `host/anisette-vsock-bridge/bridge.py`),
`absinthe_bridge.py`, `absinthe_http_bridge.py`, `baa_sign_bridge.py`,
`mescal_http_bridge.py`, `fp_sap_engine.py`, `fp_sap_bridge.py`,
`fpdi_sign_bridge.py` được sao nguyên trạng từ
<https://github.com/GiordanoSconti/vphone-icloud> tại commit
`647e1f9534c3133707ff1c4647db4508bafbbc9e` (2026-12-24), giấy phép MIT —
xem `LICENSE-vphone-icloud`. Tên file `bridge.py` được đổi thành
`mint_bridge.py` khi đưa vào đây; nội dung không đổi.

Điểm khác với bản gốc: bản gốc chạy trên Mac và dùng reverse SSH tunnel
vì đường TCP guest→gateway của VM bị hỏng. Ở đây host là PC Windows và
S9 nối qua Wi-Fi LAN nên không cần tunnel; `start-donor-bridges.ps1`
thay cho loạt `run_*.sh` và tự kiểm tra điều kiện trước khi khởi động.

AnisetteMiddleware (cổng 6971) không nằm trong thư mục này: đó là
`AnisetteMiddleware.dll` của repo iCloudKitExtractor, chạy bằng dotnet
trên PC và nối Frida tới `akd` của donor.
