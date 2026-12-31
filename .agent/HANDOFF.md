# HANDOFF — Bàn giao nhanh phiên mới

- **Trạng thái:** Đã hoàn tất audit toàn bộ nhánh GĐ 16, sửa các lỗi lint/UX/hiệu năng, bump phiên bản lên **`0.4.0+5`**, merge vào `main` và đẩy lên CI build sẵn APK/EXE chờ điện thoại test thật (chưa gắn tag release).
- **Ràng buộc:** Không chạy `flutter`/`dart` cục bộ; không gọi ADB khi chưa có điện thoại; không gắn tag phát hành trước khi người dùng duyệt; không đưa tên miền thật vào repo chính; không log/lưu API Key.
- **Task kế tiếp:** Khi người dùng kết nối điện thoại → chạy `adb install -r` bản APK `0.4.0+5` từ `build_artifacts/v040_rc/` và thực hiện checklist smoke test thực tế.
- **Prompt 1 dòng:**
  `Đọc .agent/RULES.md, .agent/STATE.md và .agent/HANDOFF.md rồi cài đè APK 0.4.0+5 tại build_artifacts/v040_rc/ lên điện thoại (adb install -r) để smoke test thực tế.`
