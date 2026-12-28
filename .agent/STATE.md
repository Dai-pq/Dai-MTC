# STATE — Trạng thái dự án Dai-MTC

## [Đã xong]
- Khởi tạo Git repo và cấu hình remote `https://github.com/Dai-pq/Dai-MTC.git`
- Khóa đặc tả `docs/SPEC.md` (ghi nhận 4 quyết định + 6 chốt P0 + Mục 3 Novel Fever)
- Thiết lập hạ tầng `.agent/` (`RULES.md`, `TOKEN_POLICY.md`, `STATE.md`, `HANDOFF.md`, `EVAL_LOG.md`)

## [Đang làm]
- GĐ 0: Tạo `LICENSE` (GPL-3.0), `DISCLAIMER.md`, `AGENTS.md`, `.gitignore`, `.github/workflows/build-release.yml`

## [Tiếp theo]
- GĐ 1: Khởi tạo khung Flutter (`pubspec.yaml`, Drift schema v1, Riverpod, GoRouter, Theme, `TranslationEngine`)
- GĐ 2 (MVP-1): `test/fixtures/` (VN + 2 CN), Source Engine (GB18030 + HTML), Novel Fever Shelf Importer (`pending_match`), UI lõi + Unit Tests

## Backlog (P1/P2)
- P1: Cài Flutter SDK cục bộ hoặc kiểm chứng CI trên GitHub Actions ngay sau khi push GĐ 1
- P1: Bộ khớp `whole_word` Unicode tiếng Việt trong `Isolate` (GĐ 3)
- P2: Keystore cố định trong GitHub Secrets để ký APK cập nhật đè
