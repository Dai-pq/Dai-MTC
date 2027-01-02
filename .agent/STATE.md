# STATE — Trạng thái dự án Dai-MTC

> Cập nhật: `2027-01-02` · Single source of truth ngắn gọn cho mọi phiên mới.

## [Đã xong]
- **Toàn bộ GĐ 0 → GĐ 16 + QA Hardening + PERF Đợt 1 & 2 + Bộ lọc Offline QuickTranslator + Chặng 1 & Chặng 2 (`main` `3dfac68`):** Full CI [`53303994709`](https://github.com/Dai-pq/Dai-MTC/actions/runs/53303994709) XANH 100% (`585/585` tests, Android `arm64-v8a` APK `12.07 MB` zip + symbols `1.22 MB`, Windows EXE `16.20 MB`).
- **Chặng 3 — Hoàn thiện toàn bộ `#1 → #9` trước khi test Android thật (`feat/stage-3-offline-pro-and-prep`, rẽ từ `main` `3dfac68`):**
  - `#1` `OfflineDictManagerScreen` (`/settings/offline-dict`): quản lý 4 tab `Names`/`Luật Nhân`/`VietPhrase`/`Hán-Việt`, tìm kiếm, thêm/sửa/xóa từng mục + hộp **Thử dịch trực tiếp (M1/M2/M3)** + tối ưu ngưỡng `Isolate.run` (`>= 64 KB`).
  - `#2` `AiAutoParser.detectExploreSectionFromHtml`: tự dò danh mục Khám Phá / Xếp Hạng (0 API) ngay trong `_EditSourceDialog` (`hot`/`new`/`completed`/`rank_hot`).
  - `#3` `SimpleZipReader.encodeFiles` + `VietPhraseDictionaryStore.exportZipToFile`: đóng gói & xuất/nhập vòng tròn gói từ điển cá nhân `.zip` giữa Windows ↔ Android.
  - `#4` `DiagnosticsLogScreen` (`/settings/diagnostics`): xem & sao chép 50 dòng lỗi `AppErrorBuffer` gần nhất (đã lọc secret) ngay trong Cài Đặt.
  - `#5` Vá 2 nợ P2: `PERF-09` CAS race guard cho `render_cache` & `PERF-10` `Expando` detach sub-token chống tích lũy listener `CancelToken`.
  - `#6` Ảo hóa cuộn dọc `ReaderScreen` bằng `CustomScrollView + SliverList.builder` (`PERF-02`), kiểm chứng trên chương 400 đoạn.
  - `#7` Mở rộng & chạy PASS thật **Windows E2E (`-d windows`)** cho `SliverList` Reader, Nhật ký lỗi, Sửa nguồn + Thử tìm kiếm ngay + Tự dò danh mục `/hot/`.
  - `#8` Tạo script 1 lệnh `tools/adb_smoke.ps1` (an toàn chỉ chạm `com.opennovelai.open_novel_ai`, có timeout) & thêm `applicationIdSuffix = ".profile"` trong `android/app/build.gradle.kts`.
  - `#9` Đồng bộ `docs/ROADMAP.md`, `docs/PERF_REVIEW.md`, `.agent/STATE.md`, `.agent/HANDOFF.md`.

## [Đang làm]
- Chờ chốt full unit/widget test + fast CI cho `feat/stage-3-offline-pro-and-prep`, sau đó chờ người dùng duyệt merge vào `main` và cắm điện thoại chạy `tools/adb_smoke.ps1`.

## [Tiếp theo]
1. Merge `feat/stage-3-offline-pro-and-prep` vào `main` để xuất bản APK `arm64-v8a` & Windows EXE mới nhất.
2. Khi điện thoại Android rảnh: chạy `.\tools\adb_smoke.ps1 -RunId <CI_RUN_ID>` để smoke test thật, rồi chốt nâng `pubspec.yaml` lên `0.5.0+6` và gắn tag phát hành `v0.5.0`.
