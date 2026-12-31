import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/workers/download_queue_worker.dart';
import 'package:open_novel_ai/workers/platform_wakelock_guard.dart';

class _FakeWakelockDriver implements WakelockDriver {
  int enableCalls = 0;
  int disableCalls = 0;
  bool shouldThrow = false;

  @override
  Future<void> enable() async {
    enableCalls++;
    if (shouldThrow) throw StateError('no wakelock');
  }

  @override
  Future<void> disable() async {
    disableCalls++;
    if (shouldThrow) throw StateError('no wakelock');
  }
}

class _FakeFgsDriver implements ForegroundServiceDriver {
  int startCalls = 0;
  int updateCalls = 0;
  int stopCalls = 0;
  String? lastTitle;
  String? lastText;
  VoidCallback? capturedOnTimeout;
  bool shouldThrow = false;

  @override
  Future<void> start({
    required String title,
    required String text,
    VoidCallback? onSystemTimeout,
  }) async {
    startCalls++;
    lastTitle = title;
    lastText = text;
    capturedOnTimeout = onSystemTimeout;
    if (shouldThrow) throw StateError('fgs error');
  }

  @override
  Future<void> update({
    required String title,
    required String text,
  }) async {
    updateCalls++;
    lastTitle = title;
    lastText = text;
    if (shouldThrow) throw StateError('fgs update error');
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    if (shouldThrow) throw StateError('fgs stop error');
  }
}

void main() {
  group('PlatformWakelockGuard (GĐ 10.2 / PERF-12)', () {
    test('Android starts FGS without enabling screen WakelockPlus, updates progress, forwards onTimeout, and stops FGS', () async {
      final wake = _FakeWakelockDriver();
      final fgs = _FakeFgsDriver();
      final guard = PlatformWakelockGuard(
        wakelockDriver: wake,
        foregroundServiceDriver: fgs,
        isAndroidOverride: true,
      );

      var timeoutTriggered = false;
      guard.setOnSystemTimeout(() => timeoutTriggered = true);

      await guard.acquire();
      expect(guard.isAcquired, isTrue);
      expect(wake.enableCalls, 0);
      expect(fgs.startCalls, 1);
      expect(fgs.lastTitle, contains('OpenNovelAI'));

      await guard.updateProgress(
        const QueueRunProgress(
          sessionId: 's1',
          completedInSession: 12,
          failedInRun: 0,
          pendingCount: 8,
          usedTokens: 45000,
          maxChapters: 20,
          maxTokens: 500000,
        ),
      );
      expect(fgs.updateCalls, 1);
      expect(fgs.lastText, contains('12/20'));
      expect(fgs.lastText, contains('45000 token'));

      // Mô phỏng Android 15 Service.onTimeout
      fgs.capturedOnTimeout?.call();
      expect(timeoutTriggered, isTrue);

      await guard.release();
      expect(guard.isAcquired, isFalse);
      expect(fgs.stopCalls, 1);
      expect(wake.disableCalls, 0);
    });

    test('Desktop only toggles wakelock_plus and does not start Android FGS', () async {
      final wake = _FakeWakelockDriver();
      final fgs = _FakeFgsDriver();
      final guard = PlatformWakelockGuard(
        wakelockDriver: wake,
        foregroundServiceDriver: fgs,
        isAndroidOverride: false,
      );

      await guard.acquire();
      await guard.updateProgress(
        const QueueRunProgress(
          sessionId: 's2',
          completedInSession: 1,
          failedInRun: 0,
          pendingCount: 5,
          usedTokens: 0,
          maxChapters: 10,
          maxTokens: 100000,
        ),
      );
      await guard.release();

      expect(wake.enableCalls, 1);
      expect(wake.disableCalls, 1);
      expect(fgs.startCalls, 0);
      expect(fgs.updateCalls, 0);
      expect(fgs.stopCalls, 0);
    });

    test('gracefully swallows platform plugin exceptions on Android and Desktop without breaking queue', () async {
      final wake = _FakeWakelockDriver()..shouldThrow = true;
      final fgs = _FakeFgsDriver()..shouldThrow = true;
      final androidGuard = PlatformWakelockGuard(
        wakelockDriver: wake,
        foregroundServiceDriver: fgs,
        isAndroidOverride: true,
      );

      await androidGuard.acquire();
      await androidGuard.updateProgress(
        const QueueRunProgress(
          sessionId: 's3',
          completedInSession: 1,
          failedInRun: 0,
          pendingCount: 1,
          usedTokens: 100,
          maxChapters: 2,
          maxTokens: 1000,
        ),
      );
      await androidGuard.release();
      expect(wake.enableCalls, 0);
      expect(wake.disableCalls, 0);
      expect(fgs.startCalls, 1);
      expect(fgs.stopCalls, 1);

      final desktopGuard = PlatformWakelockGuard(
        wakelockDriver: wake,
        foregroundServiceDriver: fgs,
        isAndroidOverride: false,
      );
      await desktopGuard.acquire();
      await desktopGuard.release();
      expect(wake.enableCalls, 1);
      expect(wake.disableCalls, 1);
    });
  });
}
