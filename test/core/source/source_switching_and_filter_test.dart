import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/ai/translation_engine.dart';
import 'package:open_novel_ai/core/ai/translation_engine_factory.dart';
import 'package:open_novel_ai/core/parser/source_repo_manager.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/book_repository.dart';
import 'package:open_novel_ai/ui/widgets/book_filter_sheet.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() => sqfliteFfiInit());

  group('Source switching preserving progress (P0-3 / P2-3)', () {
    test('bindPendingBook clears stale chapters on source change while keeping progress, glossary & replace rules', () async {
      final db = await AppDatabase.openInMemory();
      addTearDown(db.close);
      final repo = BookRepository(db.db);
      final srcMgr = SourceRepoManager(db: db.db);

      await srcMgr.importFromJsonString('''
      {
        "repo_name": "Switch Test",
        "sources": [
          { "id": "src_old", "name": "Old Source", "base_url": "https://old.invalid", "lang": "zh" },
          { "id": "src_new", "name": "New Source", "base_url": "https://new.invalid", "lang": "zh" }
        ]
      }
      ''');

      await repo.upsertBook(
        const BookRecord(
          id: 'bk_switch',
          sourceId: 'src_old',
          url: 'https://old.invalid/book/1',
          bookIdentityKey: 'switch|author',
          title: 'Truyện Đổi Nguồn',
          author: 'Tác Giả',
          inHistory: true,
          inBookmark: true,
          notifyEnabled: true,
          lastReadChapterIdx: 120,
          totalChapters: 300,
        ),
      );
      await repo.upsertChapters('bk_switch', const [
        ChapterRecord(
          id: 'ch_old_1',
          bookId: 'bk_switch',
          idx: 1,
          title: 'Ch 1 Old',
          url: 'https://old.invalid/book/1/ch1',
        ),
      ]);
      await repo.upsertGlossaryTermRecord(
        const GlossaryTermRecord(
          id: 'gl_sw_1',
          bookId: 'bk_switch',
          src: '陆清羽',
          vi: 'Lục Thanh Vũ',
          type: 'char_f',
          locked: true,
        ),
      );
      await db.db.insert('replace_rules', {
        'id': 'rr_sw_1',
        'scope': 'book',
        'book_id': 'bk_switch',
        'pattern': 'lỗi cũ',
        'replacement': 'đúng mới',
        'is_regex': 0,
        'whole_word': 1,
        'case_sensitive': 0,
        'priority': 1,
        'is_enabled': 1,
        'created_at': 1,
      });

      // Chuyển sang nguồn mới
      await repo.bindPendingBook(
        bookId: 'bk_switch',
        sourceId: 'src_new',
        url: 'https://new.invalid/book/99',
        title: 'Truyện Đổi Nguồn',
      );

      final updated = await repo.getBook('bk_switch');
      expect(updated?.sourceId, 'src_new');
      expect(updated?.url, 'https://new.invalid/book/99');
      // Tiến độ đọc, bookmark, chuông, Glossary & Replace Rules giữ nguyên 100%!
      expect(updated?.lastReadChapterIdx, 120);
      expect(updated?.inBookmark, isTrue);
      expect(updated?.inHistory, isTrue);
      expect(updated?.notifyEnabled, isTrue);
      // Danh sách chương cũ của nguồn cũ được xóa sạch để đồng bộ TOC mới
      expect(updated?.totalChapters, 0);
      expect(await repo.listChapters('bk_switch'), isEmpty);
      expect((await repo.listGlossaryTerms('bk_switch')).single.vi, 'Lục Thanh Vũ');
      expect((await repo.listReplaceRules(bookId: 'bk_switch')).single.replacement, 'đúng mới');
    });
  });

  group('BookFilterCriteria (Advanced Filter P1-1)', () {
    const items = [
      ExploreBookItem(
        sourceId: 's_zh',
        url: '/1',
        title: 'Thanh Phong Kiếm Đạo',
        genre: 'Tiên hiệp',
        status: 'ongoing',
        rating: 4.5,
        totalChapters: 500,
      ),
      ExploreBookItem(
        sourceId: 's_vi',
        url: '/2',
        title: 'Hệ Thống Đô Thị',
        genre: 'Đô thị',
        status: 'completed',
        rating: 4.9,
        totalChapters: 1200,
      ),
      ExploreBookItem(
        sourceId: 's_ko',
        url: '/3',
        title: 'Thợ Săn Hầm Ngục',
        genre: 'Hunter Hệ thống',
        status: 'completed',
        rating: 4.7,
        totalChapters: 320,
      ),
    ];

    const langs = {'s_zh': 'zh', 's_vi': 'vi', 's_ko': 'ko'};

    test('filters by status, genre, and source language and sorts accurately', () {
      const completedRating = BookFilterCriteria(
        status: 'completed',
        sortMode: BookSortMode.highestRating,
      );
      final r1 = completedRating.apply(items, sourceLangBySourceId: langs);
      expect(r1.map((e) => e.title), ['Hệ Thống Đô Thị', 'Thợ Săn Hầm Ngục']);

      const koOnly = BookFilterCriteria(sourceLang: 'ko', genreKeyword: 'hệ thống');
      final r2 = koOnly.apply(items, sourceLangBySourceId: langs);
      expect(r2.map((e) => e.title), ['Thợ Săn Hầm Ngục']);

      const mostChapters = BookFilterCriteria(sortMode: BookSortMode.mostChapters);
      final r3 = mostChapters.apply(items, sourceLangBySourceId: langs);
      expect(r3.first.totalChapters, 1200);
      expect(r3.last.totalChapters, 320);
    });

    test('TranslationEngineFactory recognizes VietPhrase Offline and Ollama as 0-key', () {
      expect(
        TranslationEngineFactory.requiresApiKeyFor(AiProviderKind.vietphraseOffline),
        isFalse,
      );
      expect(
        TranslationEngineFactory.requiresApiKeyFor(AiProviderKind.ollama),
        isFalse,
      );
      expect(
        TranslationEngineFactory.requiresApiKeyFor(AiProviderKind.gemini),
        isTrue,
      );
    });
  });
}
