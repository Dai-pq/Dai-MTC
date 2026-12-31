import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/parser/source_repo_manager.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/backup_service.dart';
import 'package:open_novel_ai/core/storage/book_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
  });

  test('BackupService exports full data stripping Cookie/Authorization and restores cleanly into fresh DB',
      () async {
    final db1 = await AppDatabase.openInMemory();
    addTearDown(db1.close);
    final repo1 = BookRepository(db1.db);
    final srcMgr1 = SourceRepoManager(db: db1.db);

    await srcMgr1.importFromJsonString('''
    {
      "id": "src_bk_1",
      "name": "Backup Source",
      "base_url": "https://backup.invalid",
      "headers": {
        "Referer": "https://backup.invalid/",
        "Cookie": "cf_clearance=MUST_NOT_EXPORT",
        "Authorization": "Bearer AIzaSecretToken"
      }
    }
    ''');

    await repo1.upsertBook(
      const BookRecord(
        id: 'bk_1',
        sourceId: 'src_bk_1',
        url: 'https://backup.invalid/book/1',
        bookIdentityKey: 'backup|author',
        title: 'Truyện Sao Lưu',
        author: 'Tác Giả',
        inHistory: true,
        inBookmark: true,
        lastReadChapterIdx: 42,
        totalChapters: 200,
      ),
    );
    await repo1.upsertGlossaryTermRecord(
      const GlossaryTermRecord(
        id: 'gl_bk_1',
        bookId: 'bk_1',
        src: '林风',
        vi: 'Lâm Phong',
        type: 'name',
        locked: true,
        hits: 3,
      ),
    );
    await db1.db.insert('replace_rules', {
      'id': 'rr_bk_1',
      'scope': 'book',
      'book_id': 'bk_1',
      'pattern': 'lỗi cũ',
      'replacement': 'chữ mới',
      'is_regex': 0,
      'whole_word': 1,
      'case_sensitive': 0,
      'priority': 10,
      'is_enabled': 1,
      'created_at': 1,
    });
    await repo1.setSetting('reader.font_family', 'Literata');

    final exported = await BackupService.exportBackup(db1.db);
    expect(exported.sourcesCount, 1);
    expect(exported.booksCount, 1);
    expect(exported.glossaryCount, 1);
    expect(exported.replaceRulesCount, 1);
    // Tuyệt đối không lộ cookie hoặc token nhạy cảm trong tệp JSON sao lưu!
    expect(exported.jsonText, isNot(contains('MUST_NOT_EXPORT')));
    expect(exported.jsonText, isNot(contains('AIzaSecretToken')));
    expect(exported.jsonText, isNot(contains('Authorization')));
    expect(exported.jsonText, contains('Referer'));

    // Khôi phục sang 1 DB mới hoàn toàn trống.
    final db2 = await AppDatabase.openInMemory();
    addTearDown(db2.close);
    final report = await BackupService.importBackup(db2.db, exported.jsonText);
    expect(report.sourcesRestored, 1);
    expect(report.booksRestored, 1);
    expect(report.glossaryRestored, 1);
    expect(report.replaceRulesRestored, 1);
    expect(report.settingsRestored, 1);

    final repo2 = BookRepository(db2.db);
    final restoredBook = await repo2.getBook('bk_1');
    expect(restoredBook?.title, 'Truyện Sao Lưu');
    expect(restoredBook?.lastReadChapterIdx, 42);
    expect(restoredBook?.inBookmark, isTrue);
    expect((await repo2.listGlossaryTerms('bk_1')).single.vi, 'Lâm Phong');
    expect((await repo2.listReplaceRules(bookId: 'bk_1')).single.replacement, 'chữ mới');
    expect(await repo2.getSetting('reader.font_family'), 'Literata');
  });
}
