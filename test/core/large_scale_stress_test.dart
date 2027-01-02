import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/ai/translation_engine.dart';
import 'package:open_novel_ai/core/parser/source_http_client.dart';
import 'package:open_novel_ai/core/parser/source_repo_manager.dart';
import 'package:open_novel_ai/core/replacer/text_replacer.dart';
import 'package:open_novel_ai/core/source/ai_auto_parser.dart';
import 'package:open_novel_ai/core/source/source_rule.dart';
import 'package:open_novel_ai/core/source/source_service.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/book_repository.dart';
import 'package:open_novel_ai/core/storage/secure_ai_key_store.dart';
import 'package:open_novel_ai/core/storage/stable_id.dart';
import 'package:open_novel_ai/core/translator/vietphrase_dictionary_store.dart';
import 'package:open_novel_ai/core/translator/vietphrase_engine.dart';
import 'package:open_novel_ai/workers/download_queue_worker.dart';
import 'package:open_novel_ai/workers/queue_executor.dart';

class _BulkScaleHttpAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    final chapNum = RegExp(r'ch-(\d+)').firstMatch(path)?.group(1) ?? '1';
    final html = '''
<!DOCTYPE html>
<html>
  <head><meta charset="utf-8"><title>第$chapNum章</title></head>
  <body>
    <div id="content">
      <div class="site-promo">请记住本站域名：www.scale-fixture.invalid，手机阅读更方便！</div>
      <p>林风在青云峰运转灵力，他的长剑已经突破筑基初期，发出最强大的剑气（第$chapNum章）。</p>
      <p>他運轉體內的靈氣，拔出那把長劍，在秘境中面對妖獸毫不退縮。</p>
      <p>PS：求推荐票、求收藏、求月票！满五百票明天加更两章！</p>
    </div>
  </body>
</html>
''';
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

