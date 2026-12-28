# Test Fixtures (`test/fixtures/`)

Chỉ lưu **khung DOM đại diện** và **văn bản mẫu ngắn giả lập** (không commit chương truyện có bản quyền).

1. `vn_truyenfull_style/`: Mẫu HTML UTF-8 kiểu `truyenfull.live` (trang chi tiết + mục lục + chương 1).
2. `cn_biquge_gbk_style/`: Mẫu HTML mã hóa **GBK / GB18030** kiểu `biquge`/`piaotia`, mô phỏng chương chia 2 trang con (`part1` → `part2`) kèm dòng quảng cáo rác.
3. `cn_utf8_alt_style/`: Mẫu HTML UTF-8 cấu trúc DOM khác (mô phỏng nhóm trang như `69shuba` bị Cloudflare 403 trên mạng kiểm thử — lý do: HTTP 403 `cf-mitigated: challenge`, không vượt tự động).
