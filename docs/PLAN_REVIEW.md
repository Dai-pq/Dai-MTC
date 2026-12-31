# Báo Cáo Rà Soát & Phản Biện Kế Hoạch — App Đọc Truyện & Dịch AI

> **Vai trò:** Senior Technical Architect & QA Reviewer
> **Đầu vào đã đối chiếu:**
> - Đặc tả gốc: `Dac_Ta_Y_Tuong_App_Doc_Truyen_AI_v1.0.docx` (Mục 1–3)
> - Kế hoạch & đánh giá v1: `danh_gia_va_ke_hoach.md`
> - Dữ liệu thực tế từ Novel Fever (`com.novelfever.app.android`): 15 ảnh chụp (`nf_screens/*.png`), XML UI hierarchy (`nf_capture/*.xml`), bản ánh xạ `muc3_anh_xa_novel_fever.md`
> - Kết quả chạy probe thực tế (`scratch/source_probe.py`, `scratch/source_probe_2.py`) với độ trễ 1,5s/request
> - Trạng thái workspace `e:\project\Dai-MTC`: thư mục rỗng, chưa có mã nguồn.

---

## 1. Tóm tắt đánh giá

**Mức độ sẵn sàng để bắt đầu code: `Cần sửa nhẹ` (Chưa nên code ngay trước khi vá 6 điểm P0 bên dưới).**

**Điểm mạnh đã được thực tế xác nhận:**
- Chọn **Flutter + Drift** là chính xác — Novel Fever gốc thực tế cũng là app Flutter (`com.example.novelfeverx.MainActivity`), nên tái hiện UX mượt (SliverAppBar, TabBar, BottomSheet, cuộn dọc) là hoàn toàn khả thi.
- Các quyết định bạn vừa chốt (**GPL-3.0**, **người dùng tự thêm kho nguồn**, **tự viết bằng Flutter**) giải quyết dứt điểm rủi ro pháp lý lớn nhất và phù hợp hoàn toàn với giấy phép của hệ sinh thái Flutter (BSD/MIT/Apache-2.0 đều tương thích GPL-3.0).

**Lý do phải vá trước khi code:**
Dữ liệu đo thật từ Novel Fever và probe nguồn thực tế làm lộ ra **6 lỗ hổng P0** mà nếu code theo đặc tả hiện tại sẽ gãy ngay ở bản đầu: lệch số chương chi tiết/TOC, chương tách `(1/2)`–`(2/2)` gây đụng khóa, chương dài 5.797 chữ Hán vượt trần output token nếu không chia nhỏ, nguồn Việt hay timeout/đổi miền nhưng chưa có `mirror_urls`, phát hiện Cloudflare bị dương tính giả trên HTTP 200, và chưa có đường chuyển kệ sách từ app cũ (`metruyencv.com` web đã đóng với tiêu đề `"Tạm biệt!"`).

---

## 2. Kết quả test lại lấy dữ liệu thực tế

