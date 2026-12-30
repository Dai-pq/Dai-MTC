# HANDOFF — Bàn giao nhanh phiên mới

- **Trạng thái:** Đã hoàn tất **GĐ 11.2** (CI Node 24 + `publish_release` GitHub Release + `arm64-v8a`/universal APK + Windows ZIP + `SHA256SUMS.txt`) và **GĐ 11.3** (sao lưu `sample-index.json` ra `E:\OpenNovelAI_LocalSources\sample-index.json`, thay repo chính bằng `sources/example-index.json` chuẩn RFC `*.invalid`, tắt `usesCleartextTraffic="true"` dùng `network_security_config.xml` loopback-only, chặn gửi API Key qua HTTP ngoài loopback trong `OpenAiCompatibleEngine`), đồng thời khôi phục đúng mã TC-09/10/11 gốc trong `docs/FIELD_TEST_REPORT.md`.
- **Ràng buộc:** Không tự tạo/commit keystore; không tự gỡ app khi có API key nếu chưa hỏi; không chụp/log key; không push tag `v0.1.0-beta` trước khi đạt Exit Criteria GĐ 11–12 và người dùng duyệt.
- **Task kế tiếp (GĐ 11.1 & 11.4):**
  1. Người dùng tạo keystore bằng `keytool` và nạp 4 GitHub Secrets (`ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`).
  2. Chạy `workflow_dispatch` build APK release ký cố định → cài trên Android thật kiểm chứng **TC-15** (cài đè giữ dữ liệu), **TC-06** (10 chương CN dịch Gemini thật + bảng đo token), và **3 TC nền gốc** (`TC-09` tắt màn hình 10p, `TC-10` force-kill resume, `TC-11` mất mạng/429).
  3. Chuyển sang **GĐ 12** (3 font `.ttf` OFL thật, ảnh bìa `Referer`, nối `previousSummary`, dọn vỏ rỗng UI, `integration_test/` trên CI) → phát hành `v0.1.0-beta`.
- **Prompt 1 dòng:**
  `Đọc .agent/RULES.md, .agent/STATE.md, .agent/HANDOFF.md và docs/FIELD_TEST_REPORT.md; sau khi đã nạp 4 GitHub Secrets keystore, kích hoạt CI build APK ký cố định rồi chạy kiểm chứng TC-06, TC-09, TC-10, TC-11, TC-15 và chuyển sang GĐ 12.`
