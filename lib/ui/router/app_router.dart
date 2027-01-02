import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../book_detail/book_content_search_screen.dart';
import '../book_detail/book_detail_screen.dart';
import '../explore/explore_screen.dart';
import '../library/import_shelf_screen.dart';
import '../library/library_screen.dart';
import '../library/shelf_sort_screen.dart';
import '../ranking/ranking_screen.dart';
import '../reader/reader_screen.dart';
import '../reader/replace_rules_screen.dart';
import '../search/search_screen.dart';
import '../settings/ai_onboarding_screen.dart';
import '../settings/backup_restore_screen.dart';
import '../settings/cloudflare_verify_screen.dart';
import '../settings/diagnostics_log_screen.dart';
import '../settings/download_queue_screen.dart';
import '../settings/glossary_screen.dart';
import '../settings/offline_dict_manager_screen.dart';
import '../settings/settings_screen.dart';
import '../settings/source_manager_screen.dart';
import '../settings/token_stats_screen.dart';

class AppShell extends StatelessWidget {
  const AppShell({required this.navigationShell, super.key});

  final StatefulNavigationShell navigationShell;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: navigationShell,
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: navigationShell.currentIndex,
        onTap: (index) => navigationShell.goBranch(
          index,
          initialLocation: index == navigationShell.currentIndex,
        ),
        items: const [
          BottomNavigationBarItem(icon: Icon(Icons.menu_book), label: 'Tủ Truyện'),
          BottomNavigationBarItem(icon: Icon(Icons.explore), label: 'Khám Phá'),
          BottomNavigationBarItem(icon: Icon(Icons.star), label: 'Xếp Hạng'),
          BottomNavigationBarItem(icon: Icon(Icons.settings), label: 'Cài Đặt'),
        ],
      ),
    );
  }
}

class PlaceholderTabScreen extends StatelessWidget {
  const PlaceholderTabScreen({required this.title, super.key});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: Center(child: Text('$title — OpenNovelAI')),
    );
  }
}

GoRouter createAppRouter({String initialLocation = '/library'}) {
  return GoRouter(
    initialLocation: initialLocation,
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            AppShell(navigationShell: navigationShell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/library',
                builder: (context, state) => const LibraryScreen(),
                routes: [
                  GoRoute(
                    path: 'import',
                    builder: (context, state) => const ImportShelfScreen(),
                  ),
                  GoRoute(
                    path: 'sort',
                    builder: (context, state) => const ShelfSortScreen(),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/explore',
                builder: (context, state) => const ExploreScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/ranking',
                builder: (context, state) => const RankingScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/settings',
                builder: (context, state) => const SettingsScreen(),
                routes: [
                  GoRoute(
                    path: 'ai-setup',
                    builder: (context, state) => const AiOnboardingScreen(),
                  ),
                  GoRoute(
                    path: 'sources',
                    builder: (context, state) => const SourceManagerScreen(),
                  ),
                  GoRoute(
                    path: 'backup',
                    builder: (context, state) => const BackupRestoreScreen(),
                  ),
                  GoRoute(
                    path: 'stats',
                    builder: (context, state) => const TokenStatsScreen(),
                  ),
                  GoRoute(
                    path: 'offline-dict',
                    builder: (context, state) =>
                        const OfflineDictManagerScreen(),
                  ),
                  GoRoute(
                    path: 'diagnostics',
                    builder: (context, state) => const DiagnosticsLogScreen(),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/book/:bookId',
        builder: (context, state) => BookDetailScreen(
          bookId: state.pathParameters['bookId']!,
        ),
        routes: [
          GoRoute(
            path: 'search',
            builder: (context, state) => BookContentSearchScreen(
              bookId: state.pathParameters['bookId']!,
            ),
          ),
        ],
      ),
      GoRoute(
        path: '/reader/:bookId/:chapterId',
        builder: (context, state) => ReaderScreen(
          bookId: state.pathParameters['bookId']!,
          chapterId: state.pathParameters['chapterId']!,
        ),
      ),
      GoRoute(
        path: '/replace-rules',
        builder: (context, state) => const ReplaceRulesScreen(),
      ),
      GoRoute(
        path: '/replace-rules/:bookId',
        builder: (context, state) => ReplaceRulesScreen(
          bookId: state.pathParameters['bookId'],
        ),
      ),
      GoRoute(
        path: '/glossary',
        builder: (context, state) => const GlossaryScreen(),
      ),
      GoRoute(
        path: '/glossary/:bookId',
        builder: (context, state) => GlossaryScreen(
          bookId: state.pathParameters['bookId'],
        ),
      ),
      GoRoute(
        path: '/queue',
        builder: (context, state) => const DownloadQueueScreen(),
      ),
      GoRoute(
        path: '/search',
        builder: (context, state) => SearchScreen(
          initialQuery: state.uri.queryParameters['q'],
          bindBookId: state.uri.queryParameters['bindBookId'],
        ),
      ),
      GoRoute(
        path: '/cloudflare-verify',
        builder: (context, state) => CloudflareVerifyScreen(
          sourceId: state.uri.queryParameters['sourceId'] ?? '',
          url: state.uri.queryParameters['url'] ?? '',
        ),
      ),
    ],
  );
}
