import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/storage/app_database.dart';
import 'core/storage/providers.dart';
import 'ui/router/app_router.dart';
import 'ui/theme/app_theme.dart';
import 'workers/notification_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final database = await AppDatabase.openDefault();
  // Khởi tạo thông báo cục bộ & lịch kiểm tra chương mới không chặn UI.
  unawaited(
    NewChapterBackgroundScheduler.initializeOnStartup(database)
        .catchError((_) {}),
  );
  runApp(
    ProviderScope(
      overrides: [appDatabaseProvider.overrideWithValue(database)],
      child: const OpenNovelAiApp(),
    ),
  );
}

class OpenNovelAiApp extends StatelessWidget {
  const OpenNovelAiApp({super.key});

  @override
  Widget build(BuildContext context) {
    final router = createAppRouter();
    return MaterialApp.router(
      title: 'OpenNovelAI',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.dark(),
      routerConfig: router,
    );
  }
}
