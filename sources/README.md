# Mẫu cấu trúc Kho nguồn (RFC `example.invalid`)

Thư mục này **chỉ chứa tệp ví dụ cấu trúc** (`example-index.json`) dùng tên miền giả định chuẩn RFC 2606 (`*.invalid`) để minh họa schema và chạy unit test parser.

> **Tuân thủ `DISCLAIMER.md` & GPL-3.0:** Kho mã nguồn chính **không tích hợp sẵn bất kỳ tên miền web truyện thực tế nào** (cả trong `lib/` lẫn trong `sources/`). Người dùng tự tạo hoặc nhập kho nguồn công khai bên ngoài theo ý muốn.

## Cách nạp kho nguồn của riêng bạn vào ứng dụng
1. Mở app → **Cài Đặt** → **Quản lý kho nguồn** (hoặc biểu tượng nguồn ở tab **Khám Phá**).
2. Chọn một trong hai cách:
   - **URL Index:** dán URL tệp JSON kho nguồn bên ngoài của bạn.
   - **Dán JSON:** dán trực tiếp nội dung JSON nguồn tuân thủ [SOURCE_RULE_SCHEMA.md](../docs/SOURCE_RULE_SCHEMA.md).

## Quy chuẩn kiểm chứng
- Mọi mẫu trong `sources/` đều phải dùng tên miền `.invalid` / `example.com` và vượt qua [sample_sources_test.dart](../test/core/source/sample_sources_test.dart).
- Không commit tên miền web truyện thật hay nội dung truyện có bản quyền vào kho mã nguồn chính.