| Nguồn / Test case | Kết quả | Bằng chứng / Vấn đề gặp phải | Cách xử lý trong kiến trúc |
|---|---|---|---|
| **Novel Fever (Android)** — Chi tiết vs Mục lục (`Có Tiên Thì Có Danh`) | ⚠️ Lệch dữ liệu | `s11_book_detail.xml` & `s14_reader_overlay.xml` báo **157 chương**, nhưng `s12_toc.xml` báo **`Số chương (156)`**. | Không dùng mỗi `total_chapters` để kiểm tra chương mới; dùng tổ hợp `(latest_chapter_url, latest_chapter_title, updated_at, total_chapters)`. |
| **Novel Fever (Android)** — Cấu trúc TOC & Tên chương | ⚠️ Dữ liệu bẩn/tách | `s12_toc.xml`: **11/14 chương** bị tách `(1/2)`, `(2/2)`; **7/14 chương** dính rác cảm ơn (`cảm tạ "..." đại lão minh chủ`). | Khóa duy nhất của chương phải là `(book_id, url)` hoặc `idx` tuần tự — **tuyệt đối không** parse số chương từ tiêu đề làm khóa chính. |
| **Novel Fever (Android)** — Độ dài chương thật | ⚠️ Chương rất dài | `s13_reader_clean.xml` mới chỉ là **nửa chương `(1/2)`** nhưng đã dài **6.887 ký tự / 1.510 từ / 58 đoạn** (1 chương đủ ≈ ~13–14k ký tự Việt). | Bắt buộc chia nhỏ (chunk) chương dài trước khi dịch; không ước lượng chi phí theo giả định chương ngắn 1.000 từ. |
| **VN: `metruyencv.com`** (web cùng hệ Novel Fever) | ❌ Đã đóng | HTTP 200 (23 KB), `<title>Tạm biệt!</title>`, `server: cloudflare`. | Xác nhận app cũ sắp/đã ngừng; ưu tiên **chức năng xuất/nhập kệ sách** (hoặc nhập nhanh từ ảnh/danh sách tên truyện) ở MVP-1. |
| **VN: `truyenfull.vision`** | ❌ Timeout | SSL handshake timeout sau 12,5s (chặn ISP / đổi miền phổ biến tại VN). | Bắt buộc hỗ trợ `mirror_urls[]` + cơ chế **tự chuyển mirror** và **DNS-over-HTTPS (DoH)** trong HTTP client. |
| **VN: `truyen.tangthuvien.net`** | ❌ Timeout | Read timeout sau 12,4s. | Như trên + thêm cấu hình timeout/retry theo từng nguồn và nút "Kiểm tra sức khỏe nguồn". |
| **CN: `www.piaotia.com`** (Home → Detail → TOC → Ch.1 → Cover) | ✅ Lấy được (nhiều bẫy) | - **Bảng mã:** Home/Detail/TOC là `gbk`, Ch.1 là **`gb2312`**.<br>- **TOC nặng:** `index.html` dài **211 KB / 2.694 chương**; Detail chỉ **24 KB**.<br>- **Ch.1:** **5.797 chữ Hán** + có quảng cáo rác (`飘天文学`).<br>- **Chương cuối trên Detail:** `"新书《天域苍穹》已发！..."` (thông báo tác giả, không phải chương truyện).<br>- **Cover hotlink:** HTTP 200 (21,5 KB) cả có lẫn không có `Referer`.<br>- **Bẫy Cloudflare:** HTTP 200 vẫn chứa chuỗi `challenge-platform` (beacon). | - Luôn giải mã bằng `GB18030` (tập cha của GBK/GB2312).<br>- Check chương mới chỉ tải **Detail (24 KB)**, không tải TOC (211 KB).<br>- Lọc/đánh dấu chương thông báo tác giả.<br>- Phát hiện Cloudflare bằng `status ∈ {403, 503}` + `cf-mitigated: challenge` / `<title>Just a moment...</title>` (không regex chuỗi trên HTTP 200). |
| **CN: `www.69shuba.com`** | ❌ Bị Cloudflare chặn | HTTP **403**, header `cf-mitigated: challenge`, `<title>Just a moment...</title>`. | Mở WebView hiển thị để **người dùng tự bấm xác minh**, lưu `cf_clearance` + đúng `User-Agent` vào `cookie_jar` dùng chung với `dio`. |
| **Ảnh bìa chặn hotlink / SPA render JS / Mã hóa font chống cào** | `CHƯA KIỂM CHỨNG` | Các nguồn VN bị timeout ở mạng test; chưa có nguồn SPA/font-obfuscate chạy qua. | Bạn tự kiểm chứng bằng cách chọn 2–3 nguồn VN/CN thực tế bạn hay đọc (qua mạng/DNS máy bạn) để chạy lại `source_probe.py` và lưu làm `test/fixtures/`. |
| **Chất lượng dịch AI thực tế & tốc độ Batch API** | `CHƯA KIỂM CHỨNG` | Chưa có API Key AI trong môi trường test. | Ở đầu GĐ 4, chạy bộ test hồi quy trên **3 chương mẫu thật** (gồm Ch.1 `piaotia.com` 5.797 chữ Hán) để đo tỷ lệ lỗi xưng hô, cắt cụt và chi phí thực. |

---

## 3. Danh sách lỗi & lỗ hổng kế hoạch (7 khía cạnh)

### Mức P0 — Chặn, phải sửa trước khi code

