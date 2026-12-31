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
   - Ghi đặc tả chi tiết vào `.agent/codex_task.md` (mã lỗi, file được sửa, file cấm chạm, yêu cầu test tái hiện, tiêu chí pass).
   - **Sửa code:**
     ```powershell
     codex exec --sandbox workspace-write -o .agent/codex_report.md "Đọc .agent/codex_task.md và thực hiện đúng yêu cầu bên trong."
     ```
     (Chỉ đổi sang `--approve-for-me` nếu bị chặn quyền ghi sandbox trong workspace.)
   - **Rà tĩnh / Review cuối mỗi Wave & trước khi push CI:**
     ```powershell
     codex exec --ephemeral --sandbox read-only -o .agent/codex_report.md "Đọc .agent/codex_task.md và thực hiện đúng yêu cầu bên trong."
     ```

3. **Giới hạn bắt buộc cho Codex Worker:**
   - **Cấm chạy** `flutter test`, `flutter analyze`, `flutter build`, `dart` cục bộ (SDK cục bộ tại `E:\sdks\flutter` treo `flutter_tools.snapshot`).
   - **Cấm** `git commit`, `git push`, `git tag`, `git checkout`, hay thay đổi `schemaVersion` SQLite (giữ nguyên `schemaVersion = 2`).
   - **Tuân thủ** `analysis_options.yaml` (`prefer_const_constructors`, `prefer_final_locals`, `avoid_print`, `unawaited_futures`) và `.agent/RULES.md` (không hardcode tên miền web truyện, không log API Key/Cookie, chỉ dùng dependency đã có trong `pubspec.yaml`).

4. **Kiểm soát chất lượng sau mỗi lượt Codex:**
   - Đọc `.agent/codex_report.md`, kiểm tra `git status` và `git diff` từng dòng (import, type, null-safety, chữ ký caller/test).
   - Mỗi mã lỗi commit 1 commit riêng theo Conventional Commits (`fix(qa): ...` / `test(qa): ...`).
   - Chỉ `git push` 1 lần duy nhất sau khi hoàn tất toàn bộ 4 Wave và lượt rà tĩnh tổng thể.
