import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ui/theme/app_theme.dart';
import '../../workers/download_queue_worker.dart';
import '../../workers/notification_service.dart';
import '../../workers/platform_wakelock_guard.dart';
import '../../workers/queue_executor.dart';
import '../ai/model_catalog_service.dart';
import '../ai/translation_engine_factory.dart';
import '../parser/source_http_client.dart';
import '../parser/source_repo_manager.dart';
import '../source/source_service.dart';
import '../translator/chapter_translation_coordinator.dart';
import '../translator/vietphrase_engine.dart';
import 'app_database.dart';
import 'book_repository.dart';
import 'cover_disk_cache.dart';
import 'secure_ai_key_store.dart';
import 'secure_source_cookie_store.dart';

/// Provider kho bí mật `flutter_secure_storage` (override bằng `InMemorySecretStore` trong test).
final secretStoreProvider = Provider<SecretStore>((ref) {
  return FlutterSecureSecretStore();
});

final secureAiKeyStoreProvider = Provider<SecureAiKeyStore>((ref) {
  return SecureAiKeyStore(ref.watch(secretStoreProvider));
});

final secureSourceCookieStoreProvider =
    Provider<SecureSourceCookieStore>((ref) {
  return SecureSourceCookieStore(ref.watch(secretStoreProvider));
});

final savedAiConfigProvider = FutureProvider<SavedAiConfig>((ref) async {
  return ref.watch(secureAiKeyStoreProvider).loadEffectiveConfig();
});

/// Bộ lọc từ điển Offline dùng chung (cache RAM theo `mtime`/`size`, 0 API Key)
/// để tự động convert tức thì tên truyện, tác giả, văn án và mục lục.
final vietPhraseDictionaryProvider =
    FutureProvider<VietPhraseDictionary>((ref) async {
  return TranslationEngineFactory.sharedVietPhraseStore.loadDictionary();
});

/// Giá trị khởi tạo đã nạp sẵn lúc mở app cho [autoConvertMetadataProvider]
/// (tránh bắn query SQLite đồng thời ngay trong frame `build()` đầu tiên).
final autoConvertMetadataInitialProvider = Provider<bool>((ref) => true);

/// Lưu bền vững trạng thái bật/tắt tự động lọc metadata (tên truyện, tác giả,
/// văn án, mục lục) bằng bộ lọc offline 0 đồng vào `app_settings` (không đổi schema DB).
class AutoConvertMetadataNotifier extends StateNotifier<bool> {
  AutoConvertMetadataNotifier([this._repo, bool initialValue = true])
      : super(initialValue);

  final BookRepository? _repo;

  static const settingKey = 'reader.auto_convert_metadata';

  Future<void> restoreFromRepo() async {
    final repo = _repo;
    if (repo == null) return;
    try {
      final raw = await repo.getSetting(settingKey);
      if (raw == null || !mounted) return;
      state = raw != '0';
    } catch (_) {
      // Bỏ qua lỗi đọc cài đặt nếu DB chưa sẵn sàng hoặc đã đóng trong test.
    }
  }

  void setEnabled(bool enabled) {
    state = enabled;
    final repo = _repo;
    if (repo == null) return;
    unawaited(repo.setSetting(settingKey, enabled ? '1' : '0').catchError((_) {}));
  }
}

/// Bật/tắt tự động lọc metadata (tên truyện, tác giả, văn án, mục lục) bằng bộ lọc offline 0 đồng.
final autoConvertMetadataProvider =
    StateNotifierProvider<AutoConvertMetadataNotifier, bool>((ref) {
  BookRepository? repo;
  try {
    repo = ref.watch(bookRepositoryProvider);
  } catch (_) {
    repo = null;
  }
  final initial = ref.watch(autoConvertMetadataInitialProvider);
  return AutoConvertMetadataNotifier(repo, initial);
});

/// Provider cơ sở dữ liệu SQLite (cần override tại `main()` hoặc trong test).
final appDatabaseProvider = Provider<AppDatabase>((ref) {
  throw UnimplementedError('appDatabaseProvider must be overridden at app startup');
});

final bookRepositoryProvider = Provider<BookRepository>((ref) {
  final database = ref.watch(appDatabaseProvider);
  return BookRepository(database.db);
});

final modelCatalogServiceProvider = Provider<ModelCatalogService>((ref) {
  return ModelCatalogService(bookRepo: ref.watch(bookRepositoryProvider));
});

final sourceRepoManagerProvider = Provider<SourceRepoManager>((ref) {
  final database = ref.watch(appDatabaseProvider);
  return SourceRepoManager(db: database.db);
});

