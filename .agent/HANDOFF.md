# HANDOFF — Bàn giao nhanh phiên mới

- **Trạng thái:** **CI XANH 100% — CHỜ ĐIỆN THOẠI TEST THẬT.**
  - Commit code: `2c99bdb` (`0.4.0+5` trên `main`), CI full build **`52978959529`** PASS 3/3 job (`No issues found`, `127/127` tests, Windows E2E PASS, Android APK ký release keystore cố định PASS).
  - Bản dựng sẵn trên đĩa (SHA256 khớp 3/3):
    - Android ARM64 (khuyên dùng): `build_artifacts/v040_rc/open-novel-ai-android-apk/OpenNovelAI-android-arm64-v8a.apk`
    - Android Universal: `build_artifacts/v040_rc/open-novel-ai-android-apk/OpenNovelAI-android-universal.apk`
    - Windows x64 (đã giải nén & chạy thử OK, `110.7 MB` RAM): `build_artifacts/v040_rc/windows_app/open_novel_ai.exe`
- **Ràng buộc:** Không chạy `flutter`/`dart` cục bộ; chỉ thao tác đúng package `com.opennovelai.open_novel_ai` khi dùng ADB; không chụp màn hình khi có API Key; không gắn tag phát hành trước khi người dùng duyệt.
- **Task kế tiếp:** Khi người dùng kết nối điện thoại → `adb install -r build_artifacts/v040_rc/open-novel-ai-android-apk/OpenNovelAI-android-arm64-v8a.apk` và kiểm chứng thực tế các tính năng `0.4.0+5`.
- **Prompt 1 dòng:**
  `Đọc .agent/RULES.md, .agent/STATE.md và .agent/HANDOFF.md rồi cài đè APK 0.4.0+5 tại build_artifacts/v040_rc/open-novel-ai-android-apk/OpenNovelAI-android-arm64-v8a.apk lên điện thoại để smoke test thực tế.`
