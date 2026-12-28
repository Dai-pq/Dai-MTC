# HANDOFF — Bàn giao nhanh phiên mới

- **Trạng thái hiện tại:** Đã hoàn tất trọn vẹn **GĐ 5 (DownloadQueueWorker + NewChapterChecker)**, **GĐ 6 (SourceRepoManager + ExploreScreen + RankingScreen + SourceManagerScreen)** và **GĐ 7 lõi (nút Dịch AI trong ReaderScreen + lưu `translations` & `glossary_terms`)**. CI GitHub Actions xanh 100% (`6001ed1`, run `52340477179`, 45/45 tests pass).
- **Môi trường:** Máy cục bộ chưa có Flutter SDK trên `PATH`; CI GitHub Actions (`Dai-pq/Dai-MTC`, Flutter 3.50.4) tự chạy `flutter analyze` & `flutter test` sau mỗi `git push`.
- **Task kế tiếp ngay lập tức:**
  1. Kiểm chứng build release **Android APK** và **Windows EXE** qua GitHub Actions (`workflow_dispatch` — thêm step `flutter create --platforms=android,windows .` nếu repo chưa có thư mục `android/` và `windows/`).
  2. Xây dựng thêm UI `DownloadQueueScreen` (theo dõi phiên treo máy + dừng/tiếp tục) và `GlossaryScreen` (xem/sửa thuật ngữ đã khóa).
- **File cần đọc đầu phiên:** `.agent/RULES.md` và `.agent/STATE.md`.
- **Prompt 1 dòng để mở phiên mới:**
  `Đọc .agent/RULES.md, .agent/STATE.md và .agent/HANDOFF.md rồi tiếp tục vòng lặp tự động: bổ sung UI DownloadQueueScreen & GlossaryScreen, sau đó chạy workflow_dispatch trên GitHub Actions để kiểm chứng build Android APK và Windows EXE.`
