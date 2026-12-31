## Tóm tắt thay đổi
- ...

## Kiểm tra tuân thủ kiến trúc
- [ ] Không hardcode tên miền web truyện thật trong `lib/` hoặc `sources/`.
- [ ] Không lưu/log API Key hay Cookie vào SQLite, file sao lưu, console.
- [ ] `replace_rules` không sửa đè `chapter_raw` / `translations`.
- [ ] Mọi dependency mới (nếu có) tương thích GNU GPL-3.0.
- [ ] Đã bổ sung unit/widget test và vượt qua `flutter analyze` + `flutter test`.
