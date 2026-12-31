import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:open_novel_ai/core/parser/source_repo_manager.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/backup_service.dart';
import 'package:open_novel_ai/core/storage/book_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
  });

  group('SEC-02 backup validation', () {
    late Database db;

    setUp(() async {
      final appDb = await AppDatabase.openInMemory();
      addTearDown(appDb.close);
      db = appDb.db;
    });

    for (final multibyte in [false, true]) {
      test('Rejects oversized backup before decoding (UTF-8=$multibyte)',
          () async {
        final rawJson = multibyte
            ? '山' * (BackupService.maxBackupBytes ~/ 3 + 1)
            : 'x' * (BackupService.maxBackupBytes + 1);
        if (multibyte) {
          expect(rawJson.length, lessThan(BackupService.maxBackupBytes));
        }

        await expectLater(
          BackupService.importBackup(db, rawJson),
          throwsA(isA<FormatException>().having(
            (error) => error.message,
            'message',
            'Tệp sao lưu vượt quá giới hạn 15 MB.',
          )),
        );
        expect(await db.query('books'), isEmpty);
      });
    }

    test('Accepts a valid backup at exactly the byte limit', () async {
      final payload = jsonEncode({'backup_version': 1});
      final rawJson =
          payload + ' ' * (BackupService.maxBackupBytes - payload.length);

      final report = await BackupService.importBackup(db, rawJson);

      expect(report.booksRestored, 0);
    });

    test('Filters unsafe source and repository URLs and malformed mirrors',
        () async {
      const unsafeUrls = [
        'file:///etc/passwd',
        'javascript:alert(1)',
        'https:///missing-host',
        'ftp://example.invalid',
        '//example.invalid',
      ];
      const safeRepoUrls = [
        'https://example.invalid/index.json',
        'http://example.invalid/index.json',
        'local://manual-source',
      ];
      const badMirrors = ['[invalid', '{}', 'null', '42'];
      final report = await BackupService.importBackup(db, jsonEncode({
        'backup_version': 1,
        'source_repos': [
          for (var i = 0; i < unsafeUrls.length; i++)
            {'id': 'bad_repo_$i', 'name': 'Unsafe', 'url': unsafeUrls[i]},
          for (var i = 0; i < safeRepoUrls.length; i++)
            {'id': 'repo_$i', 'name': 'Safe', 'url': safeRepoUrls[i]},
        ],
        'sources': [
          for (var i = 0; i < unsafeUrls.length; i++)
            {'id': 'bad_source_$i', 'name': 'Unsafe', 'base_url': unsafeUrls[i]},
          {
            'id': 'safe_source',
            'repo_id': 'repo_2',
            'name': 'Safe',
            'base_url': 'https://example.invalid',
            'mirror_urls_json': jsonEncode([
              'https://ok.example.invalid',
              'file:///etc/passwd',
              'javascript:x',
              42,
              null,
            ]),
          },
          for (var i = 0; i < badMirrors.length; i++)
            {
              'id': 'bad_mirrors_$i',
              'name': 'Safe base URL',
              'base_url': 'http://example.invalid',
              'mirror_urls_json': badMirrors[i],
            },
        ],
      }));

      expect(report.sourcesRestored, 1 + badMirrors.length);
      expect((await db.query('source_repos')).map((row) => row['url']),
          unorderedEquals(safeRepoUrls));
      final sources = await db.query('sources');
      expect(sources, hasLength(1 + badMirrors.length));
      final safe = sources.singleWhere((row) => row['id'] == 'safe_source');
      expect(safe['repo_id'], 'repo_2');
      expect(safe['mirror_urls_json'], '["https://ok.example.invalid"]');
      expect(
        sources
            .where((row) => row['id'] != 'safe_source')
            .map((row) => row['mirror_urls_json']),
        everyElement('[]'),
      );
      expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
    });

    test('Skips orphan children while restoring valid and global rows', () async {
      final report = await BackupService.importBackup(db, jsonEncode({
        'backup_version': 1,
        'books': [
          {'id': 'valid_book', 'title': 'Valid book'},
        ],
        'reading_progress': [
          {'book_id': 'missing_book'},
          {'book_id': 'valid_book', 'chapter_id': 'missing_chapter'},
        ],
        'glossary_terms': [
          {'id': 'orphan', 'book_id': 'missing_book', 'src': '山', 'vi': 'núi'},
          {'id': 'valid', 'book_id': 'valid_book', 'src': '山', 'vi': 'núi'},
          {'id': 'global', 'book_id': null, 'src': '水', 'vi': 'nước'},
          {'id': 'empty', 'book_id': '', 'src': '火', 'vi': 'lửa'},
        ],
        'replace_rules': [
          for (final bookId in ['missing_book', '', null])
            {
              'id': 'orphan_$bookId',
              'scope': 'book',
              'book_id': bookId,
              'pattern': 'orphan',
            },
          {
            'id': 'valid',
            'scope': 'unknown',
            'book_id': 'valid_book',
            'pattern': 'valid',
          },
          {
            'id': 'global',
            'scope': 'global',
            'book_id': 'missing_book',
            'pattern': 'global',
          },
        ],
        'app_settings': [
          {'key': 'reader.font_family', 'value': 'Literata'},
        ],
      }));

      expect(report.booksRestored, 1);
      expect(report.progressRestored, 1);
      expect(report.glossaryRestored, 3);
      expect(report.replaceRulesRestored, 2);
      expect(report.settingsRestored, 1);
      final progress = (await db.query('reading_progress')).single;
      expect(progress['book_id'], 'valid_book');
      expect(progress['chapter_id'], isNull);
      final glossary = await db.query('glossary_terms');
      expect(glossary, hasLength(3));
      for (final id in ['global', 'empty']) {
        expect(glossary.singleWhere((row) => row['id'] == id)['book_id'], isNull);
      }
      final rules = await db.query('replace_rules');
      expect(rules, hasLength(2));
      final global = rules.singleWhere((row) => row['id'] == 'global');
      expect(global['book_id'], isNull);
      expect(global['scope'], 'global');
      expect(rules.singleWhere((row) => row['id'] == 'valid')['scope'], 'book');
      expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
    });

    for (final scope in ['global', 'book']) {
      test('Merges $scope rules by pattern and skips invalid regex', () async {
        await db.insert('books', {
          'id': 'local_book',
          'title': 'Local',
          'book_identity_key': 'local',
        });
        final bookId = scope == 'global' ? null : 'local_book';
        await db.insert('replace_rules', {
          'id': 'local_rule',
          'scope': scope,
          'book_id': bookId,
          'pattern': 'old',
          'replacement': 'local',
          'created_at': 1000,
        });
        for (final incomingId in ['incoming_a', 'incoming_b', 'incoming_b']) {
          final report = await BackupService.importBackup(db, jsonEncode({
            'backup_version': 1,
            'replace_rules': [
              {
                'id': incomingId,
                'scope': scope,
                'book_id': bookId,
                'pattern': 'old',
                'replacement': incomingId,
                'is_regex': 1,
                'whole_word': 0,
                'case_sensitive': 1,
                'priority': 7,
                'is_enabled': 0,
                'created_at': 9999,
              },
              {
                'id': 'local_rule',
                'scope': scope,
                'book_id': bookId,
                'pattern': '[unclosed',
                'is_regex': 1,
              },
            ],
          }));

          expect(report.replaceRulesRestored, 1);
          final rule = (await db.query('replace_rules')).single;
          expect(rule, {
            'id': 'local_rule',
            'scope': scope,
            'book_id': bookId,
            'pattern': 'old',
            'replacement': incomingId,
            'is_regex': 1,
            'whole_word': 0,
            'case_sensitive': 1,
            'priority': 7,
            'is_enabled': 0,
            'created_at': 1000,
          });
        }
      });
    }

    test('Rule ID collisions preserve unrelated patterns and scopes', () async {
      await db.insert('books', {
        'id': 'local_book',
        'title': 'Local',
        'book_identity_key': 'local',
      });
      await db.insert('replace_rules', {
        'id': 'shared_id',
        'scope': 'global',
        'pattern': 'same',
        'replacement': 'local',
        'created_at': 1000,
      });
      final before = (await db.query('replace_rules')).single;
      final backup = jsonEncode({
        'backup_version': 1,
        'replace_rules': [
          {
            'id': 'shared_id',
            'scope': 'book',
            'book_id': 'local_book',
            'pattern': 'same',
            'replacement': 'book replacement',
          },
          {
            'id': 'shared_id',
            'scope': 'global',
            'pattern': '[unclosed',
            'is_regex': 0,
            'replacement': 'literal brackets',
          },
        ],
      });

      await BackupService.importBackup(db, backup);
      final rows = await db.query('replace_rules', orderBy: 'id');
      expect(rows, hasLength(3));
      expect(rows.singleWhere((row) => row['id'] == 'shared_id'), before);
      final restored = rows.where((row) => row['id'] != 'shared_id');
      expect(restored.map((row) => row['id']),
          everyElement(startsWith('rr_restore_')));
      expect(rows.singleWhere((row) => row['scope'] == 'book')['replacement'],
          'book replacement');
      expect(
          rows.singleWhere((row) => row['pattern'] == '[unclosed')['is_regex'], 0);
      await BackupService.importBackup(db, backup);
      expect(await db.query('replace_rules', orderBy: 'id'), rows);
      expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
    });
  });

  group('SYNC-02 backup merge', () {
    late Database db;

    setUp(() async {
      final appDb = await AppDatabase.openInMemory();
      addTearDown(appDb.close);
      db = appDb.db;
      await db.insert('books', {
        'id': 'local_book',
        'title': 'Local book',
        'book_identity_key': 'local|book',
      });
    });

    for (final scenario in const [
      (
        label: 'newer timestamp wins over higher index',
        localIdx: 50,
        localAt: 1000,
        incomingIdx: 20,
        incomingAt: 3000,
        expectedIdx: 20,
        expectedAt: 3000,
      ),
      (
        label: 'equal timestamps',
        localIdx: 12,
        localAt: 2000,
        incomingIdx: 35,
        incomingAt: 2000,
        expectedIdx: 35,
        expectedAt: 2000,
      ),
      (
        label: 'both timestamps null',
        localIdx: 12,
        localAt: null,
        incomingIdx: 35,
        incomingAt: null,
        expectedIdx: 35,
        expectedAt: null,
      ),
      (
        label: 'local timestamp null',
        localIdx: 50,
        localAt: null,
        incomingIdx: 20,
        incomingAt: 1000,
        expectedIdx: 50,
        expectedAt: 1000,
      ),
      (
        label: 'incoming timestamp null',
        localIdx: 12,
        localAt: 2000,
        incomingIdx: 35,
        incomingAt: null,
        expectedIdx: 35,
        expectedAt: 2000,
      ),
      (
        label: 'equal timestamps preserve higher local index',
        localIdx: 50,
        localAt: 2000,
        incomingIdx: 20,
        incomingAt: 2000,
        expectedIdx: 50,
        expectedAt: 2000,
      ),
    ]) {
      test('Book reading position: ${scenario.label}', () async {
        await db.update('books', {
          'last_read_chapter_idx': scenario.localIdx,
          'last_read_at': scenario.localAt,
        }, where: 'id = ?', whereArgs: ['local_book']);

        await BackupService.importBackup(db, jsonEncode({
          'backup_version': 1,
          'books': [
            {
              'id': 'local_book',
              'title': 'Restored book',
              'last_read_chapter_idx': scenario.incomingIdx,
              'last_read_at': scenario.incomingAt,
            },
          ],
        }));

        final book = (await db.query('books')).single;
        expect(book['last_read_chapter_idx'], scenario.expectedIdx);
        expect(book['last_read_at'], scenario.expectedAt);
      });
    }

    for (final scenario in const [
      (
        localFlag: 1,
        incomingFlag: 0,
        localCount: 200,
        incomingCount: 100,
        localAt: 3000,
        incomingAt: 1000,
        expectedFlag: 1,
        expectedCount: 200,
        expectedAt: 3000,
      ),
      (
        localFlag: 0,
        incomingFlag: 1,
        localCount: 100,
        incomingCount: 200,
        localAt: 1000,
        incomingAt: 3000,
        expectedFlag: 1,
        expectedCount: 200,
        expectedAt: 3000,
      ),
      (
        localFlag: 0,
        incomingFlag: 0,
        localCount: 0,
        incomingCount: 0,
        localAt: null,
        incomingAt: 3000,
        expectedFlag: 0,
        expectedCount: 0,
        expectedAt: 3000,
      ),
      (
        localFlag: 1,
        incomingFlag: 1,
        localCount: 200,
        incomingCount: 200,
        localAt: 3000,
        incomingAt: null,
        expectedFlag: 1,
        expectedCount: 200,
        expectedAt: 3000,
      ),
    ]) {
      test('Book shelf state merges $scenario', () async {
        await db.update('books', {
          'in_history': scenario.localFlag,
          'in_bookmark': scenario.localFlag,
          'notify_enabled': scenario.localFlag,
          'total_chapters': scenario.localCount,
          'bookmarked_at': scenario.localAt,
          'last_check_at': scenario.localAt,
        }, where: 'id = ?', whereArgs: ['local_book']);

        await BackupService.importBackup(db, jsonEncode({
          'backup_version': 1,
          'books': [
            {
              'id': 'local_book',
              'title': 'Restored book',
              'in_history': scenario.incomingFlag,
              'in_bookmark': scenario.incomingFlag,
              'notify_enabled': scenario.incomingFlag,
              'total_chapters': scenario.incomingCount,
              'bookmarked_at': scenario.incomingAt,
              'last_check_at': scenario.incomingAt,
            },
          ],
        }));

        final book = (await db.query('books')).single;
        for (final flag in ['in_history', 'in_bookmark', 'notify_enabled']) {
          expect(book[flag], scenario.expectedFlag, reason: flag);
        }
        expect(book['total_chapters'], scenario.expectedCount);
        expect(book['bookmarked_at'], scenario.expectedAt);
        expect(book['last_check_at'], scenario.expectedAt);
      });
    }

    group('Reading progress', () {
      setUp(() async {
        await db.update('books', {
          'last_read_chapter_idx': 50,
          'last_read_at': 2000,
        }, where: 'id = ?', whereArgs: ['local_book']);
        await db.insert('books', {
          'id': 'other_book',
          'title': 'Other book',
          'book_identity_key': 'other|book',
        });
        for (final chapterId in ['ch_50', 'ch_backup', 'ch_other_book']) {
          await db.insert('chapters', {
            'id': chapterId,
            'book_id': chapterId == 'ch_other_book' ? 'other_book' : 'local_book',
            'idx': 50,
            'title': 'Sample chapter',
            'url': 'https://example.invalid/chapter/$chapterId',
          });
        }
        await db.insert('reading_progress', {
          'book_id': 'local_book',
          'chapter_id': 'ch_50',
          'scroll_percent': 0.7,
          'scroll_offset': 70.0,
          'updated_at': 2000,
        });
      });

      test('Older backup preserves book position and entire local progress',
          () async {
        final before = await db.query('reading_progress');
        final report = await BackupService.importBackup(db, jsonEncode({
          'backup_version': 1,
          'books': [
            {
              'id': 'local_book',
              'title': 'Restored book',
              'last_read_chapter_idx': 20,
              'last_read_at': 1000,
            },
          ],
          'reading_progress': [
            {
              'book_id': 'local_book',
              'chapter_id': 'ch_backup',
              'scroll_percent': 0.2,
              'scroll_offset': 20.0,
              'updated_at': 1000,
            },
          ],
        }));

        final book = (await db.query('books',
            where: 'id = ?', whereArgs: ['local_book'])).single;
        expect(book['last_read_chapter_idx'], 50);
        expect(book['last_read_at'], 2000);
        expect(await db.query('reading_progress'), before);
        expect(report.progressRestored, 0);
        expect(await db.query('chapters'), hasLength(3));
        expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
      });

      for (final incomingChapter in [
        null,
        'ch_other_missing',
        'ch_other_book',
        'ch_backup',
      ]) {
        for (final localUpdatedAt in [1000, 3000]) {
          test('Newer or equal progress validates $incomingChapter '
              'with local timestamp $localUpdatedAt', () async {
            await db.update('reading_progress', {
              'updated_at': localUpdatedAt,
            }, where: 'book_id = ?', whereArgs: ['local_book']);

            final report = await BackupService.importBackup(db, jsonEncode({
              'backup_version': 1,
              'reading_progress': [
                {
                  'book_id': 'local_book',
                  'chapter_id': incomingChapter,
                  'scroll_percent': 0.9,
                  'scroll_offset': 90.0,
                  'updated_at': 3000,
                },
              ],
            }));

            final progress = (await db.query('reading_progress')).single;
            expect(progress['chapter_id'],
                incomingChapter == 'ch_backup' ? 'ch_backup' : 'ch_50');
            expect(progress['scroll_percent'], 0.9);
            expect(progress['scroll_offset'], 90.0);
            expect(progress['updated_at'], 3000);
            expect(report.progressRestored, 1);
            expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
          });
        }
      }

      for (final hasExistingProgress in [false, true]) {
        for (final incomingChapter in [
          null,
          'ch_other_missing',
          'ch_other_book',
          'ch_backup',
        ]) {
          test('Progress without a valid local chapter: '
              'existing=$hasExistingProgress, incoming=$incomingChapter',
              () async {
            if (hasExistingProgress) {
              // The FK permits a chapter from another book; restore must not.
              await db.update('reading_progress', {
                'chapter_id': 'ch_other_book',
              }, where: 'book_id = ?', whereArgs: ['local_book']);
            } else {
              await db.delete('reading_progress',
                  where: 'book_id = ?', whereArgs: ['local_book']);
            }

            await BackupService.importBackup(db, jsonEncode({
              'backup_version': 1,
              'reading_progress': [
                {
                  'book_id': 'local_book',
                  'chapter_id': incomingChapter,
                  'scroll_percent': 0.9,
                  'scroll_offset': 90.0,
                  'updated_at': 3000,
                },
              ],
            }));

            final progress = (await db.query('reading_progress')).single;
            expect(progress['chapter_id'],
                incomingChapter == 'ch_backup' ? 'ch_backup' : isNull);
            expect(progress['scroll_percent'], 0.9);
            expect(progress['scroll_offset'], 90.0);
            expect(progress['updated_at'], 3000);
            expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
          });
        }
      }
    });

    group('Local cover paths', () {
      late Directory tempDir;
      late String localPath;
      late String incomingPath;
      late String missingPath;

      setUp(() async {
        tempDir = await Directory.systemTemp.createTemp('backup_merge_cover_');
        addTearDown(() => tempDir.delete(recursive: true));
        localPath = (await File(p.join(tempDir.path, 'local.cover'))
            .writeAsString('local cover fixture')).path;
        incomingPath = (await File(p.join(tempDir.path, 'incoming.cover'))
            .writeAsString('incoming cover fixture')).path;
        missingPath = p.join(tempDir.path, 'missing.cover');
      });

      for (final incoming in ['null', 'missing', 'valid', 'same', 'traversal']) {
        test('Existing cover survives $incoming backup cover', () async {
          await db.update('books', {'cover_local_path': localPath},
              where: 'id = ?', whereArgs: ['local_book']);
          final incomingPaths = <String, String?>{
            'null': null,
            'missing': missingPath,
            'valid': incomingPath,
            'same': localPath,
            'traversal': '../../secret.txt',
          };

          await BackupService.importBackup(db, jsonEncode({
            'backup_version': 1,
            'books': [
              {
                'id': 'local_book',
                'title': 'Restored book',
                'cover_local_path': incomingPaths[incoming],
              },
            ],
          }));

          expect((await db.query('books')).single['cover_local_path'], localPath);
        });
      }

      for (final local in ['null', 'empty', 'missing']) {
        for (final incomingExists in [false, true]) {
          test('Unavailable $local cover discards incoming file '
              '(exists=$incomingExists)', () async {
            await db.update('books', {
              'cover_local_path': local == 'empty'
                  ? ''
                  : local == 'missing'
                      ? missingPath
                      : null,
            }, where: 'id = ?', whereArgs: ['local_book']);

            await BackupService.importBackup(db, jsonEncode({
              'backup_version': 1,
              'books': [
                {
                  'id': 'local_book',
                  'title': 'Restored book',
                  'cover_local_path': incomingExists ? incomingPath : missingPath,
                },
              ],
            }));

            expect((await db.query('books')).single['cover_local_path'],
                isNull);
          });
        }
      }

      test('New books discard missing, existing and traversal backup paths',
          () async {
        await BackupService.importBackup(db, jsonEncode({
          'backup_version': 1,
          'books': [
            {
              'id': 'new_book',
              'title': 'New book',
              'cover_local_path': missingPath,
            },
            {
              'id': 'existing_file',
              'title': 'New book',
              'cover_local_path': incomingPath,
            },
            {
              'id': 'traversal',
              'title': 'New book',
              'cover_local_path': '../../secret.txt',
            },
          ],
        }));

        final books = await db.query('books');
        expect(books, hasLength(4));
        expect(books.map((row) => row['cover_local_path']), everyElement(isNull));
      });
    });

    for (final bookId in [null, 'local_book']) {
      for (final localLocked in [0, 1]) {
        for (final incomingLocked in [0, 1]) {
          test('Glossary merges by scope/src: book=$bookId, '
              'local lock=$localLocked, incoming lock=$incomingLocked', () async {
            await db.insert('glossary_terms', {
              'id': 'local_term',
              'book_id': bookId,
              'src': '山',
              'vi': 'núi cục bộ',
              'type': 'term',
              'locked': localLocked,
              'hits': 10,
            });
            final before = await db.query('glossary_terms');
            final backup = jsonEncode({
              'backup_version': 1,
              'glossary_terms': [
                {
                  'id': 'incoming_term',
                  'book_id': bookId,
                  'src': '山',
                  'vi': 'núi khôi phục',
                  'type': 'name',
                  'locked': incomingLocked,
                  'hits': 3,
                },
              ],
            });

            final report = await BackupService.importBackup(db, backup);
            final rows = await db.query('glossary_terms');
            expect(rows, hasLength(1));
            expect(rows.single['id'], 'local_term');
            expect(rows.single['hits'], 10);
            if (localLocked == 1 && incomingLocked == 0) {
              expect(rows, before);
              expect(report.glossaryRestored, 0);
            } else {
              expect(rows.single['vi'], 'núi khôi phục');
              expect(rows.single['type'], 'name');
              expect(rows.single['locked'], incomingLocked);
              expect(report.glossaryRestored, 1);
            }
            await BackupService.importBackup(db, backup);
            expect(await db.query('glossary_terms'), rows);
            expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
          });
        }
      }
    }

    test('Glossary keeps scope, handles ID collisions and merges maximum hits',
        () async {
      await db.insert('glossary_terms', {
        'id': 'shared_id',
        'book_id': null,
        'src': '山',
        'vi': 'núi toàn cục',
        'locked': 1,
        'hits': 10,
      });
      final globalBefore = (await db.query('glossary_terms')).single;
      final backup = jsonEncode({
        'backup_version': 1,
        'glossary_terms': [
          {
            'id': 'shared_id',
            'book_id': 'local_book',
            'src': '山',
            'vi': 'núi trong sách',
            'locked': 1,
            'hits': 3,
          },
          {
            'id': 'shared_id',
            'book_id': 'local_book',
            'src': '山',
            'vi': 'núi cập nhật',
            'locked': 1,
            'hits': 20,
          },
          {
            'id': 'shared_id',
            'book_id': null,
            'src': '水',
            'vi': 'nước',
            'locked': 0,
          },
        ],
      });

      await BackupService.importBackup(db, backup);
      final rows = await db.query('glossary_terms', orderBy: 'id');
      expect(rows, hasLength(3));
      expect(rows.singleWhere((row) => row['id'] == 'shared_id'), globalBefore);
      final bookTerm = rows.singleWhere((row) => row['book_id'] == 'local_book');
      expect(bookTerm['id'], isNot('shared_id'));
      expect(bookTerm['src'], '山');
      expect(bookTerm['vi'], 'núi cập nhật');
      expect(bookTerm['hits'], 20);
      await BackupService.importBackup(db, backup);
      expect(await db.query('glossary_terms', orderBy: 'id'), rows);
      expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
    });
  });

  test('Restoring sources preserves local books, cache and repo links', () async {
    final appDb = await AppDatabase.openInMemory();
    addTearDown(appDb.close);
    final db = appDb.db;
    await db.insert('source_repos', {
      'id': 'repo_1',
      'url': 'https://example.invalid/index.json',
      'name': 'Local repo',
    });
    for (final sourceId in ['s1', 's2']) {
      await db.insert('sources', {
        'id': sourceId,
        'repo_id': 'repo_1',
        'name': 'Local source',
        'base_url': 'https://example.invalid',
        'rule_json': '{}',
      });
    }
    await BookRepository(db).upsertBook(
      const BookRecord(
        id: 'local_only_book',
        sourceId: 's1',
        bookIdentityKey: 'local|book',
        title: 'Local book',
      ),
    );
    await db.insert('explore_cache', {
      'source_id': 's1',
      'section': 'latest',
      'payload_json': '[{"title":"Cached book"}]',
      'expires_at': 12345,
    });
    final cachedBefore = await db.query('explore_cache');

    final report = await BackupService.importBackup(db, jsonEncode({
      'backup_version': 1,
      'source_repos': [
        {
          'id': 'repo_1',
          'url': 'https://example.invalid/index.json',
          'name': 'Restored repo',
        },
      ],
      'sources': [
        {
          'id': 's1',
          'repo_id': 'repo_1',
          'name': 'Restored source',
          'base_url': 'https://example.invalid',
        },
      ],
    }));

    expect(report.sourcesRestored, 1);
    expect(report.booksRestored, 0);
    expect((await db.query('books')).single['source_id'], 's1');
    expect(await db.query('explore_cache'), cachedBefore);
    final sources = await db.query('sources', orderBy: 'id');
    expect(sources.map((row) => row['repo_id']), everyElement('repo_1'));
    expect(sources.first['name'], 'Restored source');
    expect((await db.query('source_repos')).single['name'], 'Restored repo');
    expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
  });

  for (final backupUrl in [
    'https://example.invalid/book/1',
    'https://EXAMPLE.invalid:443/book/1/#reader',
  ]) {
    test('Restore maps device book IDs and children for $backupUrl', () async {
      final appDb = await AppDatabase.openInMemory();
      addTearDown(appDb.close);
      final db = appDb.db;
      final repo = BookRepository(db);
      await db.insert('sources', {
        'id': 's1',
        'name': 'Source',
        'base_url': 'https://example.invalid',
        'rule_json': '{}',
      });
      await repo.upsertBook(
        const BookRecord(
          id: 'bk_device_a',
          sourceId: 's1',
          url: 'https://example.invalid/book/1',
          bookIdentityKey: 'same|book',
          title: 'Local title',
          inHistory: true,
          inBookmark: true,
          notifyEnabled: true,
          totalChapters: 200,
          lastReadChapterIdx: 50,
          lastReadAt: 2000,
        ),
      );
      await repo.upsertChapters('bk_device_a', const [
        ChapterRecord(
          id: 'local_chapter',
          bookId: 'bk_device_a',
          idx: 1,
          title: 'Local chapter',
          url: 'https://example.invalid/book/1/chapter/1',
        ),
      ]);
      await db.insert('reading_progress', {
        'book_id': 'bk_device_a',
        'chapter_id': 'local_chapter',
        'scroll_percent': 0.5,
        'updated_at': 1000,
      });
      await db.insert('glossary_terms', {
        'id': 'g_a',
        'book_id': 'bk_device_a',
        'src': '山',
        'vi': 'núi cục bộ',
        'locked': 0,
        'hits': 10,
      });

      final report = await BackupService.importBackup(db, jsonEncode({
        'backup_version': 1,
        'books': [
          {
            'id': 'bk_device_b',
            'source_id': 's1',
            'url': backupUrl,
            'title': 'Restored title',
            'last_read_chapter_idx': 20,
            'last_read_at': 1000,
          },
        ],
        'reading_progress': [
          {
            'book_id': 'bk_device_b',
            'chapter_id': 'chapter_missing_on_this_device',
            'scroll_percent': 0.75,
            'updated_at': 3000,
          },
        ],
        'glossary_terms': [
          {'id': 'g_b', 'book_id': 'bk_device_b', 'src': '山', 'vi': 'núi'},
        ],
        'replace_rules': [
          {
            'id': 'r_b',
            'book_id': 'bk_device_b',
            'pattern': 'chữ lỗi',
            'replacement': 'chữ đúng',
          },
        ],
      }));

      expect(report.booksRestored, 1);
      expect(report.progressRestored, 1);
      expect(report.glossaryRestored, 1);
      expect(report.replaceRulesRestored, 1);
      final books = await db.query('books');
      expect(books, hasLength(1));
      expect(books.single['id'], 'bk_device_a');
      expect(books.single['title'], 'Restored title');
      expect(books.single['last_read_chapter_idx'], 50);
      expect(books.single['last_read_at'], 2000);
      expect(books.single['total_chapters'], 200);
      for (final flag in ['in_history', 'in_bookmark', 'notify_enabled']) {
        expect(books.single[flag], 1, reason: flag);
      }
      expect((await db.query('chapters')).single['id'], 'local_chapter');
      for (final table in ['reading_progress', 'glossary_terms', 'replace_rules']) {
        expect((await db.query(table)).single['book_id'], 'bk_device_a');
      }
      expect((await repo.getReadingProgress('bk_device_a'))?.scrollPercent, 0.75);
      final restoredProgress = (await db.query('reading_progress')).single;
      expect(restoredProgress['chapter_id'], 'local_chapter');
      expect(restoredProgress['updated_at'], 3000);
      final restoredTerm = (await db.query('glossary_terms')).single;
      expect(restoredTerm['id'], 'g_a');
      expect(restoredTerm['vi'], 'núi');
      expect(restoredTerm['locked'], 1);
      expect(restoredTerm['hits'], 10);
      expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
    });
  }

  test('Restore maps repo URLs and clears missing repo/source references', () async {
    final appDb = await AppDatabase.openInMemory();
    addTearDown(appDb.close);
    final db = appDb.db;
    await db.insert('source_repos', {
      'id': 'repo_device_a',
      'url': 'https://example.invalid/index.json',
      'name': 'Local repo',
    });

    final report = await BackupService.importBackup(db, jsonEncode({
      'backup_version': 1,
      'source_repos': [
        {
          'id': 'repo_device_b',
          'url': 'https://example.invalid/index.json',
          'name': 'Restored repo',
        },
      ],
      'sources': [
        {
          'id': 's1',
          'repo_id': 'repo_device_b',
          'name': 'Mapped source',
          'base_url': 'https://example.invalid',
        },
        {
          'id': 's2',
          'repo_id': 'missing_repo',
          'name': 'Source without repo',
          'base_url': 'https://example.invalid',
        },
      ],
      'books': [
        {'id': 'b1', 'source_id': 'missing_source', 'title': 'Book without source'},
      ],
    }));

    expect(report.sourcesRestored, 2);
    expect(report.booksRestored, 1);
    expect((await db.query('source_repos')).single['id'], 'repo_device_a');
    expect((await db.query('source_repos')).single['name'], 'Restored repo');
    final sources = await db.query('sources', orderBy: 'id');
    expect(sources.first['repo_id'], 'repo_device_a');
    expect(sources.last['repo_id'], isNull);
    expect((await db.query('books')).single['source_id'], isNull);
    expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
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

  test('BackupService flushes WAL checkpoint and round-trips real on-disk SQLite files cleanly', () async {
    final tempDir = await Directory.systemTemp.createTemp('wal_backup_test_');
    addTearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    final srcDbPath = p.join(tempDir.path, 'src.db');
    final dstDbPath = p.join(tempDir.path, 'dst.db');

    final db1 = await AppDatabase.openAtPath(srcDbPath, singleInstance: false);
    addTearDown(db1.close);
    await db1.db.rawQuery('PRAGMA journal_mode = WAL;');

    final repo1 = BookRepository(db1.db);
    await repo1.upsertBook(
      const BookRecord(
        id: 'bk_wal',
        bookIdentityKey: 'wal|book',
        title: 'Truyện WAL Test',
        author: 'Tác Giả WAL',
        inBookmark: true,
        lastReadChapterIdx: 77,
      ),
    );
    await repo1.upsertGlossaryTermRecord(
      const GlossaryTermRecord(
        id: 'gl_wal',
        bookId: 'bk_wal',
        src: '陆清羽',
        vi: 'Lục Thanh Vũ',
        type: 'char_f',
        locked: true,
      ),
    );

    final exported = await BackupService.exportBackup(db1.db);
    expect(exported.booksCount, 1);
    expect(exported.glossaryCount, 1);

    final db2 = await AppDatabase.openAtPath(dstDbPath, singleInstance: false);
    addTearDown(db2.close);
    final restored = await BackupService.importBackup(db2.db, exported.jsonText);
    expect(restored.booksRestored, 1);
    expect(restored.glossaryRestored, 1);

    final repo2 = BookRepository(db2.db);
    final bk = await repo2.getBook('bk_wal');
    expect(bk?.title, 'Truyện WAL Test');
    expect(bk?.lastReadChapterIdx, 77);
    final gl = await repo2.listGlossaryTermRecords(bookId: 'bk_wal');
    expect(gl.single.type, 'char_f');
  });
}
