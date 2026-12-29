# Source Rule Schema v1 (`docs/SOURCE_RULE_SCHEMA.md`)

Chuẩn khai báo rule JSON cho từng nguồn truyện trong OpenNovelAI.
**Nguyên tắc:** Không hardcode tên miền web truyện trong `lib/`. Mọi nguồn đều được nạp qua `SourceRepoManager` (URL ngoài hoặc import JSON cục bộ) và ánh xạ bằng schema này.

## 1. Cấu trúc bản ghi nguồn trong Source Index JSON

```json
{
  "repo_name": "Tên kho nguồn",
  "sources": [
    {
      "id": "unique_source_id",
      "name": "Tên hiển thị",
      "base_url": "https://example.invalid",
      "mirror_urls": ["https://mirror.example.invalid"],
      "lang": "vi",
      "type": "rule",
      "charset": "utf-8",
      "headers": {},
      "requires_webview_cookie": false,
      "timeout_ms": 15000,
      "version": 1,
      "rule": {
        "schema_version": 1,
        "search": { ... },
        "explore": {
          "featured": { ... },
          "latest": { ... },
          "rank_views": { ... },
          "rank_votes": { ... },
          "rank_completed": { ... }
        },
        "detail": { ... },
        "toc": { ... },
        "chapter": { ... }
      }
    }
  ]
}
```

## 2. Chi tiết các khối trong `rule`

| Khối | Bắt buộc | Trường chính | Ghi chú |
|---|---|---|---|
| `schema_version` | Có (`1`) | `int` | Phiên bản schema (hiện tại `1`) |
| `search` | Tùy chọn | `url_template` (chứa `{query}`), `method` (`GET`), `query_encoding` (`utf-8`\|`gbk`), `item_selector`, `title_selector`, `url_selector`, `author_selector`, `cover_selector`, `cover_attr`, `genre_selector`, `latest_chapter_selector` | Thiếu khối này → nguồn không tham gia tìm kiếm |
| `explore` | Tùy chọn | Map `section` → `BookListSectionRule` (`url`, `item_selector`, `title_selector`, `url_selector`, `author_selector`, `cover_selector`, `cover_attr`, `genre_selector`, `status_selector`, `rating_selector`, `latest_chapter_selector`) | Section chuẩn: `featured`, `latest`, `rank_views`, `rank_votes`, `rank_completed`. Chỉ lấy metadata (0 token AI) |
| `detail` | Có | `title_selector` (bắt buộc), `author_selector`, `status_selector`, `intro_selector`, `cover_selector`, `cover_attr`, `genre_selector`, `completed_keywords`, `toc_url_selector` | `toc_url_selector`: dùng khi trang chi tiết dẫn link sang trang mục lục riêng |
| `toc` | Có | `item_selector` (bắt buộc), `next_page_selector`, `max_pages` (1–200, mặc định 50), `reverse` (`false`) | Mỗi chương định danh bằng `UNIQUE(book_id, url)` |
| `chapter` | Có | `content_selector` (bắt buộc), `remove_selectors[]`, `next_page_selector`, `next_page_text_contains`, `max_pages` (1–30, mặc định 10), `ad_line_patterns[]` | `next_page_text_contains`: tránh nuốt nhầm "Chương sau" khi phân trang nội dung |

## 3. Lưu ý mã hóa & chống lỗi
- `charset`: `auto` | `utf-8` | `gb18030` | `gbk` | `gb2312`. Nguồn Trung nên đặt `gb18030` hoặc `auto`.
- `query_encoding`: khi nguồn tìm kiếm yêu cầu GBK percent-encoding (vd `%D0%DE%CF%C9`), đặt `"gbk"`.
- `cover_attr`: nếu không chỉ định, parser ưu tiên `data-src` → `data-original` → `src`.
