import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:crypto/crypto.dart';

import 'text_replacer.dart';

class _IsolatePayload {
  const _IsolatePayload(this.sendPort, this.data);

  final SendPort sendPort;
  final Map<String, Object?> data;
}

class BatchReplacePreview {
  const BatchReplacePreview({
    required this.totalMatches,
    required this.affectedChapters,
    required this.skippedInvalidRuleIds,
  });

  final int totalMatches;
  final int affectedChapters;
  final List<String> skippedInvalidRuleIds;
}

class BatchReplaceApplyResult {
  const BatchReplaceApplyResult({
    required this.renderedTexts,
    required this.hadTimeoutOrError,
  });

  final Map<String, String> renderedTexts;
  final bool hadTimeoutOrError;
}

/// Chạy `TextReplacer` trong `Isolate` riêng kèm timeout chống treo UI/ReDoS (P1-2),
/// và tính `rules_version` ổn định cho bảng `render_cache`.
class TextReplacerIsolate {
  /// Tính mã phiên bản nguyên ổn định từ danh sách quy tắc đang bật để làm khóa `render_cache`.
  static int computeRulesVersion(List<ReplaceRule> rules) {
    final enabled = rules.where((r) => r.isEnabled).toList()
      ..sort((a, b) => a.id.compareTo(b.id));
    if (enabled.isEmpty) return 0;

    final sig = enabled
        .map(
          (r) =>
              '${r.id}|${r.scope}|${r.bookId ?? ''}|${r.pattern}|${r.replacement}|'
              '${r.isRegex}|${r.wholeWord}|${r.caseSensitive}|${r.priority}',
        )
        .join('\n');
    final digest = sha256.convert(utf8.encode(sig)).bytes;
    // Lấy 31-bit unsigned int dương để lưu gọn trong cột INTEGER SQLite
    return ((digest[0] & 0x7F) << 24) |
        (digest[1] << 16) |
        (digest[2] << 8) |
        digest[3];
  }

  static Future<ReplacePreviewResult> applyInIsolate({
    required String sourceText,
    required List<ReplaceRule> rules,
    String? bookId,
    Duration timeout = const Duration(seconds: 3),
  }) async {
    if (rules.isEmpty || sourceText.isEmpty) {
      return ReplacePreviewResult(
        renderedText: sourceText,
        totalMatches: 0,
        skippedInvalidRuleIds: const [],
      );
    }

    return _runWithKillableIsolate<ReplacePreviewResult>(
      entryPoint: _applyEntryPoint,
      payload: {'sourceText': sourceText, 'rules': rules, 'bookId': bookId},
      timeout: timeout,
      onTimeoutOrError: (reason) => ReplacePreviewResult(
        renderedText: sourceText,
        totalMatches: 0,
        skippedInvalidRuleIds: [reason],
      ),
    );
  }

