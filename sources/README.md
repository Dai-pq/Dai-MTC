# Kho nguồn mẫu (ngoài `lib/`)

Thư mục này chứa file rule JSON mẫu (`sample-index.json`) tách hoàn toàn khỏi mã nguồn ứng dụng (`lib/`).
Ứng dụng OpenNovelAI **không hardcode bất kỳ tên miền web truyện nào trong `lib/`**.

## Cách nạp vào ứng dụng
1. Mở app → **Cài Đặt** → **Quản lý kho nguồn** (hoặc biểu tượng nguồn ở tab **Khám Phá**).
2. Chọn một trong hai cách:
   - **Nạp từ URL ngoài:** dán URL raw của file JSON (ví dụ: `https://raw.githubusercontent.com/Dai-pq/Dai-MTC/main/sources/sample-index.json`, hoặc bất kỳ kho nguồn cộng đồng nào khác).
   - **Import cục bộ:** dán trực tiếp nội dung JSON từ `sample-index.json`.

> Sau này có thể tách thư mục `sources/` sang một repository riêng mà không cần sửa logic loader trong `lib/`.

## Quy chuẩn kiểm chứng
- Mọi nguồn đều tuân thủ [SOURCE_RULE_SCHEMA.md](../docs/SOURCE_RULE_SCHEMA.md).
- Không commit nội dung truyện có bản quyền vào repo; các bài test trong `test/core/source/sample_sources_test.dart` chỉ chạy trên HTML fixture giả lập trong `test/fixtures/`.
