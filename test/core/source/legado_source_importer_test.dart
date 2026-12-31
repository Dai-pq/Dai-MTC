import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/parser/source_http_client.dart';
import 'package:open_novel_ai/core/parser/source_repo_manager.dart';
import 'package:open_novel_ai/core/source/legado_source_importer.dart';
import 'package:open_novel_ai/core/source/source_rule.dart';
import 'package:open_novel_ai/core/source/source_service.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/stable_id.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _LegadoFixtureAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    final String html;
    if (path.contains('search')) {
      html = '''
        <html><body>
          <div class="result-list">
            <div class="book-item">
              <a class="name" href="/book/99">Legado Mẫu Truyện</a>
              <span class="author">Tác Giả Legado</span>
              <img class="cover" data-original="/img/99.jpg" />
            </div>
          </div>
        </body></html>
      ''';
    } else if (path.contains('/ch/')) {
      html = '''
        <html><body>
          <div id="chapterContent">
            <p>Đoạn văn thứ nhất từ nguồn Legado tĩnh.</p>
            <p>Đoạn văn thứ hai sạch quảng cáo.</p>
          </div>
        </body></html>
      ''';
    } else {
      html = '''
        <html><body>
          <h1 class="book-title">Legado Mẫu Truyện</h1>
          <div class="book-author">Tác Giả Legado</div>
          <div class="book-intro">Giới thiệu kiểm thử importer Legado.</div>
          <ul class="toc-list">
            <li><a href="/book/99/ch/1">Chương 1: Nhập Môn</a></li>
            <li><a href="/book/99/ch/2">Chương 2: Luyện Khí</a></li>
          </ul>
        </body></html>
      ''';
    }
    return ResponseBody.fromBytes(
      utf8.encode(html),
      200,
      headers: {
        Headers.contentTypeHeader: ['text/html; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
  });

  group('LegadoSourceImporter (GĐ 14.2)', () {
    test('convert uses a stable source ID across normalized base URLs', () {
      const entry = {
        'bookSourceName': 'Static sample',
        'bookSourceUrl': 'https://EXAMPLE.invalid:443/catalog///#old',
        'ruleToc': {'chapterList': 'li a'},
        'ruleContent': {'content': '#content'},
      };
      final converted = LegadoSourceImporter.convert(entry);
      final repeated = LegadoSourceImporter.convert(entry);
      final normalized = LegadoSourceImporter.convert({
        ...entry,
        'bookSourceUrl': 'https://example.invalid/catalog',
      });

      expect(converted.skippedCount, 0);
      expect(converted.sources, hasLength(1));
      final id = converted.sources.single['id'];
      expect(
        id,
        stableLegadoSourceId('example_invalid', entry['bookSourceUrl'] as String),
      );
      expect(repeated.sources.single['id'], id);
      expect(normalized.sources.single['id'], id);
    });

    test('converts static Legado CSS/shorthand selectors cleanly', () {
      expect(
        LegadoSourceImporter.convertSelector('class.toc-list@tag.li@tag.a@text'),
        '.toc-list li a',
      );
      expect(
        LegadoSourceImporter.convertSelector('id.chapterContent@html##Quảng cáo rác'),
        '#chapterContent',
      );
      expect(
        LegadoSourceImporter.convertSelector('tag.td.1@text'),
        'td@1',
      );
      expect(
        LegadoSourceImporter.convertSelector('@js:java.ajax(url)'),
        isNull,
      );
    });

    test('imports static Legado book source via SourceRepoManager, skips JS/audio, and parses HTML', () async {
      final legadoJson = jsonEncode([
        {
          'bookSourceName': 'Nguồn Legado Tĩnh',
          'bookSourceUrl': 'https://legado-static.invalid',
          'bookSourceType': 0,
          'searchUrl': '/search?q={{key}}',
          'ruleSearch': {
            'bookList': 'class.result-list@class.book-item',
            'name': 'class.name@text',
            'bookUrl': 'class.name@href',
            'author': 'class.author@text',
            'coverUrl': 'class.cover@data-original',
          },
          'ruleBookInfo': {
            'name': 'class.book-title@text',
            'author': 'class.book-author@text',
            'intro': 'class.book-intro@text',
          },
          'ruleToc': {
            'chapterList': 'class.toc-list@tag.li@tag.a',
          },
          'ruleContent': {
            'content': 'id.chapterContent@html',
          },
        },
        {
          'bookSourceName': 'Nguồn JS Động',
          'bookSourceUrl': 'https://legado-js.invalid',
          'bookSourceType': 0,
          'ruleToc': {'chapterList': '@js:parseToc(result)'},
          'ruleContent': {'content': '#content'},
        },
        {
          'bookSourceName': 'Nguồn Audio',
          'bookSourceUrl': 'https://legado-audio.invalid',
          'bookSourceType': 1,
          'ruleToc': {'chapterList': 'li a'},
          'ruleContent': {'content': '#content'},
        },
      ]);

      final db = await AppDatabase.openInMemory();
      addTearDown(db.close);
      final manager = SourceRepoManager(db: db.db);
      final imported = await manager.importFromJsonString(legadoJson);

      expect(imported.importedCount, 1);
      expect(imported.skippedCount, 2);
      expect(imported.skippedReasons.length, 2);

      final sources = await manager.listSources();
      expect(sources.length, 1);
      final src = sources.first;
      expect(src.lang, 'vi');
      final rule = SourceRule.fromJsonString(src.ruleJson);
      expect(SourceRuleValidator.validate(rule).isValid, isTrue);

      final dio = Dio()..httpClientAdapter = _LegadoFixtureAdapter();
      final service = SourceService(
        httpClient: SourceHttpClient(
          dio: dio,
          minIntervalPerDomain: Duration.zero,
        ),
      );

      final found = await service.search(src, 'Legado');
      expect(found.length, 1);
      expect(found.first.title, 'Legado Mẫu Truyện');
      expect(found.first.coverUrl, 'https://legado-static.invalid/img/99.jpg');

      final detail = await service.fetchBookDetailAndToc(src, found.first.url);
      expect(detail.chapters.length, 2);

      final chapter = await service.fetchChapterContent(src, detail.chapters.first.url);
      expect(chapter.paragraphs.first, 'Đoạn văn thứ nhất từ nguồn Legado tĩnh.');
    });
  });
}
