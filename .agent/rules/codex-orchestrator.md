---
trigger: model_decision
description: Quy tắc điều phối Codex CLI (codex-cli 0.180.0) an toàn trên PowerShell cho dự án OpenNovelAI (Dai-MTC).
---

# Codex CLI Orchestrator Rules (Dai-MTC)

1. **Phân vai:**
   - **Antigravity (Architect / Reviewer / Git & CI Manager):** thiết kế đặc tả task, kiểm tra `git diff` chi tiết, quản lý commit/branch/CI, không để Codex tự thao tác Git.
   - **Codex CLI (`codex-cli 0.180.0` — Worker):** đọc file, sửa code trong phạm vi được chỉ định, viết unit/widget test và rà soát biên dịch tĩnh.

2. **Lệnh chạy an toàn trên Windows PowerShell 5.1:**
   - **Tuyệt đối không dùng:** `codex mcp-server`, `--full-auto`, `--yolo`, `--dangerously-bypass-approvals-and-sandbox`.
   - Luôn pipe stdin rỗng (`"" | codex exec ...`) trên PowerShell 5.1 để tránh `codex exec` treo chờ EOF.
   - Ghi đặc tả chi tiết vào `.agent/codex_task.md` (mã lỗi, file được sửa, file cấm chạm, yêu cầu test tái hiện, tiêu chí pass).
   - **Sửa code:**
     ```powershell
     "" | codex exec --sandbox workspace-write -o .agent/codex_report.md "Đọc .agent/codex_task.md và thực hiện đúng yêu cầu bên trong."
     ```
     (Chỉ đổi sang `--approve-for-me` nếu bị chặn quyền ghi sandbox trong workspace.)
   - **Rà tĩnh / Review cuối mỗi Wave & trước khi push CI:**
     ```powershell
     "" | codex exec --ephemeral --sandbox read-only -o .agent/codex_report.md "Đọc .agent/codex_task.md và thực hiện đúng yêu cầu bên trong."
     ```

3. **Giới hạn bắt buộc cho Codex Worker:**
   - **Cấm chạy** `flutter test`, `flutter analyze`, `flutter build`, `dart` cục bộ (SDK cục bộ tại `E:\sdks\flutter` treo `flutter_tools.snapshot`).
   - **Cấm** `git commit`, `git push`, `git tag`, `git checkout`, hay thay đổi `schemaVersion` SQLite (giữ nguyên `schemaVersion = 3` trừ khi người dùng duyệt rõ migration mới).
   - **Tuân thủ** `analysis_options.yaml` (`prefer_const_constructors`, `prefer_final_locals`, `avoid_print`, `unawaited_futures`, `unnecessary_import`, `await_only_futures`) và `.agent/RULES.md` (không hardcode tên miền web truyện, không log API Key/Cookie, chỉ dùng dependency đã có trong `pubspec.yaml`).

4. **Checklist rà tĩnh BẮT BUỘC cho Unit/Widget Test trước khi push CI:**
   - **SQLite FFI & `FakeAsync` trong `testWidgets`:**
     - Bọc `AppDatabase.openInMemory()` / `openAtPath()` / `close()` và mọi lời gọi `sqflite_common_ffi` trong `tester.runAsync(...)`, **hoặc** dùng đúng mẫu `setUp`/`tearDown` tách biệt như `test/ui/reader_screen_test.dart` (tuyệt đối **không** trộn `test()` thường mở `AppDatabase` và `testWidgets()` dùng chung `setUp`/`tearDown` hoặc chung 1 file nếu có tương tác FFI).
     - Tuyệt đối không gọi `tester.runAsync(() => db.query/close)` trong khi widget (`ReaderScreen`, `BookDetailScreen`, `ReaderSettingsNotifier._restore()`, `saveReadingProgress`) vẫn còn transaction/query SQLite khởi chạy từ `FakeAsync` chưa hoàn tất — phải drain luân phiên `tester.runAsync(20ms)` + `tester.pump()` trước khi đọc/đóng DB để tránh AB-BA deadlock khóa `synchronized` của `sqflite`.
     - Với `testWidgets` có SQLite/Isolate, luôn gắn `timeout: const Timeout(Duration(seconds: 45))` (không để mặc định 10 phút) để fail nhanh trên CI nếu kẹt.
   - **Thao tác UI & Animation trong `testWidgets`:**
     - Sau `tester.tap(...)` trên `TabBar`, `BottomSheet`, `Dialog` hoặc nút mở overlay, phải gọi đủ `await tester.pump()` rồi `await tester.pump(const Duration(milliseconds: 400))` (hoặc `await tester.pumpAndSettle()` khi chắc chắn không có `CircularProgressIndicator`/animation vô hạn).
     - Khi bơm widget dùng Riverpod (`ReaderScreen`, `BookDetailScreen`, `SettingsScreen`), override đủ `appDatabaseProvider`, `bookRepositoryProvider`, `secretStoreProvider` (`InMemorySecretStore()`) để tránh đụng platform channel thật.
   - **Giải phóng tài nguyên trong test:**
     - Đóng gọn mọi `StreamSubscription`, `Timer`, `CancelToken`, `TextEditingController`, `ValueNotifier`, `ProviderContainer`, `Dio`, `ReceivePort`, `AppDatabase` qua `addTearDown` / `tearDown`, và unmount widget (`await tester.pumpWidget(const SizedBox.shrink())`) trước khi đóng DB.
   - **Lint đặc thù Dart/Riverpod:**
     - Không `await container.pump()` (trong Riverpod 2.x `pump()` trả `void` gây `await_only_futures`); không dùng `const` cho `Map<double, ...>` (`const_map_key_not_primitive_equality`); không import thừa `dart:ui`/`dart:typed_data` khi đã import `package:flutter/foundation.dart` hay `package:flutter/services.dart`.

5. **Kiểm soát chất lượng & Luồng CI tiết kiệm thời gian:**
   - Đọc `.agent/codex_report.md`, kiểm tra `git status` và `git diff` từng dòng (import, type, null-safety, chữ ký caller/test).
   - Mỗi mã lỗi commit 1 commit riêng theo Conventional Commits (`perf(...): ...` / `fix(...): ...` / `test(...): ...`).
   - Khi vá lỗi CI vòng 2/3, **chỉ chạy analyze + test** (nhánh `perf/*`, `feat/*`, `fix/*` tự chạy nhanh không build APK/EXE, hoặc `workflow_dispatch` truyền `test_path`); chỉ chạy full build Windows EXE + Android Release APK đúng 1 lần cuối sau khi analyze & toàn bộ test xanh 100%.
