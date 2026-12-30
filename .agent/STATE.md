# STATE — Trạng thái dự án Dai-MTC

## [Đã xong]
- `b6160dd`–`5541774`: GĐ 0 → GĐ 10 (lõi đọc/dịch AI 3 tầng, nguồn end-to-end VN/CN, SQLite v2, Android/Windows native, FGS `dataSync`/`onTimeout` + `wakelock_plus`, WorkManager + Local Notifications, WebView Cloudflare thủ công, vá 8 lỗi thực tế `BUG-FT-1..8`).
- **GĐ 11.2 (CI Release):** Nâng `.github/workflows/ci.yml` lên Actions tương thích Node 24 (`checkout@v7`, `setup-java@v6`, `upload-artifact@v7`, `download-artifact@v8`, `softprops/action-gh-release@v3`), build cả `universal` & `arm64-v8a` APK + `OpenNovelAI-windows-x64.zip` + `SHA256SUMS.txt` + job `publish_release` khi đẩy tag `v*`.
- **GĐ 11.3 (Pháp lý & Bảo mật P0):**
  - Sao lưu `sources/sample-index.json` ra ngoài Git (`E:\OpenNovelAI_LocalSources\sample-index.json`), xóa tên miền thật khỏi repo chính và thay bằng `sources/example-index.json` dùng chuẩn RFC `*.invalid` kèm test chặn hồi quy tên miền.
  - Tắt `android:usesCleartextTraffic="true"` toàn cục, thay bằng `network_security_config.xml` chỉ cho phép cleartext cho `localhost`/`127.0.0.1`/`10.0.2.2` (Ollama); chặn gửi API Key qua `http://` ngoài loopback trong `OpenAiCompatibleEngine` kèm unit test.
- **Chuẩn hóa tài liệu kiểm chứng:** Khôi phục đúng mã TC gốc (`TC-09` tắt màn hình 10p, `TC-10` force-kill resume, `TC-11` mất mạng/429) trong `docs/FIELD_TEST_REPORT.md` và cập nhật luật nghiệm thu trung thực trong `.agent/RULES.md`.

## [Đang làm]
- **GĐ 11.1 & 11.4:** Chờ người dùng tạo release keystore & nạp 4 GitHub Secrets theo `docs/RELEASE_SIGNING.md`, kích hoạt build APK ký cố định rồi chạy kiểm chứng thực tế **TC-06** (10 chương CN dịch Gemini thật + đo token), **TC-09/10/11 gốc** và **TC-15** (cài đè giữ dữ liệu).

## [Tiếp theo]
- Sau khi GĐ 11 đạt đủ Exit Criteria: chuyển sang **GĐ 12** (nhúng thật 3 font `.ttf` SIL OFL 1.1, hiển thị ảnh bìa có `Referer`, nối `previousSummary`, dọn nút `"Tải truyện về máy"` & tab `"Ghi Chú"` tĩnh, cập nhật preset DeepSeek, đồng bộ tài liệu bỏ chữ `Drift`, thêm `integration_test/` trên CI) → phát hành `v0.1.0-beta`.

## Backlog (P1/P2)
- P1: Thay `E:\sdks\flutter` (shallow clone bị kẹt `git fetch --tags`) bằng bản Flutter Windows Official ZIP nếu muốn chạy `flutter test` cục bộ.
- P1 (GĐ 14): Sao lưu/Khôi phục local an toàn (lọc API Key & Cookie), First-Run Onboarding, Importer tập con Legado JSON, SSE streaming thật, viết lại `isPagedMode`.
- P2 (GĐ 15–16): Chạy nền `DownloadQueueWorker` độc lập UI Isolate / UIDT Job, Batch API (-50%), WebView2 Windows, Remote Model Catalog, VietPhrase offline (`v0.5`).
