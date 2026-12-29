import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ui/theme/app_theme.dart';
import '../parser/source_http_client.dart';
import '../parser/source_repo_manager.dart';
import '../source/source_service.dart';
import 'app_database.dart';
import 'book_repository.dart';
import 'secure_ai_key_store.dart';

/// Provider kho bí mật `flutter_secure_storage` (override bằng `InMemorySecretStore` trong test).
final secretStoreProvider = Provider<SecretStore>((ref) {
  return FlutterSecureSecretStore();
});

final secureAiKeyStoreProvider = Provider<SecureAiKeyStore>((ref) {
  return SecureAiKeyStore(ref.watch(secretStoreProvider));
});

final savedAiConfigProvider = FutureProvider<SavedAiConfig>((ref) async {
  return ref.watch(secureAiKeyStoreProvider).loadActiveConfig();
});

/// Provider cơ sở dữ liệu SQLite (cần override tại `main()` hoặc trong test).
final appDatabaseProvider = Provider<AppDatabase>((ref) {
  throw UnimplementedError('appDatabaseProvider must be overridden at app startup');
});

final bookRepositoryProvider = Provider<BookRepository>((ref) {
  final database = ref.watch(appDatabaseProvider);
  return BookRepository(database.db);
});

final sourceRepoManagerProvider = Provider<SourceRepoManager>((ref) {
  final database = ref.watch(appDatabaseProvider);
  return SourceRepoManager(db: database.db);
});

final sourceHttpClientProvider = Provider<SourceHttpClient>((ref) {
  return SourceHttpClient();
});

final sourceServiceProvider = Provider<SourceService>((ref) {
  return SourceService(httpClient: ref.watch(sourceHttpClientProvider));
});

final allSourcesProvider = FutureProvider<List<SourcePluginRecord>>((ref) async {
  return ref.watch(sourceRepoManagerProvider).listSources();
});

final enabledSourcesProvider =
    FutureProvider<List<SourcePluginRecord>>((ref) async {
  return ref.watch(sourceRepoManagerProvider).listSources(enabledOnly: true);
});

final selectedExploreSourceIdProvider = StateProvider<String?>((ref) => null);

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
  ReaderSettingsNotifier() : super(const ReaderSettings());

  void setFontSize(double size) =>
      state = state.copyWith(fontSize: size.clamp(12.0, 32.0));

  void setLineHeight(double height) =>
      state = state.copyWith(lineHeight: height.clamp(1.2, 2.4));

  void setColorTheme(int id) => state = state.copyWith(colorThemeId: id);

  void setFontFamily(String family) {
    if (ReaderFonts.openVietnameseFonts.contains(family)) {
      state = state.copyWith(fontFamily: family);
    }
  }

  void setPagedMode(bool paged) => state = state.copyWith(isPagedMode: paged);
}

final readerSettingsProvider =
    StateNotifierProvider<ReaderSettingsNotifier, ReaderSettings>(
  (ref) => ReaderSettingsNotifier(),
);
