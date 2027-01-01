import 'dart:collection';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart';

import '../ai/secret_redactor.dart';

@immutable
class AppErrorEntry {
  const AppErrorEntry({
    required this.timestamp,
    required this.source,
    required this.message,
    required this.stackTrace,
  });

  final DateTime timestamp;
  final String source;
  final String message;
  final String? stackTrace;
}

/// Bounded, in-memory diagnostics. Secrets are removed before retaining text.
class AppErrorBuffer {
  AppErrorBuffer({int maxEntries = defaultMaxEntries})
      : _maxEntries = maxEntries {
    if (maxEntries < 1) {
      throw ArgumentError.value(maxEntries, 'maxEntries', 'Must be positive');
    }
  }

  static const int defaultMaxEntries = 50;
  static final AppErrorBuffer instance = AppErrorBuffer();

  final int _maxEntries;
  final ListQueue<AppErrorEntry> _entries = ListQueue<AppErrorEntry>();
  bool _isRecording = false;

  List<AppErrorEntry> get entries => List.unmodifiable(_entries);
  int get length => _entries.length;

  void clear() => _entries.clear();

  void record({
    required String source,
    required Object error,
    StackTrace? stackTrace,
    String? activeKey,
  }) {
    if (_isRecording) return;
    _isRecording = true;
    try {
      final message = SecretRedactor.redact(
        error.toString(),
        activeKey: activeKey,
      );
      final stack = stackTrace == null
          ? null
          : SecretRedactor.redact(stackTrace.toString(), activeKey: activeKey);
      final entry = AppErrorEntry(
        timestamp: DateTime.now(),
        source: source,
        message: message.length > 1000 ? message.substring(0, 1000) : message,
        stackTrace: stack != null && stack.length > 2000
            ? stack.substring(0, 2000)
            : stack,
      );
      if (_entries.length >= _maxEntries) _entries.removeFirst();
      _entries.addLast(entry);
    } catch (_) {
      // Diagnostics must never throw, including when error.toString() fails.
    } finally {
      _isRecording = false;
    }
  }
}

/// Install handlers without hiding framework errors or replacing prior policy.
/// The returned callback restores both handlers, including null handlers.
VoidCallback installGlobalErrorHandlers({AppErrorBuffer? buffer}) {
  final targetBuffer = buffer ?? AppErrorBuffer.instance;
  final prevFlutterOnError = FlutterError.onError;
  final prevPlatformOnError = PlatformDispatcher.instance.onError;

  FlutterError.onError = (FlutterErrorDetails details) {
    targetBuffer.record(
      source: 'FlutterError',
      error: details.exception,
      stackTrace: details.stack,
    );
    if (prevFlutterOnError != null) {
      prevFlutterOnError(details);
    } else {
      FlutterError.presentError(details);
    }
  };
  PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
    targetBuffer.record(
      source: 'PlatformDispatcher',
      error: error,
      stackTrace: stack,
    );
    return prevPlatformOnError?.call(error, stack) ?? true;
  };

  return () {
    FlutterError.onError = prevFlutterOnError;
    PlatformDispatcher.instance.onError = prevPlatformOnError;
  };
}