final aiDioProvider = Provider<Dio>((ref) {
  final dio = Dio();
  ref.onDispose(dio.close);
  return dio;
});

/// Bộ nhớ đệm đĩa cục bộ cho ảnh bìa (trần 50 MB LRU, 0 thư viện ngoài, PERF-07).
final coverDiskCacheProvider = Provider<CoverDiskCache>((ref) {
  return CoverDiskCache(dio: ref.watch(aiDioProvider));
});

final sourceHttpClientProvider = Provider<SourceHttpClient>((ref) {
  return SourceHttpClient();
});

final sourceServiceProvider = Provider<SourceService>((ref) {
  return SourceService(
    httpClient: ref.watch(sourceHttpClientProvider),
    cookieStore: ref.watch(secureSourceCookieStoreProvider),
  );
});

final notificationDriverProvider = Provider<AppNotificationDriver>((ref) {
  return FlutterLocalNotificationDriver();
});

final newChapterCheckRunnerProvider = Provider<NewChapterCheckRunner>((ref) {
  return NewChapterCheckRunner(
    bookRepo: ref.watch(bookRepositoryProvider),
    sourceRepoManager: ref.watch(sourceRepoManagerProvider),
    sourceService: ref.watch(sourceServiceProvider),
    notificationDriver: ref.watch(notificationDriverProvider),
  );
});

final wakelockGuardProvider = Provider<WakelockGuard>((ref) {
  return PlatformWakelockGuard();
});

final chapterTranslationCoordinatorProvider =
    Provider<ChapterTranslationCoordinator>(
  (ref) => ChapterTranslationCoordinator(),
);

final queueCoordinatorProvider = Provider<QueueSessionCoordinator>((ref) {
  final bookRepo = ref.watch(bookRepositoryProvider);
  final executor = RealQueueExecutor(
    bookRepo: bookRepo,
    sourceRepoManager: ref.watch(sourceRepoManagerProvider),
    sourceService: ref.watch(sourceServiceProvider),
    aiKeyStore: ref.watch(secureAiKeyStoreProvider),
    aiDio: ref.watch(aiDioProvider),
    translationCoordinator: ref.watch(chapterTranslationCoordinatorProvider),
  );
  return QueueSessionCoordinator(
    bookRepo: bookRepo,
    executor: executor,
    wakelock: ref.watch(wakelockGuardProvider),
  );
});

final allSourcesProvider = FutureProvider<List<SourcePluginRecord>>((ref) async {
  return ref.watch(sourceRepoManagerProvider).listSources();
});

final sourceByIdMapProvider =
    Provider<Map<String, SourcePluginRecord>>((ref) {
  final sources = ref.watch(allSourcesProvider).valueOrNull;
  if (sources == null || sources.isEmpty) {
    return const <String, SourcePluginRecord>{};
  }
  return {for (final s in sources) s.id: s};
});

final enabledSourcesProvider =
    FutureProvider<List<SourcePluginRecord>>((ref) async {
  return ref.watch(sourceRepoManagerProvider).listSources(enabledOnly: true);
});

final selectedExploreSourceIdProvider = StateProvider<String?>((ref) => null);

/// Bộ đếm phiên bản mục lục/nguồn theo `bookId` để `ReaderScreen` làm mới cache
/// danh sách chương khi mục lục được đồng bộ hoặc truyện đổi nguồn (PERF-05).
final bookTocVersionProvider =
    StateProvider.family<int, String>((ref, bookId) => 0);

final shelfSortProvider = StateProvider<ShelfSortOrder>(
  (ref) => ShelfSortOrder.lastReadDesc,
);

final historyBooksProvider = FutureProvider<List<BookRecord>>((ref) async {
  final repo = ref.watch(bookRepositoryProvider);
  final sort = ref.watch(shelfSortProvider);
  return repo.listHistoryBooks(sort: sort);
});

final bookmarkedBooksProvider = FutureProvider<List<BookRecord>>((ref) async {
  final repo = ref.watch(bookRepositoryProvider);
  final sort = ref.watch(shelfSortProvider);
  return repo.listBookmarkedBooks(sort: sort);
});

class ReaderSettings {
  const ReaderSettings({
    this.fontSize = 18.0,
    this.lineHeight = 1.65,
    this.colorThemeId = 6, // Xám tối mặc định (khớp theme tối)
    this.fontFamily = 'Noto Serif',
    this.isPagedMode = false, // false = Cuộn dọc, true = Lật trang
  });

  final double fontSize;
  final double lineHeight;
  final int colorThemeId;
  final String fontFamily;
  final bool isPagedMode;

