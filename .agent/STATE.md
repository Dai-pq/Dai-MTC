# STATE — Trạng thái dự án Dai-MTC

> Cập nhật: `2027-01-01` · Single source of truth ngắn gọn cho mọi phiên mới.

## [Đã xong]
- **GĐ 0 → GĐ 16 (`v0.1.0-beta`, `v0.2.0`, RC `0.4.0+5`):** Hoàn tất trọn bộ tính năng cốt lõi (Tủ truyện, Khám phá, Xếp hạng, Tìm kiếm đa nguồn, Trình đọc Cuộn/Lật trang/Song ngữ/Auto-scroll, AI Dịch 3 tầng + SSE + Batch -50% + Glossary khóa đại từ + Dịch lại đoạn, VietPhrase Offline, EPUB 3.0, AI Auto-Parser, Backup/Restore có WAL checkpoint, Windows WebView2 & Android CF WebView).
- **QA Hardening (PR #1 — 32/32 mã P0–P3):** Đã merge vào `main` (`10ead16`), CI xanh 100%.
- **PERF Batch 1 (`perf/batch-1` — 6 mục: `PERF-12`, `PERF-08` index/N+1 nâng `schemaVersion = 3`, `PERF-02` `ValueNotifier`/SSE throttle, `PERF-14` EPUB Isolate, `PERF-06` 14 controllers + shared `Dio`, `PERF-04`/`05`):** Đã merge `--no-ff` vào `main` tại **`a5a66c3`** (CI `53019330721` 413/413 PASS).
- **PERF Batch 2 (`perf/batch-2` — 9 mục: `PERF-09`, `PERF-16`, `PERF-10`, `PERF-03`, `PERF-01`, `PERF-08` keyset, `PERF-15`, `PERF-13`, `PERF-07` nhẹ + tách luồng CI nhanh/full):** HEAD `5334a6f` (17 commit trên `main`), CI full build [`53138918624`](https://github.com/Dai-pq/Dai-MTC/actions/runs/53138918624) XANH 100% (`547/547` tests, Windows E2E + EXE ✓, Android Release APK ✓); đã cài đè `adb install -r` kiểm chứng trên `YPQS6PI7JBCY4LHE` (cold start `1347 ms`, `TOTAL PSS 142.9 MB`, 0 crash/`wakelock_plus`).
- **Rà soát tồn đọng & nút thắt CI/Workflow:** Ghi chi tiết kèm giải pháp tại [docs/ISSUES_AND_WORKFLOW_OPTIMIZATION.md](../docs/ISSUES_AND_WORKFLOW_OPTIMIZATION.md).

## [Đang làm]
- Chờ chốt phương án ưu tiên từ người dùng giữa: (1) Merge `perf/batch-2` vào `main` + tối ưu tiếp CI (`dart_test.yaml` timeout 60s, Gradle cache, tách artifact `arm64`), (2) Thử mở khóa `dart.exe analyze` cục bộ, (3) Đóng kiểm chứng phần cứng còn thiếu & phát hành tag mới.

## [Tiếp theo]
1. Merge `perf/batch-2` vào `main` để kích hoạt `ci.yml` mới (`test_path`) trên nhánh mặc định.
2. Áp dụng gói tối ưu tốc độ CI & cục bộ trong `docs/ISSUES_AND_WORKFLOW_OPTIMIZATION.md` (Phần 2–3).
3. Triển khai các mục hiệu năng/sản phẩm còn lại (`PERF-06` VietPhrase cache, `PERF-08` EPUB bulk JOIN, `PERF-17`, dịch metadata cache DB) sau khi người dùng duyệt.
