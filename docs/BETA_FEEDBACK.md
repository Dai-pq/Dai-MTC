# BETA FEEDBACK REPORT — OpenNovelAI `v0.1.0-beta` (GĐ 13)

> **Phương pháp kiểm thử:** **Synthetic / AI-driven QA** (kiểm thử mô phỏng toàn bộ hành trình người dùng mới trên thiết bị Android thật `YPQS6PI7JBCY4LHE` chạy bản ký cố định `v0.1.0-beta`, kết hợp rà soát trực tiếp trang GitHub Release và mã nguồn `lib/`).
> **Lưu ý trung thực:** Báo cáo này **không chứa số liệu tuyển người dùng thật (0/15 human beta testers)** theo quyết định bỏ qua bước chờ người thật của chủ dự án để tăng tốc sang GĐ 14 (`v0.2.0`).

- **Phiên bản kiểm thử:** `v0.1.0-beta` ([GitHub Release](https://github.com/Dai-pq/Dai-MTC/releases/tag/v0.1.0-beta) · CI `52930167903`, `OpenNovelAI-android-arm64-v8a.apk` `23.51 MB`, `versionCode=2001`, `apkSigningVersion=2`).
- **Ngày thực hiện:** 2026-12-31.

---

## 1. Xác minh nhanh các nâng cấp GĐ 12 trên `v0.1.0-beta` thật (Android)

| Hạng mục kiểm chứng | Kết quả trên máy thật | Bằng chứng đo thực tế |
|---|---|---|
| Cài đè `adb install -r` giữ dữ liệu & API Key | **PASS** | `firstInstallTime=14:36:08` giữ nguyên, `lastUpdateTime=15:17:32`; `Cài Đặt` giữ nguyên `Đã gắn API Key • gemini-3.5-flash`, `KEY_LEAK_COUNT=0`. |
| Dialog thêm nguồn mặc định `URL Index` | **PASS** | Mở dialog hiện `URL Index` trước `Dán JSON`. |
| Chi tiết truyện 3 tab thật (xóa tab `Ghi Chú`) | **PASS** | `Giới Thiệu (Tab 1 of 3)`, `D.S Chương (Tab 2 of 3)`, `Cấu hình Dịch (Tab 3 of 3)`, giữ `Đọc tiếp (Ch. 1)`. |
| Dialog ước tính token trước khi dịch hàng loạt | **PASS** | Hiện đủ `5 / 20 / 50 chương`, ước tính `Input ~60k / Output ~94k / Tổng ~154k token` + cảnh báo HTTP 429 Free Tier. |
| 3 font SIL OFL 1.1 nhúng thật & ẩn `Lật trang` | **PASS** | `HAS_LAT_TRANG=False`; danh sách font chỉ còn đúng 3 font nhúng `.ttf`: `Noto Serif`, `Literata`, `Noto Sans`. |

---

## 2. Đánh giá độ ma sát hành trình người dùng mới (Fresh-User E2E Friction Audit)

*Thang đo ma sát (UX Friction): `1/5` (mượt) → `5/5` (rất dễ bỏ cuộc với người đọc truyện không rành kỹ thuật).*

| Bước | Hành trình người dùng mới | Mức ma sát | Bằng chứng thực tế / Quan sát lỗi biên |
|---|---|---:|---|
| **B1** | Mở trang GitHub Release `v0.1.0-beta` & chọn tệp tải | **4 / 5** | Đo từ `gh release view v0.1.0-beta`: mô tả release chỉ dài **73 ký tự** (`**Full Changelog**: ...`), không giải thích sự khác biệt giữa `arm64-v8a.apk` vs `universal.apk`, không có hướng dẫn cài/vượt cảnh báo sideload/SmartScreen. |
| **B2** | Mở app lần đầu (Cold Start) | **5 / 5** | App rơi thẳng vào `Tủ Truyện` rỗng với nút duy nhất *"Nhập nhanh kệ sách Novel Fever"*. Người không dùng Novel Fever bị cụt luồng, sang `Khám Phá` và `Xếp Hạng` cũng trống trơn; thiếu thẻ hướng dẫn 2 bước hợp nhất (`1. Thêm nguồn` → `2. Gắn API Key`). |
| **B3** | Tìm & nạp JSON kho nguồn (+ thử URL sai / JSON hỏng) | **5 / 5** | 1) Do tách nguồn thật khỏi repo chính (tuân thủ DMCA), người mới không biết lấy JSON nguồn ở đâu; định dạng `SourceRule v1` mới chưa tương thích kho nguồn **Legado** rất phổ biến.<br>2) **Lỗi UX đo thực tế trên máy thật:** nhập URL sai (`not-a-url`) báo `Lỗi nhập nguồn: FormatException: URL kho nguồn...`; dán JSON hỏng báo thô **`Lỗi nhập nguồn: FormatException: Unexpected character (at character 1)\nbroken_json_text\n^`** (tiếng Anh kỹ thuật). |
| **B4** | Gắn Gemini API Key & `Kiểm tra kết nối` | **3.5 / 5** | Đã mượt hơn nhiều nhờ preset `gemini-3.5-flash`, nút `Kiểm tra kết nối` và cảnh báo quyền riêng tư Free Tier (`AiOnboardingScreen`), nhưng vẫn đòi người dùng tự mở trình duyệt vào Google AI Studio tạo key (chưa có nút mở thẳng trang lấy key kèm hướng dẫn 3 dòng). |
| **B5** | Đọc nguồn VN & Dịch AI chương CN đầu tiên | **4 / 5** | Bản dịch thật chất lượng tốt (Glossary tự trích xuất chuẩn, giữ nguyên văn gốc `Gốc`/`Dịch`), nhưng **thời gian chờ dịch 1 chương kéo dài `29s–65s`** chỉ có vòng xoay nhỏ `16x16` ở góc trên phải (chưa có Streaming SSE hiển thị từng đoạn `[1]`, `[2]` sau 2–3s) → người mới dễ tưởng treo máy. |
| **B6** | Tình huống lỗi mạng / HTTP 429 / Mất dữ liệu khi đổi máy | **3.5 / 5** | - `ReaderScreen` đã dùng `AiErrorFormatter` thân thiện cho lỗi 401/403/429/mạng; **nhưng** `ExploreScreen`, `RankingScreen`, `BookDetailScreen`, `SourceManagerScreen` vẫn hiển thị thô `'$e'` (`DioException` / `FormatException`).<br>- Hàng đợi chịu được force-kill (`TC-10`) & ngắt mạng (`TC-11`), nhưng **chưa có Sao lưu / Khôi phục** Tủ Truyện + Glossary + Replace Rules để người dùng yên tâm khi đổi máy hoặc dùng song song Android & Windows (Cookie CF hiện cũng chưa tách khỏi SQLite `sources.headers_json`). |
| **B7** | Tùy biến đọc & trải nghiệm Windows | **3 / 5** | Đọc cuộn dọc + 3 font OFL + 8 màu nền ổn định; nhưng chưa có chế độ `Lật trang` chuẩn (`TextPainter`) và chưa có phím tắt bàn phím (`←`/`→`, `Space`, `Esc`) trên Windows. |