/// Stress test quy mô lớn: 30 nguồn đa cấu trúc (RFC *.invalid), 20 mẫu Auto-Parser 3 chương,
/// 60 truyện / 5.000 chương trong SQLite, dịch offline 200 chương, hàng đợi 100 chương,
/// lọc metadata 5.000 tiêu đề chương và tìm kiếm keyset + replace_rules.
void main() {
  test(
    'Large-Scale Stress Test: 30 sources, 20 auto-parser sites, 60 books, 5,000 chapters, 200 offline translations & 100-item queue',
    () async {
      final db = await AppDatabase.openInMemory();
      addTearDown(db.close);
      final repo = BookRepository(db.db);
      final sourceManager = SourceRepoManager(db: db.db);

      // 1. Nạp 30 nguồn đa dạng ngôn ngữ/bảng mã/cấu trúc (chỉ dùng tên miền giả RFC *.invalid).
      const langs = ['zh', 'zh', 'vi', 'ko', 'en'];
      const charsets = ['utf-8', 'gb18030', 'utf-8', 'utf-8', 'utf-8'];
      final sourceList = <Map<String, Object?>>[];
      for (var i = 1; i <= 30; i++) {
        final lang = langs[(i - 1) % langs.length];
        final charset = charsets[(i - 1) % charsets.length];
        sourceList.add({
          'id': 'scale_src_${i.toString().padLeft(2, '0')}',
          'name': 'Nguồn Scale #$i ($lang/$charset)',
          'base_url': 'https://scale-src-$i.invalid',
          'mirror_urls': ['https://mirror-$i.scale-src.invalid'],
          'lang': lang,
          'charset': charset,
          'rule': {
            'schema_version': 1,
            'search': {
              'url_template': 'https://scale-src-$i.invalid/search?q={query}',
              'method': 'GET',
              'query_encoding': charset == 'gb18030' ? 'gbk' : 'utf-8',
              'item_selector': '.item',
              'title_selector': 'h3 a',
            },
            'detail': {
              'title_selector': 'h1',
              'author_selector': '.author',
              'intro_selector': '#intro',
            },
            'toc': {
              'item_selector': 'ul.list-chapter li a',
              'max_pages': 10,
            },
            'chapter': {
              'content_selector': '#content',
              'remove_selectors': ['script', 'style', '.site-promo'],
              'max_pages': 3,
            },
          },
        });
      }

      final swImport = Stopwatch()..start();
      final importRes = await sourceManager.importFromJsonString(
        jsonEncode({'repo_name': 'Scale 30 Sources RFC', 'sources': sourceList}),
      );
      swImport.stop();
      expect(importRes.importedCount, 30);
      final loadedSources = await sourceManager.listSources();
      expect(loadedSources.length, 30);

      // 2. Kiểm thử AiAutoParser (3 chương mẫu + lọc rác lặp + dò form search) trên 20 cấu trúc web khác nhau.
      final swAuto = Stopwatch()..start();
      const titleTags = ['h1.title', 'h1', '.book-info h1', '.book-title h1'];
      const tocContainers = ['.list-chapter', '#list', '.chapter-list', '.catalog'];
      const contentIds = ['#content', '#chapter-c', '.chapter-content', '.reading-content'];
      var autoPassed = 0;
      for (var site = 1; site <= 20; site++) {
        final tSel = titleTags[(site - 1) % titleTags.length];
        final tocClass = tocContainers[(site - 1) % tocContainers.length];
        final cId = contentIds[(site - 1) % contentIds.length];
        final titleTagHtml = tSel.startsWith('h1')
            ? '<h1 class="title">剑道宗师 $site</h1>'
            : '<div class="book-info"><h1>剑道宗师 $site</h1></div>';
        final tocHtml = tocClass.startsWith('#')
            ? '<div id="${tocClass.substring(1)}"><dd><a href="/b/$site/1">第一章 启程</a></dd><dd><a href="/b/$site/1#dup">第一章 重复</a></dd><dd><a href="/b/$site/2">第二章 试炼</a></dd><dd><a href="/b/$site/3">第三章 突破</a></dd><dd><a href="/b/$site/4">第四章 宗门</a></dd></div>'
            : '<ul class="${tocClass.substring(1)}"><li><a href="/b/$site/1">第一章 启程</a></li><li><a href="/b/$site/2">第二章 试炼</a></li><li><a href="/b/$site/3">第三章 突破</a></li><li><a href="/b/$site/4">第四章 宗门</a></li></ul>';
        final detailHtml = '''
<html><head><meta charset="${site.isEven ? 'gbk' : 'utf-8'}"></head><body>
  <form action="/search" method="get"><input type="search" name="keyword" /></form>
  $titleTagHtml
  <a itemprop="author">作者$site</a>
  <div id="intro">${'这是一段测试简介用于大规模自动解析压力测试。' * 5}</div>
  $tocHtml
</body></html>
''';
        final detailUri = Uri.parse('https://auto-site-$site.invalid/b/$site/');
        final sampleUris = AiAutoParser.extractSampleChapterUris(
          detailUri: detailUri,
          detailHtml: detailHtml,
          maxCount: 3,
        );
        expect(sampleUris.length, 3);

        final contentOpen = cId.startsWith('#')
            ? '<div id="${cId.substring(1)}">'
            : '<div class="${cId.substring(1)}">';
        final samples = [
          for (var c = 0; c < 3; c++)
            SampleChapterPage(
              uri: sampleUris[c],
              title: 'Chương ${c + 1}',
              html: '''
<html><body>
  $contentOpen
    <div class="promo-site-$site">Đọc nhanh nhất tại auto-site-$site.invalid mỗi ngày</div>
    <p>${'林风运转灵力，剑气纵横山峰之上，突破筑基初期第${c + 1}章。' * 4}</p>
  </div>
</body></html>
''',
            ),
        ];

        final parsed = await AiAutoParser.analyzePages(
          detailUri: detailUri,
          detailHtml: detailHtml,
          sampleChapters: samples,
        );
        expect(parsed.isSuccess, isTrue, reason: 'Site #$site failed: ${parsed.message}');
        expect(parsed.preview!.validChapterCount, 3);
        expect(parsed.draftSelectors!.removeSelectors, contains('.promo-site-$site'));
        expect(parsed.draftSelectors!.searchUrlTemplate, contains('{query}'));
        expect(SourceRuleValidator.validateJsonString(parsed.ruleJson!).isValid, isTrue);
        autoPassed++;
      }
      swAuto.stop();
      expect(autoPassed, 20);

      // 3. Seed 60 truyện × tổng 5.000 chương vào SQLite (truyện #1 có 2.000 chương, 59 truyện còn lại ~50-51 chương).
      final swSeed = Stopwatch()..start();
      var totalChaptersSeeded = 0;
      late String bigBookId;
      final bigBookChapterIds = <String>[];
      for (var b = 1; b <= 60; b++) {
        final srcId = 'scale_src_${((b - 1) % 30 + 1).toString().padLeft(2, '0')}';
        final url = 'https://scale-src-${((b - 1) % 30 + 1)}.invalid/book/$b/';
        final bookId = stableBookId(srcId, url);
        if (b == 1) bigBookId = bookId;
        final chapCount = b == 1 ? 2000 : (b <= 51 ? 51 : 50);
        await repo.upsertBookPreservingState(
          BookRecord(
            id: bookId,
            bookIdentityKey: bookId,
            sourceId: srcId,
            url: url,
            title: b.isOdd ? '第$b卷 沧澜修仙传' : 'Hành Trình Tu Tiên Bộ $b',
            author: b.isOdd ? '林风$b' : 'Tác Giả Việt $b',
            intro: b.isOdd ? '他在秘境中突破筑基初期，踏上修仙之路。' : 'Văn án tiếng Việt chuẩn.',
            totalChapters: chapCount,
            inHistory: true,
          ),
        );
        final chapters = <ChapterRecord>[
          for (var c = 1; c <= chapCount; c++)
            ChapterRecord(
              id: '${bookId}_c_$c',
              bookId: bookId,
              idx: c,
              title: b.isOdd ? '第$c章 秘境突破' : 'Chương $c: Thử thách',
              url: '${url}ch-$c.html',
            ),
        ];
        await repo.upsertChapters(bookId, chapters);
        if (b == 1) {
          bigBookChapterIds.addAll(chapters.map((e) => e.id));
        }
        totalChaptersSeeded += chapCount;
      }
      swSeed.stop();
      expect(totalChaptersSeeded, 5000);

      // 4. Stress test lọc metadata trên 5.000 tiêu đề chương + 60 truyện bằng cache RAM VietPhrase.
      final tempDictDir =
          await Directory.systemTemp.createTemp('opennovel_scale_dict_');
      addTearDown(() async {
        VietPhraseDictionaryStore.clearGlobalRamCache();
        if (await tempDictDir.exists()) {
          await tempDictDir.delete(recursive: true);
        }
      });
      final dictStore = VietPhraseDictionaryStore(customDirectory: tempDictDir);
      await dictStore.saveLayerText(
        VietPhraseLayer.names,
        '林风=Lâm Phong\n沧澜=Thương Lan\n青云峰=Thanh Vân Phong\n',
      );
      await dictStore.saveLayerText(
        VietPhraseLayer.luatNhan,
        '踏上{0}之路=bước lên con đường {0}\n',
      );
      final dict1 = await dictStore.loadDictionary();
      final dict2 = await dictStore.loadDictionary();
      expect(identical(dict1, dict2), isTrue);

      final swMeta = Stopwatch()..start();
      var convertedCount = 0;
      for (var i = 1; i <= 5000; i++) {
        final out = dict1.translateMetadata('第$i章 沧澜秘境突破');
        if (out.startsWith('Chương $i ')) convertedCount++;
      }
      swMeta.stop();
      expect(convertedCount, 5000);

      // 5. Dịch offline hàng loạt 200 chương dài (~1.200 chữ/chương, chứa Phồn thể + rác web + bẫy 把 + ký tự ẩn).
      final engine = VietPhraseEngine(dictionary: dict1);
      final swTrans = Stopwatch()..start();
      for (var i = 1; i <= 200; i++) {
        final res = await engine.translate(
          TranslationRequest(
            rawTitle: '第\u3000$i\u3000章 宗门大比',
            paragraphs: List.generate(
              15,
              (p) => p == 14
                  ? '请记住本站域名：www.scale-fixture.invalid，手机阅读更方便！'
                  : '林风站在青云峰上，握着那把长剑，他\u200B把\u200C体内的灵\u00A0气运转起来，運轉體內的靈氣突破筑基期巅峰（段$p）。',
            ),
            sourceLang: 'zh',
          ),
        );
        expect(res.tokensIn, 0);
        expect(res.tokensOut, 0);
        expect(res.paragraphs.length, 15);
        expect(res.paragraphs.last, isEmpty); // dòng rác web đã bị lọc
        expect(res.paragraphs.first, contains('Lâm Phong'));
        expect(res.paragraphs.first, contains('thanh kia'));
        expect(res.paragraphs.first, contains('vận chuyển'));
      }
      swTrans.stop();

      // 6. Chạy hàng đợi DownloadQueueWorker + RealQueueExecutor 100 chương thật (mặc định Offline 0 API Key).
      final dio = Dio()..httpClientAdapter = _BulkScaleHttpAdapter();
      addTearDown(dio.close);
      final sourceService = SourceService(
        httpClient: SourceHttpClient(
          dio: dio,
          minIntervalPerDomain: Duration.zero,
        ),
      );
      final keyStore = SecureAiKeyStore(InMemorySecretStore());
      final executor = RealQueueExecutor(
        bookRepo: repo,
        sourceRepoManager: sourceManager,
        sourceService: sourceService,
        aiKeyStore: keyStore,
        engineFactory: (_) => VietPhraseEngine(dictionary: dict1),
      );
      final worker = DownloadQueueWorker(db: db.db, executor: executor.execute);
      await worker.createSession(
        id: 'qs_scale_100',
        maxChapters: 100,
      );
      await worker.enqueueChapters(
        sessionId: 'qs_scale_100',
        chapterIds: bigBookChapterIds.take(100).toList(),
        action: 'translate',
      );

      final swQueue = Stopwatch()..start();
      final summary = await worker.runSession('qs_scale_100');
      swQueue.stop();
      expect(summary.completedInRun, 100);
      expect(summary.failedInRun, 0);
      expect(summary.totalUsedTokens, 0);

      final translatedRows = await db.db.query('translations');
      expect(translatedRows.length, 100);
      for (final row in translatedRows) {
        expect(row['tokens_in'], 0);
        expect(row['tokens_out'], 0);
        expect(row['model'], 'vietphrase-offline');
      }

      // 7. Kiểm tra keyset search + replace_rules whole_word trên truyện 2.000 chương đã có 100 bản dịch.
      final swSearch = Stopwatch()..start();
      final hits = await repo.searchChaptersInBook(
        bookId: bigBookId,
        query: 'trường kiếm của hắn',
        limit: 200,
      );
      swSearch.stop();
      expect(hits.length, 100);

      final rrSample = TextReplacer.apply(
        sourceText:
            'Tâm trạng của hắn rất tạm bợ, bản thân ta ở tại tầng hầm chỉ biết lặng im chắn trước cánh cửa sắt.',
        rules: const [
          ReplaceRule(
            id: 'g1',
            scope: 'global',
            pattern: 'ta',
            replacement: 'bản tọa',
            wholeWord: true,
          ),
          ReplaceRule(
            id: 'g2',
            scope: 'global',
            pattern: 'hắn',
            replacement: 'y',
            wholeWord: true,
          ),
        ],
      );
      expect(rrSample.renderedText, contains('Tâm trạng của y rất tạm bợ'));
      expect(rrSample.renderedText, contains('bản thân bản tọa ở tại'));

      debugPrint(
        '[SCALE STRESS SUMMARY]\n'
        '  30 sources import        : ${swImport.elapsedMilliseconds} ms\n'
        '  20 sites 3-ch AutoParser : ${swAuto.elapsedMilliseconds} ms (20/20 PASS)\n'
        '  60 books / 5000 ch seed  : ${swSeed.elapsedMilliseconds} ms\n'
        '  5000 metadata convert    : ${swMeta.elapsedMilliseconds} ms\n'
        '  200 chapters translate   : ${swTrans.elapsedMilliseconds} ms '
        '(${(swTrans.elapsedMilliseconds / 200).toStringAsFixed(2)} ms/ch)\n'
        '  100-ch offline queue E2E : ${swQueue.elapsedMilliseconds} ms (0 tokens, 0 errors)\n'
        '  Keyset search (2000 ch)  : ${swSearch.elapsedMilliseconds} ms (${hits.length} hits)',
      );
    },
    timeout: const Timeout(Duration(seconds: 90)),
  );

  test(
    'Benchmark 100,000-entry VietPhrase dictionary: cold load, RAM cache hit, and 50-chapter throughput',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('opennovel_100k_');
      addTearDown(() async {
        VietPhraseDictionaryStore.clearGlobalRamCache();
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      // Tạo 100.000 mục từ điển chuẩn QuickTranslator:
      // 10.000 Names + 80.000 VietPhrase + 10.000 HanViet.
      final namesBuf = StringBuffer()
        ..writeln('韩立=Hàn Lập')
        ..writeln('墨大夫=Mặc Đại Phu')
        ..writeln('青元门=Thanh Nguyên Môn');
      for (var i = 0; i < 9997; i++) {
        final c1 = String.fromCharCode(0x4E00 + (i % 100));
        final c2 = String.fromCharCode(0x5000 + ((i ~/ 100) % 100));
        final c3 = String.fromCharCode(0x6000 + (i % 50));
        namesBuf.writeln('$c1$c2$c3=Nhân Vật $i');
      }

      final vpBuf = StringBuffer()
        ..writeln('筑基期=Trúc Cơ kỳ/Trúc Cơ giai đoạn')
        ..writeln('金丹期=Kim Đan kỳ')
        ..writeln('青竹蜂云剑=Thanh Trúc Phong Vân Kiếm')
        ..writeln('长剑=trường kiếm')
        ..writeln('秘境=bí cảnh')
        ..writeln('灵气=linh khí');
      for (var i = 0; i < 79994; i++) {
        final c1 = String.fromCharCode(0x5100 + (i % 200));
        final c2 = String.fromCharCode(0x5400 + ((i ~/ 200) % 200));
        final c3 = String.fromCharCode(0x5800 + ((i ~/ 40000) % 10));
        final c4 = String.fromCharCode(0x5900 + (i % 40));
        vpBuf.writeln('$c1$c2$c3$c4=cụm từ số $i');
      }

      final hvBuf = StringBuffer();
      for (var i = 0; i < 10000; i++) {
        final c = String.fromCharCode(0x4E00 + i);
        hvBuf.writeln('$c=hv$i');
      }

      final store = VietPhraseDictionaryStore(customDirectory: tempDir);
      await store.saveLayerText(VietPhraseLayer.names, namesBuf.toString());
      await store.saveLayerText(VietPhraseLayer.vietPhrase, vpBuf.toString());
      await store.saveLayerText(VietPhraseLayer.hanViet, hvBuf.toString());

      // 1) Cold load từ đĩa (Isolate.run + build Trie 100k mục).
      VietPhraseDictionaryStore.clearGlobalRamCache();
      final swCold = Stopwatch()..start();
      final dict = await store.loadDictionary();
      swCold.stop();
      expect(dict.totalUserEntries, greaterThanOrEqualTo(99000));

      // 2) RAM cache hit theo (mtime, size).
      final swHit = Stopwatch()..start();
      final dictCached = await store.loadDictionary();
      swHit.stop();
      expect(identical(dict, dictCached), isTrue);

      // 3) Dịch 50 chương mẫu (~1.400 chữ Hán/chương) qua Trie 100k mục.
      final sampleChapter = List<String>.filled(
        25,
        '韩立冷哼一声，挥动青竹蜂云剑在秘境之中运转灵气，虽然敌人强大但是他毫不畏惧，不仅突破筑基期而且直逼金丹期。',
      ).join('\n');
      final swTrans50 = Stopwatch()..start();
      String lastOut = '';
      for (var i = 0; i < 50; i++) {
        lastOut = dict.translateText(sampleChapter);
      }
      swTrans50.stop();

      expect(lastOut, contains('Hàn Lập'));
      expect(lastOut, contains('Thanh Trúc Phong Vân Kiếm'));
      expect(lastOut, contains('Trúc Cơ kỳ'));
      expect(lastOut, contains('Kim Đan kỳ'));
      expect(swCold.elapsedMilliseconds, lessThan(15000));
      expect(swHit.elapsedMilliseconds, lessThan(200));
      expect(swTrans50.elapsedMilliseconds, lessThan(10000));

      debugPrint(
        '[DICT 100K BENCHMARK]\n'
        '  Entries loaded           : ${dict.totalUserEntries}\n'
        '  Cold load + Trie build   : ${swCold.elapsedMilliseconds} ms\n'
        '  RAM cache hit            : ${swHit.elapsedMilliseconds} ms\n'
        '  50 chapters (~1.4k ch/ea): ${swTrans50.elapsedMilliseconds} ms '
        '(${(swTrans50.elapsedMilliseconds / 50).toStringAsFixed(2)} ms/ch)',
      );
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );
}