| # | Khía cạnh | Vấn đề | Ảnh hưởng | Đề xuất sửa cụ thể |
|---|---|---|---|---|
| **P0-1** | **Dịch AI & Token** | Chương CN thực tế có thể dài tới **5.797 chữ Hán** (`piaotia.com`), dịch sang tiếng Việt lên tới **~8.500–9.500 output tokens**, vượt giới hạn `max_output_tokens` (8.192 ở nhiều model) và làm **gãy/cắt cụt JSON Structured Output** (Mục 2.2). | Cắt mất cuối chương, lỗi parse JSON, tốn tiền dịch lại toàn chương. | 1) Hạ ngưỡng **chia nhỏ (chunk)** xuống **≤ 2.500–3.000 chữ Hán/lần gọi** (theo ranh giới đoạn).<br>2) **Bỏ JSON bao toàn văn bản**, thay bằng định dạng đánh số `[1] ... [n]` + khối `<<<META` nhỏ ở cuối (vừa stream được, vừa kiểm tra khớp số đoạn). |
| **P0-2** | **Nguồn & Mạng** | Đặc tả chỉ lưu 1 `base_url` cho mỗi nguồn và chưa có cơ chế chống chặn miền/timeout (2/3 nguồn VN test bị timeout; `69shuba` chặn 403 Cloudflare; `piaotia` dùng `gbk` lẫn `gb2312`). | Người dùng tại VN mở nguồn Việt hay báo lỗi mạng; nguồn CN hay lỗi font chữ hoặc 403. | Bổ sung vào schema `sources`: `mirror_urls[]`, `charset` (`auto`/`gb18030`/`utf-8`), `headers_json` (gồm `Referer` cho ảnh bìa), `requires_webview_cookie`, `timeout_ms`. Thêm **DoH** tùy chọn + tự động thử `mirror_urls`. Sửa điều kiện nhận diện Cloudflare (chỉ kích hoạt khi 403/503). |
| **P0-3** | **Schema SQLite** | Thiếu cơ chế chống trùng chương khi TOC có `(1/2)`, `(2/2)` (`s12_toc.xml`), thiếu `source_chapter_url` làm khóa duy nhất, thiếu trạng thái chương bị sửa/cập nhật lại trên nguồn gốc, và chưa tách `books` khỏi `reading_progress` khi người dùng **đổi nguồn cho cùng 1 truyện**. | Đè mất nửa chương, mất tiến độ đọc khi nguồn cũ chết phải đổi nguồn. | Đặt `UNIQUE(book_id, url)` trên `chapters`; lưu `raw_hash` (SHA-256) để phát hiện nội dung nguồn thay đổi; thêm cột `content_status` (`empty`/`raw`/`translated`/`stale`) và giữ `book_identity_key` (tên chuẩn hóa + tác giả) để hỗ trợ đổi nguồn giữ nguyên tiến độ. |
| **P0-4** | **Chính sách Khám phá** | Đặc tả gốc (Mục 1 #7 & 2.5) đòi tải sẵn 10 đề cử + 5/thể loại × 3 chương (~255 chương = ~425 request) ngay khi mở app. | Bị nguồn chặn IP/429 ngay lần mở đầu; nếu lỡ bật dịch ngầm sẽ đốt ~2 triệu token ngay lập tức. | **Khóa cứng luật:** Trang Khám phá **chỉ tải metadata** (cache 6–24h). 3 chương đầu chỉ tải bản gốc (`raw`) khi người dùng mở **Chi tiết truyện** hoặc bấm nút chủ động; AI chỉ dịch khi mở đọc hoặc vào hàng đợi treo máy có đặt trần ngân sách. |
| **P0-5** | **Chạy nền & Treo máy** | Đặc tả (2.6) dùng Foreground Service chung chung, chưa tính giới hạn **6 giờ / 24 giờ của `dataSync` trên Android 15** (quá hạn sẽ bị hệ điều hành crash app với `RemoteServiceException`), chưa có `onTimeout` và chưa xử lý cơ chế diệt app nền của MIUI/ColorOS (máy test thực tế đang chạy MIUI!). | Treo máy qua đêm bị crash hoặc bị MIUI giết tiến trình giữa chừng. | Bắt buộc cài `onTimeout` dừng sạch + lưu checkpoint từng chương vào `download_queue` để resume; dùng **User-Initiated Data Transfer Job** (Android 14+); thêm màn hướng dẫn tắt tối ưu pin cho MIUI/ColorOS/FuntouchOS. |
| **P0-6** | **Bản quyền & Asset** | Novel Fever dùng font thương mại (`Avenir Next`, `Bookerly`, `Helvetica`, `Arial`, `Palation` trong `s15b_reader_settings_scroll.xml`) và có logo/tên thương hiệu riêng. | Vi phạm bản quyền font & nhãn hiệu khi phát hành mã nguồn mở GPL-3.0. | Thay toàn bộ 7 font bằng **font mã nguồn mở SIL OFL 1.1 hỗ trợ tiếng Việt đầy đủ** (`Noto Sans`, `Noto Serif`, `Literata`, `Lora`, `Merriweather`, `Inter`, `Roboto`). Không sao chép icon/asset/tên Novel Fever. |

### Mức P1 — Nên sửa sớm (trước hoặc trong GĐ 1–3)

| # | Khía cạnh | Vấn đề | Ảnh hưởng | Đề xuất sửa cụ thể |
|---|---|---|---|---|
| **P1-1** | **UI/UX thực tế** | Kế hoạch chưa có **4 thành phần thực tế rất quan trọng** của Novel Fever: (a) màn **Sắp xếp tủ truyện** (`s10b_shelf_gear`), (b) khối **Mới nhất** có dải thumbnail chọn nhanh (`s03_explore_loaded`), (c) **Bộ lọc nâng cao 7 nhóm chip** dạng Bottom Sheet (`s09_advanced_filter`), (d) **Tự động cuộn (`Tự động`)** & **Thanh nổi `Đọc`** ở Chi tiết truyện (`s11`, `s14`). | Người dùng từ app cũ sang thấy hụt trải nghiệm quen thuộc. | Bổ sung cả 4 mục vào `docs/spec/50-ui-screens.md` (giữ đúng bố cục, bỏ phần thương mại). |
| **P1-2** | **Thay thế chữ lỗi** | Tiếng Việt có dấu và từ ghép: `\b` trong Regex Dart **không nhận diện đúng ranh giới từ Unicode có dấu** (ví dụ `\bvi\b` có thể khớp sai quanh ký tự `ệ`, `ì`, `ư`). Ngoài ra, xung đột giữa `replace_rules` (`global` vs `book`) và `Glossary` chưa định rõ thứ tự. | Sửa hỏng hàng loạt từ tiếng Việt; regex độc hại (ReDoS) treo UI thread. | Tự viết bộ khớp `whole_word` cho Unicode bằng lookaround `(?<![\p{L}\p{N}_])...(?![\p{L}\p{N}_])` (bật `unicode: true`); chạy thứ tự **`book` trước → `global` sau** (hoặc theo `priority` rõ ràng); chạy Preview/Apply trên `Isolate` có timeout 200ms/rule để chống ReDoS. |
| **P1-3** | **Glossary vs Hậu xử lý** | `Glossary` chưa có bước khởi tạo cho 3–5 chương đầu (dễ loạn tên ở đầu truyện); `Regex hậu xử lý` sửa `"tu 6" → "tu vi"` nếu viết lỏng dễ sửa nhầm câu có số thật (ví dụ `"tù 6 năm"` hoặc `"tủ 6 ngăn"`). | Loạn tên đầu truyện; sửa nhầm số thật trong truyện đô thị/khoa huyễn. | Thêm bước khởi tạo Glossary (quét tên riêng bằng model rẻ trên 3 chương đầu hoặc nhập từ điển VietPhrase offline); chỉ áp luật `"tu 6"` khi khớp chính xác `(?i)\btu\s+6\b` (có dấu đúng) + thêm chỉ thị trong System Prompt. |
| **P1-4** | **AI Auto-Parser** | Kế hoạch gửi HTML rút gọn cho AI sinh CSS Selector, nhưng gặp trang **SPA / render bằng JS** hoặc **AJAX TOC** (như nhiều web VN) thì HTML tĩnh sẽ rỗng phần nội dung/mục lục → AI sinh selector sai. | Auto-Parser thất bại im lặng hoặc tốn token vô ích. | Thêm bước tiền kiểm: phát hiện trang SPA (`<div id="__next">`, body text < 300 ký tự) → báo người dùng dùng WebView render DOM trước khi rút gọn, hoặc từ chối gọi AI sớm. Luôn chạy thử selector vừa sinh trên trang mẫu; tối đa 2 vòng tự sửa. |
| **P1-5** | **Chuyển dữ liệu app cũ** | Người dùng đang có nhiều truyện đọc dở trong Novel Fever (`s01_shelf_history.xml`: 372/1257, 910/913...) nhưng kế hoạch chưa có cách nhập nhanh sang app mới. | Người dùng phải tìm lại và đánh dấu tay hàng chục bộ truyện. | Thêm màn **Nhập nhanh kệ sách**: cho dán danh sách tên truyện (1 dòng/tên + số chương đang đọc) hoặc nhập từ file JSON/CSV để app tự tìm khớp trên các nguồn đã cài. |
| **P1-6** | **Phát hiện chương mới** | Trang Detail nguồn CN có thể trả `"新书已发"` (thông báo tác giả) làm `latest_chapter` (`piaotia.com`), hoặc số chương trên Detail lệch 1 với TOC (`s11` vs `s12`). | Báo chương mới giả hoặc bỏ sót chương mới. | Chuẩn hóa so sánh bằng hash của `(latest_chapter_title + total_chapters)` kèm bộ lọc regex loại tiêu đề thông báo (`请假|新书|感言|thông báo`). |

### Mức P2 — Cải thiện sau (GĐ 5–7)

| # | Khía cạnh | Vấn đề | Đề xuất |
|---|---|---|---|
| **P2-1** | **CI & Ký APK** | GitHub Actions build APK nếu không dùng **keystore cố định** (lưu trong GitHub Secrets) sẽ không cài đè cập nhật được trên Android; Windows nên đóng gói `.zip` portable + `.exe` installer (Inno Setup/MSIX). | Thêm hướng dẫn tạo keystore + cấu hình `build-release.yml` ký APK cố định từ GĐ 1. |
| **P2-2** | **Chia sẻ qua QR** | Mã QR chỉ chứa tối đa ~2–3 KB → không đủ chứa bộ Glossary hoặc Replace Rules lớn của truyện >1.000 chương. | QR chỉ dùng cho link repo nguồn hoặc bộ quy tắc nhỏ (<2 KB); bộ lớn dùng file `.json` / `.zip`. |
| **P2-3** | **Trình đọc & Tiện ích** | Chế độ Song ngữ (gốc/dịch từng đoạn), đổi nguồn giữ tiến độ, thống kê chi phí token theo từng truyện, xuất EPUB. | Xếp vào GĐ 6–7 sau khi lõi đọc & dịch ổn định. |

---

## 4. Ước lượng lại chi phí Token & Request (dựa trên chương thật)

**Cơ sở đo thực tế:**
- Chương trung bình nguồn Trung (chuẩn 3.000 chữ Hán): **~2.200 input tokens** (raw) + **~800 input tokens** (prompt + glossary + tóm tắt) = **~3.000 input tokens**; bản dịch tiếng Việt (~2.900 từ Việt × ~1,6 token/từ) ≈ **~4.700 output tokens**.
- Chương dài như `piaotia.com` Ch.1 (5.797 chữ Hán) hoặc chương đủ của Novel Fever (~13.700 ký tự Việt): **~5.500 input tokens** + **~8.800 output tokens** (phải chia 2 chunk).

| Kịch bản | Số HTTP Request | Input Tokens | Output Tokens | Tổng Tokens | Nhận xét & Cách tối ưu |
|---|---:|---:|---:|---:|---|
| **A1. Khám phá theo đặc tả cũ** (85 bộ × 3 chương = 255 chương, nguồn ngoại, tự dịch) | ~425 req | ~765k | ~1.200k | **~1,97M** | ❌ **Không khả thi:** dễ bị chặn IP + đốt ~2M token ngay lần mở đầu. |
| **A2. Khám phá sau khi sửa (P0-4)** (chỉ metadata + cache 6–24h; 3 chương đầu tải raw khi mở truyện) | ~10–15 req | **0** | **0** | **0** | ✅ Giảm **>95% request** và **100% token** lúc mở app. |
| **B1. Treo máy 100 chương (trung bình 3k chữ Hán)** — gọi trực tiếp, không cache, trả JSON | ~100 req | ~300k | ~520k (+10% JSON) | **~820k** | Chi phí output chiếm ~75–85% hóa đơn. |
| **B2. Treo máy 100 chương (tối ưu)** — bỏ JSON (`[1]..[n]`), cache prefix 90%, **Batch API (-50%)** | ~100 req | ~210k thường + ~90k cache (-90%) | ~470k (**giảm 50% Batch**) | **~770k** (giá quy đổi **giảm ~52–58%**) | ✅ Tiết kiệm thực tế lớn nhất; thêm tùy chọn model rẻ (`Flash-Lite` / `DeepSeek`) + trần ngân sách phiên. |
| **B3. Treo máy 100 chương dài** (cỡ Ch.1 `piaotia.com` ~5,8k chữ Hán, chia 2 chunk) | ~100 req | ~550k | ~880k | **~1,43M** | Bắt buộc hiển thị **ước tính token/chi phí** từ độ dài `raw_text` thực tế *trước* khi người dùng bấm "Bắt đầu treo máy". |

---

## 5. Bản đề xuất chỉnh sửa kế hoạch (Diff/Patch vào Đặc tả v1.0)

| Mục trong đặc tả | Hành động | Nội dung sửa cụ thể |
|---|---|---|
| **Mục 1 (#2, #6)** | **Sửa** | Chốt giấy phép **GPL-3.0**; không nhúng sẵn danh sách tên miền/kho nguồn trong app — người dùng tự thêm kho nguồn bằng link/QR (hoặc import file). |
| **Mục 1 (#7) & 2.5** | **Sửa (P0)** | Đổi chính sách Khám phá sang **chỉ tải metadata** (cache 6–24h). Tải sẵn tối đa 3 chương đầu (chỉ `raw_text`) khi người dùng mở Chi tiết truyện; chỉ dịch AI khi mở đọc hoặc treo máy. |
| **Mục 2.1** | **Bổ sung (P0)** | Thêm `mirror_urls[]`, `charset` (`gb18030`), `headers_json` (Referer), DoH tùy chọn, kiểm tra Cloudflare theo HTTP 403/503 + `cf-mitigated`. Đổi "WebView ẩn vượt Cloudflare" → **WebView hiển thị để người dùng tự xác minh** rồi lưu cookie. |
| **Mục 2.2** | **Sửa (P0)** | 1) Auto-Parser: Readability heuristic (0 token) → kiểm tra SPA → mới gửi DOM khung cho AI + tự chạy thử selector.<br>2) Gộp SSE + JSON thành **1 định dạng `[1]..[n]` + `<<<META`**, thêm **chunking cho chương > 2.500–3.000 chữ Hán**. |
| **Mục 2.3** | **Bổ sung (P1)** | Thêm bước khởi tạo Glossary (3 chương đầu / VietPhrase offline), Aho-Corasick lọc Glossary, sắp xếp prompt chuẩn prefix-caching, Batch API (-50%) cho treo máy, 1 adapter chuẩn OpenAI-compatible dùng chung. |
| **Mục 2.4** | **Bổ sung (P1)** | Ghi rõ cơ chế `whole_word` hỗ trợ Unicode tiếng Việt, thứ tự ưu tiên `book` → `global`, chạy Preview/Apply trong `Isolate` có timeout chống ReDoS, và giới hạn QR (<2 KB). |
| **Mục 2.6** | **Sửa (P0)** | Thêm xử lý giới hạn 6h/24h của Android 15 (`onTimeout` + UIDT Job), hướng dẫn tắt tối ưu pin MIUI/ColorOS, và thuật toán kiểm tra chương mới dựa trên `(latest_chapter_title, total_chapters)` + lọc tiêu đề thông báo tác giả. |
| **Mục 2.7** | **Bổ sung (P0/P2)** | Khóa bộ **7 font mở SIL OFL 1.1** (thay font thương mại của Novel Fever); thêm keystore cố định cho GitHub Actions; thêm **MVP-1 không cần AI** (thay app cũ sớm nhất + nhập nhanh kệ sách). |
| **Mục 3** | **Điền xong** | Gắn trực tiếp toàn bộ nội dung từ `muc3_anh_xa_novel_fever.md` vào `docs/spec/50-ui-screens.md` và `60-schema.md`. |

---

## 6. Câu hỏi cần bạn chốt trước khi khóa `SPEC.md` & bắt đầu code

1. **Nguồn kiểm thử thực tế (VN & CN):** Do mạng kiểm thử bị timeout với `truyenfull.vision` và `tangthuvien.net`, bạn đang đọc/muốn ưu tiên **2–3 trang nguồn cụ thể nào** (1 Việt, 1–2 Trung) để làm mẫu chuẩn cho `test/fixtures/` ở GĐ 2 và GĐ 4? *(Chỉ dùng cục bộ làm fixture test, không hardcode vào app).*
2. **Nhà cung cấp AI mặc định ở Onboarding:** Bạn muốn gợi ý mặc định **Gemini** (có gói miễn phí, hỗ trợ Batch -50% + Implicit Cache) hay **DeepSeek** (rẻ, dịch tiếng Trung rất tốt, tự cache)?
3. **Chế độ miễn phí không cần API Key (VietPhrase offline):** Có cần đưa vào ngay bản **v0.3** cùng lúc với dịch AI không, hay để sang **v0.5** để tập trung làm mượt dịch AI trước?
4. **Chuyển dữ liệu từ Novel Fever:** Kệ sách của bạn trong Novel Fever có khoảng bao nhiêu bộ? Bạn có muốn làm tính năng **nhập nhanh danh sách tên truyện + chương đang đọc** ngay trong MVP-1 (GĐ 2) không?

---

## 7. Phụ lục kiểm chứng giá API chính thức & Caching (`2026-12-31`)

> **Ngày tra cứu trực tiếp:** `2026-12-31` — đọc thẳng từ tài liệu chính thức (không qua nguồn trung gian):
> - Gemini Pricing: https://ai.google.dev/gemini-api/docs/pricing
> - Gemini Deprecations: https://ai.google.dev/gemini-api/docs/deprecations
> - Gemini Context Caching: https://ai.google.dev/gemini-api/docs/caching
> - Gemini Rate Limits: https://ai.google.dev/gemini-api/docs/rate-limits
> - DeepSeek Models & Pricing: https://api-docs.deepseek.com/quick_start/pricing

### 7.1. Bảng giá chính thức Gemini Developer API (`[Đã xác minh]` 2026-12-31)

| Model ID | Trạng thái & Gọi được cho người mới | Free Tier | Paid Standard (per 1M tok) | Paid Batch (per 1M tok) | Thay đổi từ `01/01/2027` |
|---|---|---|---|---|---|
| **`gemini-3.5-flash`** | **Đã ngừng (deprecated `19/05/2026`)**, tự động route sang `gemini-3.6-flash`. Không còn chọn trên AI Studio. | Route theo `3.6-flash` | Route theo `3.6-flash` | Route theo `3.6-flash` | Theo `3.6-flash` (`$1.50 / $7.50`). **Lưu ý breaking change:** `3.6-flash` âm thầm bỏ qua `temperature`/`top_p` trong dải hợp lệ! |
| **`gemini-3.6-flash`** | Đang hoạt động (đời trước của Flash), người mới gọi được. | Miễn phí (Standard; Batch: Không) | `$0.75` in / `$3.75` out (đến `31/12/2026`) | `$0.375` in / `$1.875` out (đến `31/12/2026`) | **`$1.50` in / `$7.50` out** (Standard); **`$0.75` / `$3.75`** (Batch). |
| **`gemini-3.8-flash`** | Đang hoạt động (Flash mới nhất), người mới gọi được. | Miễn phí (Standard; Batch: Không) | `$0.75` in / `$3.75` out (đến `31/12/2026`) | `$0.375` in / `$1.875` out (đến `31/12/2026`) | **`$1.50` in / `$7.50` out** (Standard); **`$0.75` / `$3.75`** (Batch). |
| **`gemini-3.5-flash-lite`** | **Đang hoạt động** (Google khuyến nghị cho *translation* & high-volume; `2.5-flash` tự route về đây từ `01/12/2026`). Người mới gọi được. | **Miễn phí (cả Standard lẫn Batch!)** | **`$0.30` in / `$2.50` out** | **`$0.15` in / `$1.25` out** | Không đổi giá công bố ở `01/01/2027`. |
| **`gemini-3.1-flash-lite`** | Deprecated `07/05/2026`, **ngừng hẳn `07/05/2027`** (nên dùng `3.5-flash-lite`). | Miễn phí (Standard & Batch) | `$0.25` in / `$1.50` out | `$0.125` in / `$0.75` out | Tắt dịch vụ `07/05/2027`. |
| **`gemini-2.5-flash-lite`** | **Không deprecated**, vẫn tiếp tục phục vụ. Người mới gọi được. | Miễn phí (Standard) | **`$0.10` in / `$0.40` out** | Có (theo bảng Batch) | Không đổi giá công bố. |

- **Lưu ý dữ liệu Free Tier (`[Đã xác minh]`):** Mọi model Gemini ở Free Tier đều có mục *Used to improve our products = Yes*; Paid Tier = *No*.
- **Sai lệch đã phát hiện trong code (`assets/model-catalog.json:9-11,17-19`):** File catalog hiện ghi nhầm giá của `gemini-2.5-flash-lite` (`$0.10/$0.40`) cho `gemini-3.5-flash` (lệch thực tế **7,5× đến 18,75×** từ `01/01/2027`) và `$0.15/$0.60` cho `gemini-3.8-flash` — **sẽ sửa ở Chặng A (`APK 0.2.1`)**, đồng thời đề xuất thêm **`gemini-3.5-flash-lite`** làm lựa chọn dịch tiết kiệm hàng đầu.

### 7.2. Bảng giá chính thức DeepSeek API (`[Đã xác minh]` 2026-12-31)

| Model ID (Backend) | Cache Hit Input (1M) | Cache Miss Input (1M) | Output (1M) | Ghi chú quan trọng |
|---|---|---|---|---|
| **`deepseek-flash`** (`DeepSeek-V4.1-Flash-1214`) | Off-Peak **`$0.003`** / Peak `$0.006` | Off-Peak **`$0.15`** / Peak `$0.30` | Off-Peak **`$0.60`** / Peak `$1.20` | **Mặc định bật Thinking Mode!** Khi dịch truyện cần kiểm tra tắt thinking nếu không muốn đốt thêm thinking tokens. |
| **`deepseek-v4-pro`** (`DeepSeek-V4-Pro-0813`) | Off-Peak **`$0.022`** / Peak `$0.044` | Off-Peak **`$0.66`** / Peak `$1.32` | Off-Peak **`$1.98`** / Peak `$3.96` | Hợp truyện dài cần giữ văn phong cao. |

- **Khung giờ Off-Peak (-50%, `[Đã xác minh]`):** Giờ Peak là `01:00–04:00` và `06:00–10:00 UTC` thứ Hai–thứ Sáu (trừ ngày lễ TQ), tức **`08:00–11:00` và `13:00–17:00` giờ Việt Nam (UTC+7)**. Buổi tối, ban đêm và cuối tuần tại VN là **100% Off-Peak**.
- **Sai lệch trong `assets/model-catalog.json:33-42`:** Đang ghi `$0.14 / $0.28` cho `deepseek-flash` (thực tế Off-Peak là `$0.15 / $0.60`, Peak `$0.30 / $1.20`) — sẽ sửa ở Chặng A.

### 7.3. Điều kiện Implicit Context Caching & Tính lại chi phí Metadata (`[Đã xác minh]`)

- **Gemini Implicit Caching (`https://ai.google.dev/gemini-api/docs/caching`):**
  - Ngưỡng tối thiểu: **4.096 input tokens** trên Gemini 3 (`3.6-flash`, `3.8-flash`) & Gemini 4; **2.048 input tokens** trên Gemini 2.5. Giảm 90% (Gemini 3) / 95% (Gemini 4), không phí lưu trữ.
  - **Hệ quả thực tế:** System Prompt dịch (~500–800 tokens) + 1 đoạn văn án (~200 tokens) **KHÔNG ĐẠT ngưỡng 4.096 tokens** → **0% Implicit Cache hit** trên Gemini cho các request ngắn/metadata và chương ngắn (< 4.096 input tokens). Không được quảng cáo giảm 90% tiền input cho dịch lẻ từng chương ngắn trên Gemini!
  - DeepSeek hỗ trợ disk-based prefix caching tự động (khối nhỏ từ 64 tokens, giảm tới ~98% trên `deepseek-flash` khi Cache Hit).
- **Tính lại chi phí dịch văn án theo yêu cầu (on-demand 1 bộ truyện ở Chặng B, không dùng cache):**
  - Ước lượng 1 lần bấm nút "Dịch giới thiệu": ~250 input tokens + ~300 output tokens.
  - Trên **`gemini-3.5-flash-lite` Free Tier:** **`$0.00`**.
  - Trên **`gemini-3.5-flash-lite` Paid:** `250 × $0.30/1M + 300 × $2.50/1M` ≈ **`$0.00083` / bộ** (100 bộ ≈ `$0.083`, ~2.100 VNĐ).
  - Trên **`gemini-3.8-flash` Paid (từ `01/01/2027`):** `250 × $1.50/1M + 300 × $7.50/1M` ≈ **`$0.00263` / bộ** (100 bộ ≈ `$0.263`, ~6.600 VNĐ).
  - Trên **`deepseek-flash` Off-Peak:** `250 × $0.15/1M + 300 × $0.60/1M` ≈ **`$0.00022` / bộ** (100 bộ ≈ `$0.022`, ~550 VNĐ).
  - **Dịch 1 chương trung bình (~3.000 input + ~4.700 output tokens, không cache):**
    - `gemini-3.5-flash-lite` Paid Standard: `~$0.0127`/chương (`Batch: ~$0.0063`/chương; **100 chương Batch ≈ `$0.63`**).
    - `gemini-3.8-flash` Paid Standard (từ `01/01/2027`): `~$0.0398`/chương (`Batch: ~$0.0199`/chương; **100 chương Batch ≈ `$1.99`**).
    - `deepseek-flash` Off-Peak (tắt thinking): `~$0.0033`/chương (**100 chương ≈ `$0.33`**).
