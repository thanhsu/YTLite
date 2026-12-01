# YT Lite

App iOS nhỏ (iOS 15+, chạy được trên iPhone 6s) để xem YouTube qua `m.youtube.com`, có nghe ngầm (khoá màn hình / thoát app vẫn phát, điều khiển từ Control Center) và PiP.

## Build (không cần máy Mac)
1. Tạo repo **private** trên GitHub, push thư mục này lên.
2. Vào tab **Actions** → workflow **Build IPA** sẽ tự chạy (hoặc bấm *Run workflow*).
3. Chạy xong (~5 phút), tải artifact **YTLite-ipa** về, giải nén ra `YTLite.ipa`.

## Cài lên iPhone (Windows)
1. Cài **iTunes** bản tải từ apple.com (không dùng bản Microsoft Store) và **Sideloadly** (sideloadly.io).
2. Cắm iPhone, mở Sideloadly, kéo `YTLite.ipa` vào, nhập Apple ID (nên dùng ID phụ) → **Start**.
3. Trên iPhone: **Cài đặt → Cài đặt chung → VPN & Quản lý thiết bị** → chọn Apple ID → **Tin cậy**.
4. Apple ID miễn phí: app hết hạn sau **7 ngày** → cắm máy, mở Sideloadly bấm Start lại (không mất dữ liệu/đăng nhập).

## Nghe ngầm
- Phát video → bấm Home hoặc khoá màn hình → tiếng vẫn chạy.
- Nếu bị dừng: mở Control Center / màn hình khoá bấm ▶︎.
- Muốn xem nổi (PiP): bật full screen video → bấm nút PiP → về Home.
