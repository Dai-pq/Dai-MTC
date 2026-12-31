import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/ai/ai_error_formatter.dart';
import 'package:open_novel_ai/core/ai/openai_compatible_engine.dart';
import 'package:open_novel_ai/core/parser/source_repo_manager.dart';
import 'package:open_novel_ai/ui/widgets/book_cover_image.dart';

void main() {
  group('AiErrorFormatter', () {
    test('maps HTTP 401/403 to editAiKey action', () {
      final err = AiErrorFormatter.formatAiError(
        const AiEngineException('Invalid API key', statusCode: 401),
      );
      expect(err.action, UserErrorAction.editAiKey);
      expect(err.message, contains('API Key'));
    });

    test('maps HTTP 429 to friendly quota message with retry action', () {
      final err = AiErrorFormatter.formatAiError(
        const AiEngineException('Rate limit exceeded', statusCode: 429),
      );
      expect(err.action, UserErrorAction.retry);
      expect(err.message, contains('HTTP 429'));
    });

    test('maps network timeout to friendly retry message', () {
      final err = AiErrorFormatter.formatAiError(
        const AiEngineException('Lỗi mạng khi gọi AI (receiveTimeout)'),
      );
      expect(err.action, UserErrorAction.retry);
      expect(err.message, contains('Wi-Fi/4G'));
    });
  });

  group('BookCoverImage helpers', () {
    test('resolves relative URLs and attaches Referer header from source', () {
      const source = SourcePluginRecord(
        id: 'src_1',
        name: 'Test',
        baseUrl: 'https://example.invalid',
      );
      expect(
        BookCoverImage.resolveCoverUrl('/img/cover.jpg', source),
        'https://example.invalid/img/cover.jpg',
      );
      expect(
        BookCoverImage.resolveCoverUrl('//cdn.example.invalid/a.jpg', source),
        'https://cdn.example.invalid/a.jpg',
      );
      final headers = BookCoverImage.buildHeadersForSource(source);
      expect(headers['Referer'], 'https://example.invalid');
      expect(headers['User-Agent'], isNotEmpty);
    });
  });
}
