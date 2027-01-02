import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/ai/translation_engine.dart';
import 'package:open_novel_ai/core/replacer/text_replacer.dart';
import 'package:open_novel_ai/core/translator/vietphrase_engine.dart';

/// Bộ kiểm thử QA đầy đủ 6 bộ mẫu (Tiên hiệp, Metadata/Số Hán, Rác web/Phồn thể/Ký tự ẩn,
/// Ngữ pháp phức/Slang/Hệ thống, Đô thị/replace_rules/Tiếng Hàn, Hiệu năng/Anti-ReDoS/Biên).
void main() {
  late VietPhraseDictionary dictPack;

  setUp(() {
    dictPack = VietPhraseDictionary(
      names: const {
        '林风': 'Lâm Phong',
        '叶明月': 'Diệp Minh Nguyệt',
        '青云峰': 'Thanh Vân Phong',
        '青云宗': 'Thanh Vân Tông',
        '王腾': 'Vương Đằng',
        '紫霞神功': 'Tử Hà Thần Công',
        '陆尘': 'Lục Trần',
      },
      vietPhrase: const {
        '筑基期巅峰': 'Trúc Cơ kỳ đỉnh phong',
        '金丹期大圆满': 'Kim Đan kỳ đại viên mãn',
        '重中之重': 'trọng trung chi trọng',
        '重修': 'trùng tu',
        '重塑': 'trùng tố',
        '行色匆匆': 'hành sắc thông thông',
        '这一行': 'ngành này',
        '社死': 'xấu hổ muốn độn thổ',
        '牛逼': 'quá đỉnh',
        '吃瓜群众': 'dân hóng chuyện',
        '破防': 'sụp đổ tâm lý',
        '苟住': 'núp lùm giữ mạng',
        '稳健发育': 'tu luyện chắc chắn',
        '养虎为患': 'nuôi ong tay áo',
        '难如登天': 'khó như lên trời',
        '倒吸一口凉气': 'hít một ngụm khí lạnh',
        '恐怖如斯': 'đáng sợ tới mức này',
        '一石二鸟': 'một mũi tên trúng hai đích',
        '赔了夫人又折兵': 'mất cả chì lẫn chài',
        '胸有成竹': 'nắm chắc phần thắng',
        '面面相觑': 'nhìn nhau ngơ ngác',
      },
    );
  });

  group('Bộ 1 — Tiên hiệp / Huyền huyễn (把 lượng từ, Trie, Đa nghĩa, 被/比/的)', () {
    test('distinguishes classifier 那把 (thanh kia) from preposition 把 (đem)', () {
      final classifier = dictPack.translateText(
        '林风站在青云峰的演武场上，手里紧紧握着那把师尊赐给他的破旧长剑。',
      );
      expect(classifier, contains('Lâm Phong'));
      expect(classifier, contains('Thanh Vân Phong'));
      expect(classifier, contains('thanh kia'));
      expect(classifier, isNot(contains('đem')));

      final prep = dictPack.translateText(
        '他把体内的灵气疯狂地运转起来，却被对面的王腾一掌打飞了出去。',
      );
      expect(prep, contains('Hắn đem'));
      expect(prep, contains('trong cơ thể'));
      expect(prep, contains('linh khí'));
      expect(prep, contains('bị'));
      expect(prep, contains('Vương Đằng'));
      expect(prep, contains('đánh bay'));
    });

    test('resolves longest-match terms & polysemous compounds cleanly', () {
      final poly1 = dictPack.translateText(
        '这本《紫霞神功》乃是上古残卷，重中之重，若想重修此法，必须重塑丹田。',
      );
      expect(poly1, contains('Tử Hà Thần Công'));
      expect(poly1, contains('trọng trung chi trọng'));
      expect(poly1, contains('trùng tu'));
      expect(poly1, contains('trùng tố'));

      final poly2 = dictPack.translateText(
        '他行色匆匆地走进坊市，发现这一行的水比想象中还要深。',
      );
      expect(poly2, contains('hành sắc thông thông'));
      expect(poly2, contains('ngành này'));
    });
  });

  group('Bộ 2 — Tiêu đề chương, Số Hán & translateMetadata() trộn ngôn ngữ', () {
    test('normalizes chapter headers with spaces, zero-padded numbers & special prefixes', () {
      expect(dictPack.translateMetadata('第十二章 暗流涌动（求月票）'), startsWith('Chương 12 '));
      expect(dictPack.translateMetadata('第一百零八回 剑斩元婴【加更】'), startsWith('Hồi 108 '));
      final complex = dictPack.translateMetadata(
        '第三卷 东域风云 - 第二千零二十五章 终局之战（二合一 1/2）',
      );
      expect(complex, contains('Quyển 3'));
      expect(complex, contains('Chương 2025'));
      expect(complex, contains('1/2'));
      expect(dictPack.translateMetadata('第 005 章 系统觉醒'), startsWith('Chương 5 '));
      expect(dictPack.translateMetadata('番外：师尊的往事'), startsWith('Ngoại truyện:'));
      expect(dictPack.translateMetadata('序章 楔子'), 'Mở đầu Tiết tử');
      expect(dictPack.translateMetadata('大结局：大道独行'), startsWith('Đại kết cục:'));
    });

    test('preserves pure Vietnamese & VN+EN and translates only CJK segments in mixed text', () {
      const vn = 'Phàm Nhân Tu Tiên Truyện - Bản Dịch Thủ Công Của Nhóm Dịch';
      const vnEn =
          'Main tên Trần Minh, sở hữu System cấp SSS, chuyên cày EXP ở khu vực A-09 để thăng cấp tu vi.';
      expect(dictPack.translateMetadata(vn), vn);
      expect(dictPack.translateMetadata(vnEn), vnEn);

      final mixed = dictPack.translateMetadata(
        'Nhân vật chính 林风 đang ở 筑基期, quyết tâm đột phá 金丹期 trước khi rời khỏi 青云宗.',
      );
      expect(
        mixed,
        'Nhân vật chính Lâm Phong đang ở Trúc Cơ kỳ, quyết tâm đột phá Kim Đan kỳ trước khi rời khỏi Thanh Vân Tông.',
      );
    });
  });

  group('Bộ 3 — Rác web, U+3000, Phồn thể trộn Giản thể & 5 ký tự ẩn', () {
    test('strips BOM, ZWSP, ZWNJ, NBSP, U+3000 cleanly without breaking phrases or headers', () {
      expect(
        dictPack.translateText('第\u3000三\u3000章\u3000\u3000奇遇'),
        startsWith('Chương 3 '),
      );
      expect(
        dictPack.translateText('\uFEFF第1章\u3000测试'),
        startsWith('Chương 1 '),
      );
      final invisibleLine =
          dictPack.translateText('他\u200B把\u200C灵\u00A0气运转起来。');
      expect(invisibleLine, isNot(contains('\u200B')));
      expect(invisibleLine, isNot(contains('\u200C')));
      expect(invisibleLine, contains('Hắn đem linh khí vận chuyển lên'));
    });

    test('converts Traditional Chinese to Simplified before Trie matching', () {
      final trad = dictPack.translateText(
        '\u3000\u3000他運轉體內的靈氣，拔出腰間的長劍，這一次絕對不能輸給眼前的敵人！',
      );
      expect(trad, contains('vận chuyển'));
      expect(trad, contains('trong cơ thể'));
      expect(trad, contains('linh khí'));
      expect(trad, contains('trường kiếm'));
      expect(trad, contains('tuyệt đối'));
      expect(trad, contains('kẻ địch'));
    });

    test('detects and filters web ad/watermark/author-note noise lines', () async {
      const noiseLines = [
        '请记住本站域名：www.example-novel.test，手机阅读更方便！',
        '本章未完，点击下一页继续阅读。',
        '最新章节尽在笔趣阁示例站（bqg-sample.invalid），无弹窗广告！',
        'PS：求推荐票、求收藏、求月票！满五百票明天加更两章！',
        '作者有话说：今天有点卡文，第二更会晚半个小时，谢谢大家支持。',
        '防盗章节提示：m.e*x*a*m*p*l*e-n*o*v*e*l.test，请勿转载！',
      ];
      for (final line in noiseLines) {
        expect(
          VietPhraseDictionary.isWebNoiseLine(line),
          isTrue,
          reason: 'Should flag noise line: $line',
        );
      }

      final engine = VietPhraseEngine(dictionary: dictPack);
      final res = await engine.translate(
        const TranslationRequest(
          rawTitle: '第\u3000三\u3000章\u3000\u3000奇遇',
          paragraphs: [
            '\u3000\u3000林风深吸一口气，缓缓闭上了双眼。',
            ...noiseLines,
          ],
          sourceLang: 'zh',
        ),
      );
      // Bảo toàn ánh xạ 1-1 số đoạn; đoạn truyện giữ nguyên, các dòng rác trả chuỗi rỗng.
      expect(res.paragraphs.length, 1 + noiseLines.length);
      expect(res.paragraphs[0], contains('Lâm Phong'));
      expect(res.paragraphs[0], contains('nhắm lại'));
      for (var i = 1; i < res.paragraphs.length; i++) {
        expect(res.paragraphs[i], isEmpty);
      }

      expect(dictPack.translateText('“你……你竟然真的突破了？！”'), contains('...'));
      expect(dictPack.translateText('————'), '—');
    });
  });

  group('Bộ 4 — Ngữ pháp phức, Thành ngữ, Slang & Bảng Hệ thống', () {
    test('preserves system tokens Lv.15, +2.5%, +5000, 100%, SSS, → and fixes 在了{0}上', () {
      final sys1 = dictPack.translateText(
        '【叮！恭喜宿主完成隐藏任务，获得经验值 EXP +5000，金币 +1000，HP 恢复 100%，解锁 SSS 级天赋：时间静止（冷却时间：24 小时）。】',
      );
      expect(sys1, contains('EXP +5000'));
      expect(sys1, contains('+1000'));
      expect(sys1, contains('100%'));
      expect(sys1, contains('SSS'));

      final sys2 = dictPack.translateText('[等级：Lv.15 → Lv.16]');
      expect(sys2, contains('Lv.15'));
      expect(sys2, contains('Lv.16'));
      expect(sys2, contains('→'));

      final sys3 = dictPack.translateText('[暴击率：+2.5%]');
      expect(sys3, contains('+2.5%'));

      final idiom = dictPack.translateText(
        '本来以为是一石二鸟的好计策，没想到最后反而赔了夫人又折兵，众人一时之间胸有成竹的表情僵在了脸上，面面相觑。',
      );
      expect(idiom, contains('một mũi tên trúng hai đích'));
      expect(idiom, contains('mất cả chì lẫn chài'));
      expect(idiom, contains('nắm chắc phần thắng'));
      expect(idiom, contains('nhìn nhau ngơ ngác'));
      // Kiểm chứng fix 在了{0}上 không sinh "trên rồi 脸"
      expect(idiom, isNot(contains('trên rồi')));
    });
  });

  group('Bộ 5 — Đô thị styleLevel, bẫy replace_rules & Fallback Tiếng Hàn', () {
    test('styleLevel 1 uses modern Vietnamese pronouns vs styleLevel 2/3', () {
      const urban = '她看着窗外的大雨，问：“你明天真的要去 A 市出差吗？”他把咖啡递给她，说：“他们在那边的 CPU 测试进度落后了，我得亲自盯着。”';
      final s1 = dictPack.translateText(urban, styleLevel: 1);
      final s2 = dictPack.translateText(urban, styleLevel: 2);
      expect(s1, contains('Cô ấy'));
      expect(s1, contains('Anh ấy'));
      expect(s1, contains('Bọn họ'));
      expect(s1, contains('CPU'));
      expect(s1, contains('A '));
      expect(s2, contains('Nàng'));
      expect(s2, contains('Hắn'));
      expect(s2, contains('Bọn hắn'));
    });

    test('replace_rules wholeWord Unicode protects Vietnamese substrings', () {
      const vnTrap =
          'Tâm trạng của hắn rất tạm bợ, bản thân ta ở tại tầng hầm chỉ biết lặng im chắn trước cánh cửa sắt.';
      final res = TextReplacer.apply(
        sourceText: vnTrap,
        rules: const [
          ReplaceRule(
            id: 'r1',
            scope: 'global',
            pattern: 'ta',
            replacement: 'bản tọa',
            wholeWord: true,
            caseSensitive: false,
          ),
          ReplaceRule(
            id: 'r2',
            scope: 'global',
            pattern: 'hắn',
            replacement: 'y',
            wholeWord: true,
            caseSensitive: false,
          ),
        ],
      );
      expect(
        res.renderedText,
        'Tâm trạng của y rất tạm bợ, bản thân bản tọa ở tại tầng hầm chỉ biết lặng im chắn trước cánh cửa sắt.',
      );
      expect(res.totalMatches, 2);
    });

    test('preserves Korean Hangul text cleanly without inserting spaces between syllables', () {
      const ko = '제12화 각성. 김진우는 차가운 공기를 마시며 눈을 떴다. "이것이... 마법인가?"';
      expect(dictPack.translateText(ko), ko);
      expect(dictPack.translateMetadata(ko), ko);
    });
  });

  group('Bộ 6 — Hiệu năng, Anti-ReDoS & Ký tự biên', () {
    test('translates 645+ continuous punctuationless CJK chars under 200ms and keeps edge symbols intact', () {
      const longNoPunct =
          '他看着站在远处的那个身穿青色长袍手里拿着一把散发着诡异黑光的长剑并且把身边的所有空气都撕裂开来被无数雷电缠绕着的神秘年轻人心里忽然涌起了一种从来没有体验过的深深恐惧和一种说不清楚的莫名熟悉感因为他总觉得自己好像在很久以前的某个梦境里曾经见过这个把整片天空都映照得无比绚丽却又充满杀机的可怕背影而在那道背影转过身来准备对着眼前这片早已被鲜血染红的大地挥出那一剑的瞬间时间仿佛都在这一刻彻底静止了下来连远处山峰上的风声都消失得无影无踪';
      final sw = Stopwatch()..start();
      final out3x = dictPack.translateText(longNoPunct * 3);
      sw.stop();
      debugPrint(
        '[QA B6 PERF] ${longNoPunct.length * 3} chars no-punct -> ${sw.elapsedMilliseconds} ms',
      );
      expect(sw.elapsedMilliseconds, lessThan(200));
      expect(out3x, contains('một thanh')); // không bị bẫy 把 làm lượng từ

      expect(dictPack.translateText('好'), 'Tốt');
      expect(dictPack.translateText('............'), '............');
      expect(dictPack.translateText('! ?'), '! ?');
      expect(dictPack.translateText('1234567890'), '1234567890');
      expect(dictPack.translateText('★✦♠❄●'), '★✦♠❄●');
    });

    test('applies expanded starter complex-sentence LuatNhan rules accurately', () {
      final d = VietPhraseDictionary();
      expect(
        d.translateText('虽然实力强大但是他并不骄傲。').toLowerCase(),
        contains('tuy rằng'),
      );
      expect(
        d.translateText('他不仅修仙而且实力强大。').toLowerCase(),
        allOf(contains('không chỉ'), contains('mà còn')),
      );
      expect(
        d.translateText('连长老也震惊了。').toLowerCase(),
        allOf(contains('ngay cả'), contains('cũng')),
      );
      expect(
        d.translateText('他一边修炼一边吸收灵气。').toLowerCase(),
        contains('vừa'),
      );
      expect(
        d.translateText('他把宝剑丢进空间。').toLowerCase(),
        allOf(contains('ném'), contains('vào')),
      );
      expect(
        d.translateText('敌人被长老打飞。').toLowerCase(),
        allOf(contains('bị'), contains('đánh bay')),
      );
    });
  });
}
