# TOKEN_POLICY — Chính sách tiết kiệm Token

1. **Bỏ qua thư mục nhiễu:** Không đọc/quét `build/`, `.dart_tool/`, `.gradle/`, `android/build/`, `windows/flutter/ephemeral/`, `*.g.dart`, `*.freezed.dart`, log dài.
2. **Đọc tài liệu có chọn lọc:** Không đọc lại toàn bộ `docs/PLAN_REVIEW.md` hay `docs/SPEC.md` nếu đã có `.agent/RULES.md`; chỉ đọc đúng đoạn cần tra theo `StartLine`–`EndLine`.
3. **Cắt ngắn log lỗi:** Khi build/analyze/test lỗi, chỉ lấy **30 dòng cuối** (hoặc lọc đúng dòng `error`/`FAIL`).
4. **Gom thao tác (Batching):** Tạo/sửa nhiều file độc lập trong cùng 1 lượt gọi tool; gom các lệnh git/verify liên tiếp vào 1 lần chạy shell.
5. **Token Budget Guard:**
   - **XANH:** Chạy tiếp bình thường.
   - **VÀNG (context dày hoặc > 40 tool calls):** Không mở giai đoạn mới; chốt xanh task hiện tại, cập nhật `STATE.md`, `HANDOFF.md`, `EVAL_LOG.md`, push Git.
   - **ĐỎ (sắp chạm trần hoặc 1 lỗi sửa > 3 lần không qua):** Dừng an toàn, giữ repo build xanh, push Git, cập nhật `HANDOFF.md` và in **prompt 1 dòng** mở phiên mới.
6. **Phản hồi gọn:** Trong chat chỉ báo trạng thái ngắn gọn và kết quả kiểm chứng, không dán lại nội dung file đã ghi.
