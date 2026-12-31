# Báo Cáo Kiểm Thử Hồi Quy & Rà Soát UI — Windows EXE `0.3.0+4`

> **Ngày kiểm chứng:** `2026-12-31`
> **Bản chạy thật:** `build_artifacts/v030_final/windows_app/open_novel_ai.exe` (tải từ CI run `52969512933`, `OpenNovelAI-windows-x64.zip` — `SHA256_MATCH=True`, `16,69 MB`).
> **Môi trường:** Windows desktop (`1280×720` cửa sổ khởi chạy, Edge WebView2 Runtime đã cài sẵn trên máy).

---

## 1. Kết quả kiểm tra đóng gói & khởi chạy thật (`[Đã xác minh]`)

| Hạng mục | Kết quả | Bằng chứng thực tế |
|---|---|---|
| **Khởi chạy `open_novel_ai.exe`** | **PASS** | Tiến trình sống ổn định (`alive=True`), tiêu đề cửa sổ `OpenNovelAI`, RAM sử dụng `114,3 MB`, đóng cửa sổ sạch không crash. |
| **Native DLL & Plugins Windows** | **PASS** | Đủ `flutter_windows.dll`, `sqlite3.dll`, `WebView2Loader.dll`, `webview_windows_plugin.dll`, `flutter_secure_storage_windows_plugin.dll`, `flutter_local_notifications_windows.dll`. |
| **Font SIL OFL 1.1 nhúng thật** | **PASS** | Đủ 6 file `.ttf` trong `data/flutter_assets/assets/fonts/`: `Literata`, `NotoSans`, `NotoSerif` (Regular + Bold); hiển thị tiếng Việt có dấu sắc nét trên cả 4 tab. |
| **Điều hướng 4 tab chính** | **PASS** | Đã chụp và kiểm tra trực quan 4 tab: `Tủ Truyện`, `Khám Phá`, `Xếp Hạng`, `Cài Đặt & AI` (không tràn khung đỏ, dark theme xám than `#1C1C1E` đúng `SPEC.md`). |
| **Bảo mật khởi tạo sạch** | **PASS** | `Tủ Truyện`, `Khám Phá`, `Xếp Hạng` hiển thị trạng thái rỗng, **0 tên miền web truyện hardcode**, **0 API Key lộ ra màn hình**. |

---

## 2. Các điểm UX/đóng gói phát hiện khi nhìn ảnh chụp thật & Cách xử lý

| Mức | Phát hiện thực tế từ bản Windows EXE `0.3.0` | Trạng thái xử lý trên nhánh `feat/phase-16-offline-epub-search` |
|---|---|---|
| **P1 (UX Desktop)** | Ở màn rộng `1280×720`, thẻ **"Bắt đầu nhanh trong 2 bước"** và nút **"Nhập nhanh kệ sách Novel Fever"** trên `LibraryScreen` bị kéo giãn toàn bộ chiều ngang cửa sổ; đoạn mô tả rỗng trên `ExploreScreen` kéo dài thành 1 dòng quá rộng. | **ĐÃ SỬA:** Bọc trạng thái rỗng của `LibraryScreen` (`maxWidth: 640`), `ExploreScreen` (`maxWidth: 520`) và `SourceManagerScreen` (`maxWidth: 480`) trong `Center(child: ConstrainedBox(...))` — gọn đẹp trên Windows và giữ nguyên 100% trên màn hình dọc Android. |
| **P1 (Logic Onboarding)** | `LibraryScreen` tính `hasAi` mới kiểm tra `hasApiKey \|\| ollama`, chưa tính trường hợp người dùng chọn `VietPhrase Offline (0 API Key)`. | **ĐÃ SỬA:** Đã bổ sung `AiProviderKind.vietphraseOffline` vào điều kiện `hasAi` trên `LibraryScreen`. |
| **P2 (Thẩm mỹ Windows)** | Thanh tiêu đề cửa sổ Windows vẫn dùng icon mặc định của Flutter (`windows/runner/resources/app_icon.ico`). | Ghi nhận backlog (tạo icon riêng của OpenNovelAI, tuyệt đối không dùng icon app cũ). |
| **P2 (Đóng gói asset)** | `assets/model-catalog.json` chưa khai báo trong `flutter: assets:` của `pubspec.yaml` (app vẫn chạy bình thường nhờ `ModelCatalog.builtInDefault` + đồng bộ HTTPS). | Không lỗi runtime; cân nhắc giữ `builtInDefault` đồng bộ với JSON. |