  ReaderColorTheme get colorTheme => ReaderColorTheme.byId(colorThemeId);

  ReaderSettings copyWith({
    double? fontSize,
    double? lineHeight,
    int? colorThemeId,
    String? fontFamily,
    bool? isPagedMode,
  }) {
    return ReaderSettings(
      fontSize: fontSize ?? this.fontSize,
      lineHeight: lineHeight ?? this.lineHeight,
      colorThemeId: colorThemeId ?? this.colorThemeId,
      fontFamily: fontFamily ?? this.fontFamily,
      isPagedMode: isPagedMode ?? this.isPagedMode,
    );
  }
}

class ReaderSettingsNotifier extends StateNotifier<ReaderSettings> {
  ReaderSettingsNotifier([this._repo]) : super(const ReaderSettings()) {
    if (_repo != null) {
      _restore();
    }
  }

  final BookRepository? _repo;
  bool _pendingFontSizePersist = false;
  bool _pendingLineHeightPersist = false;

  static const _kFontSize = 'reader.font_size';
  static const _kLineHeight = 'reader.line_height';
  static const _kColorThemeId = 'reader.color_theme_id';
  static const _kFontFamily = 'reader.font_family';
  static const _kIsPagedMode = 'reader.is_paged_mode';

  Future<void> _restore() async {
    final repo = _repo;
    if (repo == null) return;
    try {
      final map = await repo.getAllSettings();
      if (map.isEmpty || !mounted) return;
      final fontSize = double.tryParse(map[_kFontSize] ?? '');
      final lineHeight = double.tryParse(map[_kLineHeight] ?? '');
      final colorThemeId = int.tryParse(map[_kColorThemeId] ?? '');
      final fontFamily = map[_kFontFamily];
      final isPaged = map[_kIsPagedMode];

      state = state.copyWith(
        fontSize: fontSize?.clamp(12.0, 32.0),
        lineHeight: lineHeight?.clamp(1.2, 2.4),
        colorThemeId: colorThemeId,
        fontFamily: (fontFamily != null &&
                ReaderFonts.openVietnameseFonts.contains(fontFamily))
            ? fontFamily
            : null,
        isPagedMode: isPaged == null ? null : isPaged == '1',
      );
    } catch (_) {
      // Bỏ qua lỗi đọc cài đặt nếu DB chưa sẵn sàng hoặc đã đóng trong test.
    }
  }

  void _persist(String key, String value) {
    final repo = _repo;
    if (repo == null) return;
    unawaited(repo.setSetting(key, value).catchError((_) {}));
  }

  void setFontSize(double size, {bool persist = true}) {
    final clamped = size.clamp(12.0, 32.0);
    state = state.copyWith(fontSize: clamped);
    _pendingFontSizePersist = !persist;
    if (persist) {
      _persist(_kFontSize, clamped.toStringAsFixed(1));
    }
  }

  void setLineHeight(double height, {bool persist = true}) {
    final clamped = height.clamp(1.2, 2.4);
    state = state.copyWith(lineHeight: clamped);
    _pendingLineHeightPersist = !persist;
    if (persist) {
      _persist(_kLineHeight, clamped.toStringAsFixed(2));
    }
  }

  void flushPendingPersistence() {
    if (_pendingFontSizePersist) {
      _pendingFontSizePersist = false;
      _persist(_kFontSize, state.fontSize.toStringAsFixed(1));
    }
    if (_pendingLineHeightPersist) {
      _pendingLineHeightPersist = false;
      _persist(_kLineHeight, state.lineHeight.toStringAsFixed(2));
    }
  }

  @override
  void dispose() {
    flushPendingPersistence();
    super.dispose();
  }

  void setColorTheme(int id) {
    state = state.copyWith(colorThemeId: id);
    _persist(_kColorThemeId, '$id');
  }

  void setFontFamily(String family) {
    if (ReaderFonts.openVietnameseFonts.contains(family)) {
      state = state.copyWith(fontFamily: family);
      _persist(_kFontFamily, family);
    }
  }

  void setPagedMode(bool paged) {
    state = state.copyWith(isPagedMode: paged);
    _persist(_kIsPagedMode, paged ? '1' : '0');
  }
}

final readerSettingsProvider =
    StateNotifierProvider<ReaderSettingsNotifier, ReaderSettings>((ref) {
  BookRepository? repo;
  try {
    repo = ref.watch(bookRepositoryProvider);
  } catch (_) {
    repo = null;
  }
  return ReaderSettingsNotifier(repo);
});
