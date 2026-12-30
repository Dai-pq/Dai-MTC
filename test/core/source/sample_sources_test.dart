import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:charset/charset.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/parser/source_http_client.dart';
import 'package:open_novel_ai/core/parser/source_repo_manager.dart';
import 'package:open_novel_ai/core/source/source_rule.dart';
import 'package:open_novel_ai/core/source/source_service.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _SampleFixtureAdapter implements HttpClientAdapter {
  _SampleFixtureAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      handler(options);

  @override
  void close({bool force = false}) {}
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
  });

  group('sources/example-index.json validation, domain guard & fixture parsing', () {
    test('contains only RFC .invalid domains and passes SourceRuleValidator with 0 errors', () async {
      final rawJson = File('sources/example-index.json').readAsStringSync();
      expect(File('sources/sample-index.json').existsSync(), isFalse);

      final db = await AppDatabase.openInMemory();
      addTearDown(db.close);

      final manager = SourceRepoManager(db: db.db);
      final imported = await manager.importFromJsonString(rawJson);
      expect(imported.importedCount, 2);

      final sources = await manager.listSources();
      for (final src in sources) {
        final uri = Uri.parse(src.baseUrl);
        expect(
          uri.host.endsWith('.invalid'),
          isTrue,
          reason: 'Repo chính chỉ được phép chứa tên miền mẫu .invalid: ${src.baseUrl}',
        );
        final rule = SourceRule.fromJsonString(src.ruleJson);
        final check = SourceRuleValidator.validate(rule);
        expect(
          check.isValid,
          isTrue,
          reason: '${src.id}: ${check.errors.join("; ")}',
        );
        expect(
          check.warnings,
          isEmpty,
          reason: '${src.id}: ${check.warnings.join("; ")}',
        );
      }
    });

    test('VN UTF-8 template rule parses list, detail+TOC and chapter fixtures', () async {
      final rawJson = File('sources/example-index.json').readAsStringSync();
      final listHtml = File('test/fixtures/vn_truyenfull_style/list_and_search.html')
          .readAsStringSync();
      final detailHtml = File('test/fixtures/vn_truyenfull_style/detail_and_toc.html')
          .readAsStringSync();
      final chapterHtml = File('test/fixtures/vn_truyenfull_style/chapter1.html')
          .readAsStringSync();

      final db = await AppDatabase.openInMemory();
      addTearDown(db.close);
      final manager = SourceRepoManager(db: db.db);
      await manager.importFromJsonString(rawJson);
      final vnSource = (await manager.getSourceById('src_example_vn_utf8'))!;

      final dio = Dio()
        ..httpClientAdapter = _SampleFixtureAdapter((opts) async {
          final path = opts.uri.path;
          final html = path.contains('tim-kiem') || path.contains('danh-sach')
              ? listHtml
              : (path.contains('chuong-') ? chapterHtml : detailHtml);
          return ResponseBody.fromBytes(
            utf8.encode(html),
            200,
            headers: {
              Headers.contentTypeHeader: ['text/html; charset=utf-8'],
            },
          );
        });
      final service = SourceService(
        httpClient: SourceHttpClient(
          dio: dio,
          minIntervalPerDomain: Duration.zero,
        ),
      );

      final searchItems = await service.search(vnSource, 'luyện khí');
      expect(searchItems.length, 2);
      expect(searchItems.first.title, 'Hành Trình Luyện Khí Mẫu');

      final featured = await service.fetchExploreSection(vnSource, 'featured');
      expect(featured.length, 2);

      final detail = await service.fetchBookDetailAndToc(
        vnSource,
        searchItems.first.url,
      );
      expect(detail.title, 'Hành Trình Luyện Khí Mẫu');
      expect(detail.author, 'Tác Giả Mẫu');
      expect(detail.chapters.length, 3);

      final ch = await service.fetchChapterContent(
        vnSource,
        detail.chapters.first.url,
      );
      expect(ch.paragraphs.length, 3);
      expect(ch.rawText, isNot(contains('Quảng cáo rác')));
    });

    test('CN GB18030 template rule parses GBK list, detail->TOC redirect, and body chapter', () async {
      final rawJson = File('sources/example-index.json').readAsStringSync();

      const cnListHtml = '''
      <html><head><meta charset="gbk"></head><body>
        <table class="grid">
          <tr><th>书名</th><th>最新</th><th>作者</th></tr>
          <tr>
            <td class="odd"><a href="/bookinfo/1/100.html">样本修仙录</a></td>
            <td class="even"><a href="/html/1/100/1.html">第一章</a></td>
            <td class="odd">样本作者</td>
          </tr>
        </table>
      </body></html>
      ''';
      const cnDetailHtml = '''
      <html><head><meta charset="gbk"></head><body>
        <h1>样本修仙录</h1>
        <div id="content">这是一段用于单元测试的简短样本简介。</div>
        <a href="/html/1/100/index.html">阅读目录</a>
      </body></html>
      ''';
      const cnTocHtml = '''
      <html><head><meta charset="gbk"></head><body>
        <div class="centent">
          <ul>
            <li><a href="1001.html">第一章 初入山门</a></li>
            <li><a href="1002.html">第二章 灵气初现</a></li>
          </ul>
        </div>
      </body></html>
      ''';
      const cnChapterHtml = '''
      <html><head><meta charset="gbk"></head><body>
        <div id="guild">导航栏</div>
        <h1>第一章 初入山门</h1>
        <div class="toplink">顶部链接</div>
        &nbsp;&nbsp;&nbsp;&nbsp;清风拂过青石小路，少年背着竹篓缓步前行。<br><br>
        &nbsp;&nbsp;&nbsp;&nbsp;山门之前云雾缭绕，隐约传来钟声。<br><br>
        示例广告最快更新，请收藏本站！
        <div class="bottomlink">底部链接</div>
      </body></html>
      ''';

      final db = await AppDatabase.openInMemory();
      addTearDown(db.close);
      final manager = SourceRepoManager(db: db.db);
      await manager.importFromJsonString(rawJson);
      final cnSource = (await manager.getSourceById('src_example_cn_gb18030'))!;

      final dio = Dio()
        ..httpClientAdapter = _SampleFixtureAdapter((opts) async {
          final path = opts.uri.path;
          final String html;
          if (path.contains('search.php') || path.contains('booktop')) {
            html = cnListHtml;
          } else if (path.contains('bookinfo')) {
            html = cnDetailHtml;
          } else if (path.endsWith('index.html')) {
            html = cnTocHtml;
          } else {
            html = cnChapterHtml;
          }
          return ResponseBody.fromBytes(
            gbk.encode(html),
            200,
            headers: {
              Headers.contentTypeHeader: ['text/html; charset=gbk'],
            },
          );
        });
      final service = SourceService(
        httpClient: SourceHttpClient(
          dio: dio,
          minIntervalPerDomain: Duration.zero,
        ),
      );

      final searchItems = await service.search(cnSource, '修仙');
      expect(searchItems.length, 1);
      expect(searchItems.first.title, '样本修仙录');
      expect(searchItems.first.author, '样本作者');

      final detail = await service.fetchBookDetailAndToc(
        cnSource,
        searchItems.first.url,
      );
      expect(detail.title, '样本修仙录');
      expect(detail.chapters.length, 2);
      expect(detail.chapters.first.title, '第一章 初入山门');

      final ch = await service.fetchChapterContent(
        cnSource,
        detail.chapters.first.url,
      );
      expect(ch.paragraphs.length, 2);
      expect(ch.rawText, contains('清风拂过青石小路'));
      expect(ch.rawText, isNot(contains('示例广告')));
      expect(ch.rawText, isNot(contains('导航栏')));
    });
  });
}
