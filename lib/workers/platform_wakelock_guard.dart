import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'download_queue_worker.dart';

/// Entry point cho isolate của Android Foreground Service (`dataSync`).
/// Khi Android 15 kích hoạt `Service.onTimeout` (giới hạn 6h/24h), `onDestroy` nhận
/// `isTimeout == true` và gửi tín hiệu `system_timeout` về main isolate để dừng an toàn.
@pragma('vm:entry-point')
void openNovelForegroundCallback() {
  FlutterForegroundTask.setTaskHandler(_OpenNovelForegroundTaskHandler());
}

class _OpenNovelForegroundTaskHandler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {}

  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {
    if (isTimeout) {
      FlutterForegroundTask.sendDataToMain('system_timeout');
      try {
        await FlutterForegroundTask.stopService();
      } catch (_) {}
    }
  }
}

/// Lớp trừu tượng giữ CPU/màn hình thức (Windows & Android) để dễ mock trong unit test.
abstract interface class WakelockDriver {
  Future<void> enable();
  Future<void> disable();
}

/// Lớp trừu tượng điều khiển Android Foreground Service (`dataSync`).
abstract interface class ForegroundServiceDriver {
  Future<void> start({
    required String title,
    required String text,
    VoidCallback? onSystemTimeout,
  });

  Future<void> update({
    required String title,
    required String text,
  });

  Future<void> stop();
}

class DefaultWakelockDriver implements WakelockDriver {
  const DefaultWakelockDriver();

  @override
  Future<void> enable() => WakelockPlus.enable();

  @override
  Future<void> disable() => WakelockPlus.disable();
}

class AndroidForegroundServiceDriver implements ForegroundServiceDriver {
  bool _initialized = false;
  DataCallback? _dataCallback;

  void _ensureInit() {
    if (_initialized) return;
    FlutterForegroundTask.initCommunicationPort();
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'opennovel_queue_sync',
        channelName: 'OpenNovelAI Treo máy tải & dịch',
        channelDescription:
            'Hiển thị tiến độ hàng đợi tải/dịch chương chạy nền của OpenNovelAI.',
        onlyAlertOnce: true,
      ),
      iosNotificationOptions: const IOSNotificationOptions(
        showNotification: false,
        playSound: false,
      ),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
        autoRunOnBoot: false,
        autoRunOnMyPackageReplaced: false,
        allowWakeLock: true,
        allowWifiLock: true,
        allowAutoRestart: false,
      ),
    );
    _initialized = true;
  }

  @override
  Future<void> start({
    required String title,
    required String text,
    VoidCallback? onSystemTimeout,
  }) async {
    _ensureInit();
    if (_dataCallback != null) {
      FlutterForegroundTask.removeTaskDataCallback(_dataCallback!);
      _dataCallback = null;
    }
    if (onSystemTimeout != null) {
      _dataCallback = (Object data) {
        if (data == 'system_timeout') {
          onSystemTimeout();
        }
      };
      FlutterForegroundTask.addTaskDataCallback(_dataCallback!);
    }

    if (await FlutterForegroundTask.isRunningService) {
      await FlutterForegroundTask.updateService(
        notificationTitle: title,
        notificationText: text,
      );
      return;
    }

    await FlutterForegroundTask.startService(
      serviceId: 1001,
      serviceTypes: const [ForegroundServiceTypes.dataSync],
      notificationTitle: title,
      notificationText: text,
      callback: openNovelForegroundCallback,
    );
  }

  @override
  Future<void> update({
    required String title,
    required String text,
  }) async {
    if (!await FlutterForegroundTask.isRunningService) return;
    await FlutterForegroundTask.updateService(
      notificationTitle: title,
      notificationText: text,
    );
  }

  @override
  Future<void> stop() async {
    if (_dataCallback != null) {
      FlutterForegroundTask.removeTaskDataCallback(_dataCallback!);
      _dataCallback = null;
    }
    if (await FlutterForegroundTask.isRunningService) {
      await FlutterForegroundTask.stopService();
    }
  }
}

/// Bảo vệ tiến trình treo máy đa nền tảng (GĐ 10.2 / PERF-12):
/// - Desktop (Windows/Linux/macOS): bật `wakelock_plus` tránh sleep giữa phiên tải/dịch.
/// - Android: chỉ dùng Foreground Service (`dataSync` đã bật `allowWakeLock` + `allowWifiLock`
///   cho CPU/Wi-Fi), không bật `wakelock_plus` giữ sáng màn hình để tiết kiệm pin & tránh burn-in OLED.
class PlatformWakelockGuard implements WakelockGuard {
  PlatformWakelockGuard({
    WakelockDriver? wakelockDriver,
    ForegroundServiceDriver? foregroundServiceDriver,
    bool? isAndroidOverride,
  })  : _wakelockDriver = wakelockDriver ?? const DefaultWakelockDriver(),
        _foregroundServiceDriver =
            foregroundServiceDriver ?? AndroidForegroundServiceDriver(),
        _isAndroidOverride = isAndroidOverride;

  final WakelockDriver _wakelockDriver;
  final ForegroundServiceDriver _foregroundServiceDriver;
  final bool? _isAndroidOverride;

  VoidCallback? _onSystemTimeout;
  bool _acquired = false;

  bool get isAndroid =>
      _isAndroidOverride ??
      (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);

  bool get isAcquired => _acquired;

  void setOnSystemTimeout(VoidCallback? callback) {
    _onSystemTimeout = callback;
  }

  @override
  Future<void> acquire() async {
    _acquired = true;
    if (isAndroid) {
      try {
        await _foregroundServiceDriver.start(
          title: 'OpenNovelAI đang treo máy',
          text: 'Đang chuẩn bị hàng đợi tải/dịch chương...',
          onSystemTimeout: () => _onSystemTimeout?.call(),
        );
      } catch (_) {
        // Không làm gãy phiên tải nếu thiếu quyền notification trên thiết bị cũ.
      }
      return;
    }

    try {
      await _wakelockDriver.enable();
    } catch (_) {
      // Bỏ qua lỗi plugin trong môi trường headless/test không có platform channel.
    }
  }

  /// Cập nhật tiến độ đang chạy lên thông báo Foreground Service (Android).
  Future<void> updateProgress(QueueRunProgress progress) async {
    if (!_acquired || !isAndroid) return;
    final text =
        'Xong ${progress.completedInSession}/${progress.maxChapters} chương '
        '• Còn ${progress.pendingCount} • ${progress.usedTokens} token';
    try {
      await _foregroundServiceDriver.update(
        title: 'OpenNovelAI đang treo máy',
        text: text,
      );
    } catch (_) {
      // Bỏ qua lỗi cập nhật notification tạm thời.
    }
  }

  @override
  Future<void> release() async {
    _acquired = false;
    if (isAndroid) {
      try {
        await _foregroundServiceDriver.stop();
      } catch (_) {}
      return;
    }
    try {
      await _wakelockDriver.disable();
    } catch (_) {}
  }
}
