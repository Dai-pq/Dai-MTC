# HANDOFF — Bàn giao nhanh phiên mới

- **Trạng thái gần nhất:** Hoàn thành trọn vẹn **GĐ 0, GĐ 1, GĐ 2 (MVP-1)** — CI xanh 100% (`70ddd72`, 23/23 unit + widget tests).
- **Môi trường:** Máy cục bộ chưa có Flutter SDK trên `PATH`; CI GitHub Actions (`Dai-pq/Dai-MTC`, Flutter 3.50.4) chạy `flutter analyze` và `flutter test` tự động sau mỗi `git push`.
- **Task kế tiếp ngay lập tức:** GĐ 3 (`TextReplacer` Isolate + `render_cache` + UI quản lý `replace_rules`), sau đó GĐ 4 (AI Adapters Gemini #1 / DeepSeek #2 / OpenAI-compatible + 3-tier Translation Pipeline `[1]..[n]` + `<<<META` + Onboarding 3 bước).
- **File cần đọc đầu phiên:** `.agent/RULES.md` và `.agent/STATE.md`.
- **Prompt 1 dòng để mở phiên mới:**
  `Đọc .agent/RULES.md, .agent/STATE.md và .agent/HANDOFF.md rồi tiếp tục vòng lặp tự động (Code -> CI Verify -> Eval -> Git push) từ mục [Đang làm] / [Tiếp theo].`
