# HANDOFF — Bàn giao nhanh phiên mới

- **Lý do dừng:** Chạm **Token Budget Guard Mức VÀNG** sau khi hoàn tất trọn vẹn **GĐ 2 (MVP-1), GĐ 3 (Isolate Replacer + `render_cache` + UI), và GĐ 4 (AI Engine + 3-Tier Translation Pipeline + SecureKeyStore + Onboarding 3 bước)** — CI xanh 100% (`e46c67d`, 32/32 tests).
- **Môi trường:** Máy cục bộ chưa có Flutter SDK trên `PATH`; CI GitHub Actions (`Dai-pq/Dai-MTC`, Flutter 3.50.4) tự chạy `flutter analyze` & `flutter test` sau mỗi `git push`.
- **Task kế tiếp ngay lập tức:**
  1. GĐ 5: Xây dựng `lib/workers/download_queue_worker.dart` (checkpoint từng chương, ngân sách `max_chapters` & `max_tokens`, xử lý HTTP 429 backoff, hook `onTimeout` Android 15) + `lib/workers/new_chapter_checker.dart` (detail-only hash + lọc thông báo tác giả) + unit tests.
  2. GĐ 6: Remote Source Index, màn `Khám Phá` (metadata-only, `explore_cache` 6–24h) & `Xếp Hạng`.
- **File cần đọc đầu phiên:** `.agent/RULES.md` và `.agent/STATE.md`.
- **Prompt 1 dòng để mở phiên mới:**
  `Đọc .agent/RULES.md, .agent/STATE.md và .agent/HANDOFF.md rồi tiếp tục vòng lặp tự động (Code -> CI Verify -> Eval -> Git push) từ mục [Tiếp theo]: triển khai GĐ 5 (DownloadQueueWorker, NewChapterChecker) và GĐ 6 (Remote Source Index, Khám Phá, Xếp Hạng).`
