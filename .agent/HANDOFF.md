# HANDOFF — Bộ lọc dịch Offline (0 phí API) & Tự lấy nguồn truyện (`feat/offline-filter-and-auto-source`)

> **Trạng thái:** **XANH 100% CI NHANH** ([`53281176149`](https://github.com/Dai-pq/Dai-MTC/actions/runs/53281176149) — **1m33s**, `flutter analyze` **0 issues**, **557/557** tests PASS). Chưa build APK/EXE cho nhánh này và chưa merge vào `main`.

## 1. Mốc Git
- **`main`:** `7abbf49` (đã merge `perf/batch-2` ở `9b6f1b4` + nâng cấp `dart_test.yaml` 60s & `ci.yml` Gradle cache / tách artifact `arm64` / `build_target`, CI [`53279584468`](https://github.com/Dai-pq/Dai-MTC/actions/runs/53279584468) xanh 100%).
- **Nhánh hiện tại:** `feat/offline-filter-and-auto-source` (HEAD code `a37c43e`).
- **Bất biến giữ nguyên 100%:** `AppDatabase.schemaVersion == 3`, `pubspec.yaml` không đổi (0 thư viện mới), không hardcode tên miền web truyện, không tự vượt CAPTCHA, không log secret.

## 2. Danh sách commit trên `feat/offline-filter-and-auto-source`

| Commit | Nội dung |
|---|---|
| `c67cd48` | Bộ lọc dịch Offline chuẩn QuickTranslator: `SimpleZipReader` thuần Dart, `LuatNhan` `{0}/{1}/{2}`, số Hán tiêu đề chương, đảo ngữ Trung→Việt, cache RAM `(mtime, size)`, nhập `.zip`/URL + 6 nhóm unit test mới. |
| `3a76c37` | Đặt Bộ lọc dịch Offline làm mặc định (`loadEffectiveConfig()`), giữ AI API ở mục Tùy chọn nâng cao, tự động lọc metadata 0 đồng (tên truyện, tác giả, văn án, mục lục) trên toàn bộ màn hình chính + LRU cap 100 cho `_introTranslationCache`. |
| `96cf2d5` | Nâng cấp tự lấy nguồn 0-API: dán 1 URL truyện → tự rút & tải chương 1, tự dò `<form>` tìm kiếm & `remove_selectors` lọc rác, `WebViewCaptureScreen` lấy HTML+Cookie cho JS/Cloudflare, và màn xem thử/chỉnh sửa CSS Selector live. |
| `14754dd` | Vá 4 lỗi tên tham số trong `source_manager_screen.dart`. |
| `a37c43e` | Vá lỗi tạo thừa `?#` ở URL tìm kiếm tự dò (`Uri(...)`) và khớp 3 nhãn UI/test. |

## 3. Lưu ý môi trường & Bước kế tiếp
- Codex CLI gặp `401 token_revoked` (cần `codex login` lại nếu muốn dùng tiếp ở phiên sau); toàn bộ bước trên do Antigravity trực tiếp triển khai & kiểm chứng sạch qua CI.
- **Bước kế tiếp đề xuất:** Chạy `workflow_dispatch` (`build_target: android`) để xuất APK `arm64-v8a` cài đè test thật, hoặc merge `feat/offline-filter-and-auto-source` → `main` để build cả Android `arm64` + Windows EXE.
