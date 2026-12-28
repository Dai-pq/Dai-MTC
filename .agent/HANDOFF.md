# HANDOFF — Bàn giao nhanh phiên mới

- **Lý do dừng:** Chạm **Token Budget Guard Mức VÀNG** sau khi hoàn tất trọn vẹn GĐ 0, GĐ 1 và phần lõi + unit tests GĐ 2 (repo xanh, đã push lên `https://github.com/Dai-pq/Dai-MTC.git`).
- **Môi trường:** Máy cục bộ chưa có Flutter SDK trên `PATH`; CI GitHub Actions (`Dai-pq/Dai-MTC`, Flutter 3.50.4) chạy `flutter analyze` và `flutter test` tự động sau mỗi `git push`.
- **Task kế tiếp ngay lập tức:**
  1. Xây dựng `lib/core/parser/source_http_client.dart` (`dio` + `mirror_urls` fallback + `headers_json` + phát hiện Cloudflare 403/503) kèm unit test mock.
  2. Xây dựng UI MVP-1 cho `Tủ Truyện` (`lib/ui/library/`), màn `Nhập nhanh kệ sách Novel Fever` (`pending_match`), `Chi Tiết Truyện`, và `Trình Đọc` cơ bản.
- **File cần đọc đầu phiên (tối đa 2 file):** `.agent/RULES.md` và `.agent/STATE.md`.
- **Prompt 1 dòng để mở phiên mới:**
  `Đọc .agent/RULES.md, .agent/STATE.md và .agent/HANDOFF.md rồi tiếp tục vòng lặp tự động (Code -> CI Verify -> Eval -> Git push) từ mục [Tiếp theo]: hoàn thiện SourceHttpClient và UI MVP-1 (Tủ Truyện, Nhập nhanh kệ sách Novel Fever, Trình Đọc).`
