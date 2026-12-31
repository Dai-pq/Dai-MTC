# HANDOFF — Bàn giao nhanh phiên mới

- **Trạng thái:** Đã hoàn tất trọn bộ **GĐ 15 + Chặng A (A2, A3, Catalog) + Chặng B (B1–B4) + Chặng C (C1–C3)** (0 đổi schema DB, bump `0.3.0+4`, đồng bộ `SPEC.md`/`ROADMAP.md`) và chạy CI full build 1 lần duy nhất để xuất **APK `0.3.0`** & **Windows EXE `0.3.0`** (CHƯA gắn tag `v0.3.0`, CHƯA phát hành GitHub Release).
- **Ràng buộc:** Không chạy `flutter`/`dart` cục bộ; không chụp/xem/log API Key; không đưa tên miền thật vào repo chính; chỉ thao tác đúng package `com.opennovelai.open_novel_ai`.
- **Task kế tiếp:**
  1. Cài đè **APK `0.3.0`** (và/hoặc chạy **Windows EXE `0.3.0`**) để smoke test 1 lần toàn bộ tính năng GĐ 15 + Chặng A–C.
  2. Sau khi người dùng xác nhận smoke test OK: gắn tag `v0.3.0` phát hành GitHub Release và chuyển sang bước tiếp theo (GĐ 16 hoặc tinh chỉnh từ phản hồi thật).
- **Prompt 1 dòng:**
  `Đọc .agent/RULES.md, .agent/STATE.md, .agent/HANDOFF.md; nhận kết quả smoke test bản 0.3.0 và gắn tag v0.3.0 hoặc sửa phản hồi thực tế.`
