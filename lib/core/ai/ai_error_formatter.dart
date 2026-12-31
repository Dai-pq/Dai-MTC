import 'openai_compatible_engine.dart';

enum UserErrorAction {
  none,
  retry,
  editAiKey,
}

class FormattedUserError {
  const FormattedUserError({
    required this.message,
    this.action = UserErrorAction.none,
  });

  final String message;
  final UserErrorAction action;
}

/// Chuyển đổi ngoại lệ kỹ thuật thành thông báo tiếng Việt thân thiện kèm hành động gợi ý (GĐ 12.2).
class AiErrorFormatter {
  static FormattedUserError formatAiError(Object error) {
    if (error is AiEngineException) {
      final code = error.statusCode;
      final lower = error.message.toLowerCase();
      if (code == 401 ||
          code == 403 ||
          lower.contains('invalid api key') ||
          lower.contains('valid api key') ||
          lower.contains('thiếu api key')) {
        return const FormattedUserError(
          message:
              'API Key AI không hợp lệ hoặc không có quyền truy cập. Hãy kiểm tra lại trong Thiết lập AI.',
          action: UserErrorAction.editAiKey,
        );
      }
      if (code == 429 ||
          lower.contains('rate limit') ||
          lower.contains('quota') ||
          lower.contains('resource_exhausted')) {
        return const FormattedUserError(
          message:
              'Đã chạm hạn mức gọi AI (HTTP 429). Gói miễn phí có giới hạn lượt/phút — hãy chờ ít phút rồi thử lại.',
          action: UserErrorAction.retry,
        );
      }
      if (code == 404 || lower.contains('not found')) {
        return const FormattedUserError(
          message:
              'Không tìm thấy tên Model hoặc Endpoint AI. Hãy kiểm tra lại tên Model trong Thiết lập AI.',
          action: UserErrorAction.editAiKey,
        );
      }
      if (code != null && code >= 500) {
        return FormattedUserError(
          message:
              'Máy chủ AI đang gặp sự cố tạm thời (HTTP $code). Hãy thử lại sau ít phút.',
          action: UserErrorAction.retry,
        );
      }
      if (lower.contains('timeout') ||
          lower.contains('connectionerror') ||
          lower.contains('socketexception')) {
        return const FormattedUserError(
          message:
              'Không kết nối được tới máy chủ AI. Hãy kiểm tra Wi-Fi/4G rồi thử lại.',
          action: UserErrorAction.retry,
        );
      }
      return FormattedUserError(
        message: error.message,
        action: UserErrorAction.retry,
      );
    }

    final text = error.toString().toLowerCase();
    if (text.contains('socketexception') ||
        text.contains('timeout') ||
        text.contains('connection')) {
      return const FormattedUserError(
        message: 'Mất kết nối mạng khi gọi AI. Hãy kiểm tra mạng rồi thử lại.',
        action: UserErrorAction.retry,
      );
    }
    return FormattedUserError(
      message: 'Dịch AI không thành công: $error',
      action: UserErrorAction.retry,
    );
  }

  static String formatSourceError(Object error) {
    final text = error.toString().toLowerCase();
    if (text.contains('socketexception') ||
        text.contains('failed host lookup') ||
        text.contains('connectionerror')) {
      return 'Không thể kết nối tới nguồn truyện. Kiểm tra mạng hoặc thử nguồn/mirror khác.';
    }
    if (text.contains('timeout')) {
      return 'Nguồn truyện phản hồi quá chậm (hết thời gian chờ). Hãy bấm thử lại.';
    }
    if (text.contains('404')) {
      return 'Không tìm thấy trang chương trên nguồn (HTTP 404).';
    }
    if (text.contains('429')) {
      return 'Nguồn truyện đang giới hạn tốc độ truy cập (HTTP 429). Hãy chờ vài giây rồi thử lại.';
    }
    return 'Không thể tải nội dung từ nguồn. Hãy kiểm tra mạng hoặc cấu trúc nguồn.';
  }
}
