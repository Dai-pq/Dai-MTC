import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/diagnostics/app_error_buffer.dart';
import 'package:open_novel_ai/ui/settings/diagnostics_log_screen.dart';

void main() {
  testWidgets('DiagnosticsLogScreen shows redacted entries and clears buffer (#4)',
      (tester) async {
    final buffer = AppErrorBuffer(maxEntries: 5);
    buffer.record(
      source: 'FlutterError',
      error: StateError('Failed with key sk-secret1234567890'),
      stackTrace: StackTrace.fromString('#0 test_frame'),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: DiagnosticsLogScreen(bufferOverride: buffer),
      ),
    );
    await tester.pump();

    expect(find.textContaining('[REDACTED]'), findsOneWidget);
    expect(find.textContaining('sk-secret1234567890'), findsNothing);

    await tester.tap(find.byTooltip('Xóa nhật ký'));
    await tester.pump();

    expect(
      find.text('Chưa ghi nhận lỗi nào trong phiên hiện tại'),
      findsOneWidget,
    );
    expect(buffer.length, 0);
  });
}
