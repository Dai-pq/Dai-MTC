import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'core/diagnostics/app_error_buffer.dart';
import 'core/storage/app_database.dart';
import 'core/storage/book_repository.dart';
import 'core/storage/providers.dart';
import 'ui/router/app_router.dart';
import 'ui/theme/app_theme.dart';
import 'workers/notification_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  installGlobalErrorHandlers();
  final database = await AppDatabase.openDefault();
  var savedAutoConvertMetadata = true;
  try {
    final raw = await BookRepository(database.db)
        .getSetting(AutoConvertMetadataNotifier.settingKey);
    if (raw != null) {
      savedAutoConvertMetadata = raw != '0';
    }
  } catch (_) {}
  // Khởi tạo thông báo cục bộ & lịch kiểm tra chương mới không chặn UI.
  unawaited(
    NewChapterBackgroundScheduler.initializeOnStartup(database)
        .catchError((_) {}),
  );
  runApp(
    ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        autoConvertMetadataInitialProvider
            .overrideWithValue(savedAutoConvertMetadata),
      ],
      child: const OpenNovelAiApp(),
    ),
  );
}

class OpenNovelAiApp extends StatefulWidget {
  const OpenNovelAiApp({
    this.initialLocation = '/library',
    super.key,
  });

  final String initialLocation;

  @override
  State<OpenNovelAiApp> createState() => _OpenNovelAiAppState();
}

class _OpenNovelAiAppState extends State<OpenNovelAiApp> {
  late final GoRouter _router = createAppRouter(
    initialLocation: widget.initialLocation,
  );

  @override
  void dispose() {
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'OpenNovelAI',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.dark(),
      routerConfig: _router,
    );
  }
}
