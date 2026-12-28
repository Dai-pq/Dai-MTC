# HANDOFF — Bàn giao nhanh phiên mới

- **Trạng thái:** GĐ 0–7 + UI Queue/Glossary xong, CI xanh (run `52341820497`, 47/47, APK ✓, EXE ✓). Đã review toàn bộ: `docs/REVIEW_AND_NEXT_PLAN.md`.
- **Phát hiện chính:** App chưa dùng được thật — `SourceHttpClient`, `HtmlRuleParser`, `DownloadQueueWorker`, `NewChapterChecker`, `saveExploreSection` chỉ được gọi trong test; chưa có Search; APK release có thể thiếu quyền INTERNET.
- **Môi trường:** Máy cục bộ không có Flutter → kiểm chứng qua CI (`gh run watch <id> --exit-status`, lỗi: `gh run view <id> --log-failed | Select-Object -Last 30`).
- **Task kế tiếp:** GĐ 8.1 — `docs/SOURCE_RULE_SCHEMA.md` + `lib/core/source/source_rule.dart` (validator) + test với `test/fixtures/`.
- **Prompt 1 dòng:**
  `Đọc .agent/RULES.md, .agent/STATE.md, .agent/HANDOFF.md và Mục 3–4 của docs/REVIEW_AND_NEXT_PLAN.md rồi tiếp tục vòng lặp tự động từ GĐ 8.1 (Rule Schema v1 → SourceService → TOC/Reader fetch → SearchScreen + bind pending_match → Explore refresh).`
