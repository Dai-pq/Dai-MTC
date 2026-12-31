import '../translator/translation_pipeline.dart';
import 'openai_compatible_engine.dart';
import 'secret_redactor.dart';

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
    if (error is PartialTranslationException) {
      return formatAiError(error.cause);
    }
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
      message:
          'Dịch AI không thành công: ${stripExceptionPrefix(error)}',
      action: UserErrorAction.retry,
    );
  }

  /// Bỏ tiền tố kỹ thuật của Dart (`Bad state:`, `FormatException:`, ...) và ẩn bí mật.
  static String stripExceptionPrefix(Object error) {
    var text = SecretRedactor.redact(error.toString()).trim();
    const prefixes = [
      'Bad state: ',
      'StateError: ',
      'FormatException: ',
      'Invalid argument(s): ',
      'ArgumentError: ',
      'Exception: ',
    ];
    var changed = true;
    while (changed) {
      changed = false;
      for (final prefix in prefixes) {
        if (text.startsWith(prefix)) {
          text = text.substring(prefix.length).trim();
          changed = true;
        }
      }
    }
    return text.isEmpty ? 'Đã xảy ra lỗi không xác định.' : text;
  }

  /// Định dạng thông báo hành động thân thiện cho hộp thoại / SnackBar (USR-03).
  static String formatActionError(
    Object error, {
    required String fallbackPrefix,
  }) {
    final cleaned = stripExceptionPrefix(error);
    if (cleaned.startsWith(fallbackPrefix)) return cleaned;
    return '$fallbackPrefix: $cleaned';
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

  /// Chuyển đổi lỗi khi nhập URL hoặc dán JSON kho nguồn sang tiếng Việt dễ hiểu (GĐ 14.1).
  static String formatSourceImportError(Object error) {
    final raw = error.toString();
    final lower = raw.toLowerCase();
    if (lower.contains('http://') && lower.contains('https://')) {
      return 'URL kho nguồn chưa hợp lệ. Hãy nhập đầy đủ địa chỉ bắt đầu bằng https:// hoặc http://.';
    }
    if (lower.contains('unexpected character') ||
        lower.contains('unexpected end of input') ||
        lower.contains('unexpected end of') ||
        error is FormatException) {
      return 'Nội dung JSON không đúng định dạng. Hãy kiểm tra bạn đã sao chép đủ toàn bộ tệp JSON (bắt đầu bằng { hoặc [).';
    }
    if (lower.contains('socketexception') ||
        lower.contains('failed host lookup') ||
        lower.contains('connectionerror')) {
      return 'Không thể tải tệp kho nguồn từ URL này. Hãy kiểm tra kết nối mạng hoặc đường dẫn URL.';
    }
    if (lower.contains('timeout')) {
      return 'Tải tệp kho nguồn quá thời gian chờ. Hãy thử lại sau ít giây.';
    }
    if (lower.contains('404')) {
      return 'Không tìm thấy tệp JSON tại URL này (HTTP 404). Hãy kiểm tra lại đường dẫn.';
    }
    return 'Không thể nhập kho nguồn. Hãy kiểm tra lại URL hoặc định dạng JSON nguồn.';
  }
}