  static Future<BatchReplaceApplyResult> applyBatchInIsolate({
    required Map<String, String> chapterTexts,
    required List<ReplaceRule> rules,
    String? bookId,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    if (rules.isEmpty || chapterTexts.isEmpty) {
      return BatchReplaceApplyResult(
        renderedTexts: Map<String, String>.from(chapterTexts),
        hadTimeoutOrError: false,
      );
    }

    return _runWithKillableIsolate<BatchReplaceApplyResult>(
      entryPoint: _applyBatchEntryPoint,
      payload: {
        'chapterTexts': chapterTexts,
        'rules': rules,
        'bookId': bookId,
      },
      timeout: timeout,
      onTimeoutOrError: (_) => BatchReplaceApplyResult(
        renderedTexts: Map<String, String>.from(chapterTexts),
        hadTimeoutOrError: true,
      ),
    );
  }

  static Future<BatchReplacePreview> previewAcrossChaptersInIsolate({
    required Map<String, String> chapterTexts,
    required List<ReplaceRule> rules,
    String? bookId,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    return _runWithKillableIsolate<BatchReplacePreview>(
      entryPoint: _previewEntryPoint,
      payload: {'chapterTexts': chapterTexts, 'rules': rules, 'bookId': bookId},
      timeout: timeout,
      onTimeoutOrError: (reason) => BatchReplacePreview(
        totalMatches: 0,
        affectedChapters: 0,
        skippedInvalidRuleIds: [reason],
      ),
    );
  }

  @pragma('vm:entry-point')
  static void _applyEntryPoint(_IsolatePayload message) {
    try {
      final result = TextReplacer.apply(
        sourceText: message.data['sourceText']! as String,
        rules: message.data['rules']! as List<ReplaceRule>,
        bookId: message.data['bookId'] as String?,
      );
      message.sendPort.send({'ok': true, 'data': result});
    } catch (e) {
      message.sendPort.send({'ok': false, 'error': e.toString()});
    }
  }

  @pragma('vm:entry-point')
  static void _applyBatchEntryPoint(_IsolatePayload message) {
    try {
      final chapterTexts = message.data['chapterTexts']! as Map<String, String>;
      final rules = message.data['rules']! as List<ReplaceRule>;
      final bookId = message.data['bookId'] as String?;
      final rendered = <String, String>{};
      for (final entry in chapterTexts.entries) {
        final res = TextReplacer.apply(
          sourceText: entry.value,
          rules: rules,
          bookId: bookId,
        );
        rendered[entry.key] = res.renderedText;
      }
      message.sendPort.send({
        'ok': true,
        'data': BatchReplaceApplyResult(
          renderedTexts: rendered,
          hadTimeoutOrError: false,
        ),
      });
    } catch (e) {
      message.sendPort.send({'ok': false, 'error': e.toString()});
    }
  }

  @pragma('vm:entry-point')
  static void _previewEntryPoint(_IsolatePayload message) {
    try {
      final chapterTexts = message.data['chapterTexts']! as Map<String, String>;
      final rules = message.data['rules']! as List<ReplaceRule>;
      final bookId = message.data['bookId'] as String?;
      var totalMatches = 0;
      var affected = 0;
      final skipped = <String>{};

      for (final text in chapterTexts.values) {
        final res = TextReplacer.apply(
          sourceText: text,
          rules: rules,
          bookId: bookId,
        );
        if (res.totalMatches > 0) {
          totalMatches += res.totalMatches;
          affected++;
        }
        skipped.addAll(res.skippedInvalidRuleIds);
      }

      final result = BatchReplacePreview(
        totalMatches: totalMatches,
        affectedChapters: affected,
        skippedInvalidRuleIds: skipped.toList(),
      );
      message.sendPort.send({'ok': true, 'data': result});
    } catch (e) {
      message.sendPort.send({'ok': false, 'error': e.toString()});
    }
  }

  static Future<T> _runWithKillableIsolate<T>({
    required void Function(_IsolatePayload) entryPoint,
    required Map<String, Object?> payload,
    required Duration timeout,
    required T Function(String reason) onTimeoutOrError,
  }) {
    final resultPort = ReceivePort();
    final errorPort = ReceivePort();
    final exitPort = ReceivePort();
    final completer = Completer<T>();
    Isolate? isolate;
    Timer? timer;

    void finish(T result) {
      if (completer.isCompleted) return;
      timer?.cancel();
      resultPort.close();
      errorPort.close();
      exitPort.close();
      // Also covers a worker that sent a result but has not yet exited.
      isolate?.kill(priority: Isolate.immediate);
      completer.complete(result);
    }

    resultPort.listen((dynamic message) {
      if (message is Map && message['ok'] == true) {
        final data = message['data'];
        if (data is T) {
          finish(data);
          return;
        }
      }
      finish(onTimeoutOrError('error'));
    });
    errorPort.listen((_) => finish(onTimeoutOrError('error')));
    exitPort.listen((_) => finish(onTimeoutOrError('error')));
    timer = Timer(timeout, () => finish(onTimeoutOrError('timeout')));

    Future<void> spawn() async {
      try {
        final worker = await Isolate.spawn<_IsolatePayload>(
          entryPoint,
          _IsolatePayload(resultPort.sendPort, payload),
          onError: errorPort.sendPort,
          onExit: exitPort.sendPort,
          errorsAreFatal: true,
        );
        isolate = worker;
        // The deadline/result can arrive before spawn returns the handle.
        if (completer.isCompleted) {
          worker.kill(priority: Isolate.immediate);
        }
      } catch (_) {
        finish(onTimeoutOrError('error'));
      }
    }

    unawaited(spawn());
    return completer.future;
  }
}
