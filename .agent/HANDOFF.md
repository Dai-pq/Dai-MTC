# HANDOFF — Bàn giao nhanh phiên mới

- **Trạng thái:** Đã gắn tag phát hành **`v0.2.0`** (`ade562b`, kèm `docs/ROADMAP.md`) và hoàn tất trọn bộ code **GĐ 15 (`v0.3.0`: `15.1 → 15.4`)** trên `main`: Remote Model Catalog + Update Checker (`15.1`), Batch API -50% + Aho-Corasick Glossary + Token/Cost Stats (`15.2`), WorkManager background queue + Android 15 `onTimeout` + `wifi_only`/`charging_only` thật (`15.3`), và Windows WebView2 Cloudflare (`15.4`).
- **Ràng buộc:** Không tự gắn tag `v0.3.0` trước khi CI xanh 100% và người dùng duyệt; không chụp/log API Key; không đưa tên miền thật vào repo chính; chỉ thao tác đúng package `com.opennovelai.open_novel_ai`.
- **Task kế tiếp:**
  1. Xác minh GitHub Release **`v0.2.0`** (run `52939084735`) và full CI build GĐ 15 (`Analyze & Unit Tests`, `Build Windows EXE` kèm `webview_windows` + E2E, `Build Android APK`).
  2. Chờ người dùng duyệt smoke test / gắn tag **`v0.3.0`**, sau đó bước sang **GĐ 16** (`CONTRIBUTING.md`, Obtainium/IzzyOnDroid, VietPhrase offline `v0.5`).
- **Prompt 1 dòng:**
  `Đọc .agent/RULES.md, .agent/STATE.md, .agent/HANDOFF.md và docs/ROADMAP.md; xác minh Release v0.2.0 & CI GĐ 15 rồi hỏi duyệt smoke test / tag v0.3.0 trước khi chuyển GĐ 16.`
