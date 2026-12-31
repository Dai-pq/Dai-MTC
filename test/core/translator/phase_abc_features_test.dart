import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/ai/translation_engine.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/book_repository.dart';
import 'package:open_novel_ai/core/translator/translation_pipeline.dart';
import 'package:open_novel_ai/core/translator/translation_prompt_codec.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _CaptureEngine implements TranslationEngine {
  _CaptureEngine(this._handler);

  final Future<TranslationResult> Function(TranslationRequest req, int callNo)
      _handler;
  final List<TranslationRequest> calls = [];

  @override
  String get engineId => 'fake:capture';

  @override
  bool get requiresApiKey => false;

  @override
  Future<TranslationResult> translate(TranslationRequest request) async {
    calls.add(request);
    return _handler(request, calls.length);
  }

  @override
  Stream<String> translateStream(TranslationRequest request) async* {}
}

void main() {
  setUpAll(() => sqfliteFfiInit());

  group('Chặng A2 — System Prompt tách Trung/Hàn & 3 mức Hán-Việt', () {
    test('separates Chinese Xianxia vs Urban Modern and enforces Level 1/2/3 rules', () {
      final zhL1 = TranslationPromptCodec.buildSystemPrompt(
        sourceLang: 'zh',
        genreHint: 'Tiên hiệp',
        styleLevel: 1,
      );
      expect(zhL1, contains('Mức 1: Thuần Việt'));
      expect(zhL1, contains('KHÔNG giữ "bản tọa"'));

      final zhL2 = TranslationPromptCodec.buildSystemPrompt(
        sourceLang: 'zh',
        genreHint: 'Tiên hiệp',
      );
      expect(zhL2, contains('Mức 2: Hán-Việt cân bằng'));
      expect(zhL2, contains('bản tọa'));

      final zhUrban = TranslationPromptCodec.buildSystemPrompt(
        sourceLang: 'zh',
        genreHint: 'Đô thị hệ thống',
        styleLevel: 2,
      );
      expect(zhUrban, contains('Đô thị/Hiện đại Trung Quốc'));
      expect(zhUrban, contains('TUYỆT ĐỐI KHÔNG để lọt đại từ tiên hiệp'));
    });

    test('separates Korean Modern/Hunter vs Korean Murim honorifics', () {
      final koModern = TranslationPromptCodec.buildSystemPrompt(
        sourceLang: 'ko',
        genreHint: 'Hunter Hiện đại',
        styleLevel: 2,
      );
      expect(koModern, contains('Hàn Quốc Hiện đại'));
      expect(koModern, contains('kính ngữ Hàn'));
      expect(koModern, contains('TUYỆT ĐỐI KHÔNG dùng đại từ cổ trang Trung Quốc'));

      final koMurim = TranslationPromptCodec.buildSystemPrompt(
        sourceLang: 'ko',
        genreHint: 'Võ hiệp Murim',
        styleLevel: 2,
      );
      expect(koMurim, contains('Võ hiệp Murim Hàn Quốc'));
      expect(koMurim, contains('sư đệ/sư tỷ'));
    });
  });

  group('Chặng C1 & C2 — Nối mạch 2 đoạn cuối & Khóa giới tính Glossary', () {
    test('formats gendered characters into BẢNG NHÂN VẬT and passes trailing context', () {
      final prompt = TranslationPromptCodec.buildUserPrompt(
        const TranslationRequest(
          rawTitle: '第五十二章',
          paragraphs: ['她轻轻摇头。'],
          sourceLang: 'zh',
          genreHint: 'Tiên hiệp',
          glossary: [
            TranslationTerm(src: '陆清羽', vi: 'Lục Thanh Vũ', type: 'char_f'),
            TranslationTerm(src: '沈墨渊', vi: 'Thẩm Mặc Uyên', type: 'char_m'),
            TranslationTerm(src: '玄铁剑灵', vi: 'Huyền Thiết Kiếm Linh', type: 'char_n'),
            TranslationTerm(src: '沧澜宗', vi: 'Thương Lan Tông', type: 'org'),
          ],
          trailingContextParagraphs: [
            'Lục Thanh Vũ thu kiếm vào vỏ.',
            'Thẩm Mặc Uyên chắp tay cảm tạ.',
          ],
          customInstruction: 'Giữ đúng đại từ nàng cho Lục Thanh Vũ.',
        ),
      );

      expect(prompt, contains('=== BẢNG NHÂN VẬT (KHÓA GIỚI TÍNH & ĐẠI TỪ) ==='));
      expect(prompt, contains('陆清羽 => Lục Thanh Vũ | giới tính: NỮ | đại từ ngôi 3: nàng'));
      expect(prompt, contains('沈墨渊 => Thẩm Mặc Uyên | giới tính: NAM | đại từ ngôi 3: hắn'));
      expect(prompt, contains('玄铁剑灵 => Huyền Thiết Kiếm Linh | giới tính: PHI NHÂN | đại từ ngôi 3: nó'));
      expect(prompt, contains('=== GLOSSARY BẮT BUỘC ==='));
      expect(prompt, contains('沧澜宗 => Thương Lan Tông (org)'));
      expect(prompt, contains('=== 2 ĐOẠN VỪA DỊCH TRƯỚC ĐÓ'));
      expect(prompt, contains('Lục Thanh Vũ thu kiếm vào vỏ.'));
      expect(prompt, contains('=== YÊU CẦU CHỈNH SỬA CỦA NGƯỜI ĐỌC ==='));
    });

    test('passes last 2 translated paragraphs and retains chapter characters across chunk boundaries', () async {
      final engine = _CaptureEngine((req, callNo) async {
        if (callNo == 1) {
          return const TranslationResult(
            translatedTitle: 'Chương 52',
            paragraphs: [
              'Đoạn một giới thiệu bối cảnh.',
              'Lục Thanh Vũ ném bình ngọc cho Thẩm Mặc Uyên.',
              'Thẩm Mặc Uyên tiếp lấy bình đan dược.',
            ],
            newTerms: [],
            summary: 'Hai người trú ẩn trong rừng.',
            model: 'fake',
            tokensIn: 100,
            tokensOut: 90,
          );
        }
        return const TranslationResult(
          translatedTitle: 'Chương 52',
          paragraphs: ['Nàng khẽ lắc đầu ra hiệu im lặng.'],
          newTerms: [],
          summary: 'Cả hai lẩn tránh kẻ địch.',
          model: 'fake',
          tokensIn: 70,
          tokensOut: 40,
        );
      });

      final pipeline = TranslationPipeline(engine: engine, maxCharsPerChunk: 30);
      await pipeline.translateChapter(
        const TranslationRequest(
          rawTitle: '第五十二章',
          paragraphs: [
            '陆清羽看着远处。',
            '沈墨渊点点头。',
            '两人休整片刻。',
            '她轻轻摇头，示意噤声。',
          ],
          sourceLang: 'zh',
          genreHint: 'Tiên hiệp',
          styleLevel: 2,
          glossary: [
            TranslationTerm(src: '陆清羽', vi: 'Lục Thanh Vũ', type: 'char_f'),
            TranslationTerm(src: '沈墨渊', vi: 'Thẩm Mặc Uyên', type: 'char_m'),
          ],
        ),
      );

      expect(engine.calls.length, 2);
      // Chunk 2 nhận đúng 2 đoạn dịch cuối của chunk 1 làm ngữ cảnh nối mạch
      expect(engine.calls[1].trailingContextParagraphs, [
        'Lục Thanh Vũ ném bình ngọc cho Thẩm Mặc Uyên.',
        'Thẩm Mặc Uyên tiếp lấy bình đan dược.',
      ]);
      // Dù chunk 2 chỉ có "她轻轻摇头" (không nhắc tên đầy đủ), vẫn giữ nhân vật đã gặp ở chunk 1!
      expect(
        engine.calls[1].glossary.map((g) => g.src),
        containsAll(['陆清羽', '沈墨渊']),
      );
    });
  });

  group('Chặng C3 & B2 Repository — Dịch lại 1 đoạn, giữ chapter_raw, dịch tiêu đề TOC & styleLevel', () {
    test('retranslateSingleParagraph passes ±1 context and updates only target paragraph', () async {
      final db = await AppDatabase.openInMemory();
      addTearDown(db.close);
      final repo = BookRepository(db.db);

      await repo.upsertBook(
        const BookRecord(
          id: 'bk_c3',
          bookIdentityKey: 'bk_c3',
          title: 'Truyện C3',
          genre: 'Tiên hiệp',
        ),
      );
      await repo.upsertChapters('bk_c3', const [
        ChapterRecord(
          id: 'ch_c3_1',
          bookId: 'bk_c3',
          idx: 1,
          title: '第一章',
          url: 'https://example.invalid/1',
        ),
      ]);
      await repo.saveChapterRaw(
        chapterId: 'ch_c3_1',
        rawText: '第一段。\n第二段原句。\n第三段。',
        rawHash: 'h1',
      );
      await repo.saveTranslation(
        bookId: 'bk_c3',
        chapterId: 'ch_c3_1',
        result: const TranslationResult(
          translatedTitle: 'Chương 1: Mở đầu',
          paragraphs: [
            'Đoạn một sạch.',
            'Đoạn hai bị nhầm giới tính thành nàng.',
            'Đoạn ba sạch.',
          ],
          newTerms: [
            TranslationTerm(src: '顾寒霜', vi: 'Cố Hàn Sương', type: 'name'),
          ],
          summary: 'Mở đầu',
          model: 'fake',
          tokensIn: 100,
          tokensOut: 80,
        ),
      );

      // Kiểm tra B2: listTranslatedTitlesByBookId & styleLevel default = 2
      final titles = await repo.listTranslatedTitlesByBookId('bk_c3');
      expect(titles['ch_c3_1'], 'Chương 1: Mở đầu');
      expect(await repo.getTranslationStyleLevel(), 2);
      await repo.setTranslationStyleLevel(3);
      expect(await repo.getTranslationStyleLevel(), 3);

      // Kiểm tra C2: nâng cấp unlocked 'name' -> 'char_m', nhưng không ghi đè khi đã locked
      await repo.saveTranslation(
        bookId: 'bk_c3',
        chapterId: 'ch_c3_1',
        result: const TranslationResult(
          translatedTitle: 'Chương 1: Mở đầu',
          paragraphs: [
            'Đoạn một sạch.',
            'Đoạn hai bị nhầm giới tính thành nàng.',
            'Đoạn ba sạch.',
          ],
          newTerms: [
            TranslationTerm(src: '顾寒霜', vi: 'Cố Hàn Sương', type: 'char_m'),
          ],
          summary: 'Mở đầu',
          model: 'fake',
          tokensIn: 100,
          tokensOut: 80,
        ),
      );
      final terms = await repo.listGlossaryTermRecords(bookId: 'bk_c3');
      expect(terms.single.type, 'char_m');

      // Kiểm tra C3: retranslateSingleParagraph + updateTranslatedParagraph
      final engine = _CaptureEngine((req, _) async {
        return const TranslationResult(
          translatedTitle: 'Chương 1: Mở đầu',
          paragraphs: ['Đoạn hai đã sửa đúng thành hắn.'],
          newTerms: [],
          summary: '',
          model: 'fake',
          tokensIn: 25,
          tokensOut: 15,
        );
      });
      final pipeline = TranslationPipeline(engine: engine);
      final reRes = await pipeline.retranslateSingleParagraph(
        rawTitle: '第一章',
        rawParagraph: '第二段原句。',
        sourceLang: 'zh',
        genreHint: 'Tiên hiệp',
        styleLevel: 2,
        glossary: await repo.listGlossaryTerms('bk_c3'),
        prevTranslatedParagraph: 'Đoạn một sạch.',
        nextTranslatedParagraph: 'Đoạn ba sạch.',
        userNote: 'Cố Hàn Sương là nam, dùng hắn.',
      );

      expect(engine.calls.single.paragraphs, ['第二段原句。']);
      expect(engine.calls.single.trailingContextParagraphs.length, 2);
      expect(engine.calls.single.customInstruction, contains('dùng hắn'));

      await repo.updateTranslatedParagraph(
        chapterId: 'ch_c3_1',
        paragraphIndex: 1,
        newParagraphText: reRes.paragraphs.first,
        extraTokensIn: reRes.tokensIn,
        extraTokensOut: reRes.tokensOut,
      );

      final updated = await repo.getChapterContent('ch_c3_1');
      expect(updated?.translatedParagraphs, [
        'Đoạn một sạch.',
        'Đoạn hai đã sửa đúng thành hắn.',
        'Đoạn ba sạch.',
      ]);
      // Không bao giờ làm thay đổi chapter_raw
      expect(updated?.rawText, '第一段。\n第二段原句。\n第三段。');
    });
  });
}
