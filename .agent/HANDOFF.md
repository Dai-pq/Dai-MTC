# HANDOFF — Bàn giao nhanh phiên mới

- **Trạng thái:**
  - `main` (`c7b22bf`, `0.3.0+4`): CI `52969512933` XANH 100%, đã tải sẵn APK/EXE `0.3.0` (SHA256 khớp) tại `build_artifacts/v030_final/`.
  - Nhánh cục bộ `feat/phase-16-offline-epub-search`: đã hoàn tất trọn bộ **GĐ 16 + Novel Fever Parity + AI Auto-Parser + Kiểm thử hồi quy UI Windows EXE** (OSS/Obtainium/Fastlane, `VietPhraseEngine` offline + đọc file `.txt` lớn, `EpubExporter` thuần Dart, `BookContentSearchScreen`, `Auto-scroll`, chế độ đọc **Song ngữ**, **Thay chữ & Khóa Glossary nhanh**, **Đổi nguồn giữ nguyên tiến độ**, **Bộ lọc nâng cao**, **Hướng dẫn pin MIUI/ColorOS**, **WAL Backup checkpoint**, **`AiAutoParser`** tiền kiểm SPA + heuristic 0 token + 2 vòng AI tự sửa, và **Audit UI thực tế Windows EXE `0.3.0`** tại `docs/WINDOWS_UI_AUDIT_0_3_0.md` + vá bố cục desktop). **Chưa push, chưa chạy CI** theo đúng yêu cầu chờ khi người dùng có điện thoại để test thật.
- **Ràng buộc:** Không chạy `flutter`/`dart` cục bộ; không push CI hoặc gọi ADB khi chưa được người dùng yêu cầu test trên điện thoại; không đưa tên miền thật vào repo chính; không log/lưu API Key.
- **Task kế tiếp:** Khi người dùng báo sẵn sàng test trên điện thoại → merge `feat/phase-16-offline-epub-search` vào `main`, bump version, chạy CI 1 lần duy nhất để xác minh xanh 100% + xuất APK/EXE mới và cài test thật.
- **Prompt 1 dòng:**
  `Đọc .agent/RULES.md, .agent/STATE.md, .agent/HANDOFF.md; merge feat/phase-16-offline-epub-search vào main, bump version, chạy CI build APK/EXE mới và cài test thật trên điện thoại.`