---

## 3. Top 5 điểm gây bỏ cuộc lớn nhất cần giải quyết ở GĐ 14 (`v0.2.0`)

1. **Cold-start trống trơn không có Onboarding 2 bước** (B2 — ma sát `5/5`).
2. **Thiếu nguồn truyện tương thích hệ sinh thái sẵn có (Legado JSON)** & thông báo lỗi nhập JSON/mạng còn lộ `FormatException` thô (B3 — ma sát `5/5`).
3. **Chờ dịch AI 30–60 giây không phản hồi chữ dần** do `translateStream` chưa phải SSE thật (B5 — ma sát `4/5`).
4. **Chưa có Sao lưu / Khôi phục an toàn** (lọc sạch API Key & chuyển Cookie CF sang `flutter_secure_storage`) khiến người dùng ngại tích lũy dữ liệu dài hạn trên Android/Windows (B6 — ma sát `3.5/5`).
5. **Thiếu chế độ Lật trang chuẩn (`TextPainter`) & phím tắt đọc trên Windows** (B7 — ma sát `3/5`) + ghi chú GitHub Release còn trống hướng dẫn cài đặt (B1).

---

## 4. Quyết định cổng GĐ 13 → GĐ 14

- **Phán quyết:** **`GO sang GĐ 14 (v0.2.0)`** *(dựa trên Synthetic QA — ghi chú rủi ro còn lại: nhu cầu sẵn sàng dùng BYOK của độc giả phổ thông vẫn là giả định chưa được kiểm chứng bằng người dùng thật; nên ưu tiên tối đa giảm ma sát lần đầu và khả năng nhập nguồn cộng đồng trong GĐ 14).*
