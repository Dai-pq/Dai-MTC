import 'dart:convert';

import '../ai/translation_engine.dart';

class ParsedAiTranslation {
  const ParsedAiTranslation({
    required this.translatedTitle,
    required this.paragraphs,
    required this.summary,
    required this.newTerms,
    this.indexedParagraphs = const {},
    this.missingParagraphIndices = const [],
  });

  final String translatedTitle;
  final List<String> paragraphs;
  final String summary;
  final List<TranslationTerm> newTerms;

  /// Ánh xạ chỉ số đoạn 1-based `[k]` -> nội dung đã dịch (rỗng nếu model không đánh số `[k]`).
  final Map<int, String> indexedParagraphs;

  /// Danh sách chỉ số 1-based bị thiếu khi đối chiếu với `expectedParagraphCount`.
  final List<int> missingParagraphIndices;
}

/// Bộ mã hóa/giải mã giao thức dịch `[1]..[n]` + `<<<META` (P0-4, Chặng A2, C1, C2).
/// Tuyệt đối không bọc toàn văn chương vào JSON để tránh lỗi cắt cụt token & escape ngoặc kép.
class TranslationPromptCodec {
  static const String settingStyleLevelKey = 'ai.translation_style_level';

  static bool isCharacterGlossaryType(String type) {
    final t = type.trim().toLowerCase();
    return t == 'char_m' ||
        t == 'char_f' ||
        t == 'char_n' ||
        t == 'character' ||
        t == 'name';
  }

  static bool isGenderedCharacterType(String type) {
    final t = type.trim().toLowerCase();
    return t == 'char_m' || t == 'char_f' || t == 'char_n';
  }

  static String genderDisplayLabel(String type) {
    switch (type.trim().toLowerCase()) {
      case 'char_m':
        return 'Nhân vật Nam (hắn/anh)';
      case 'char_f':
        return 'Nhân vật Nữ (nàng/cô)';
      case 'char_n':
        return 'Phi nhân (nó)';
      case 'character':
      case 'name':
        return 'Nhân vật';
      case 'place':
        return 'Địa danh / Tông môn';
      case 'org':
        return 'Tổ chức / Môn phái';
      case 'skill':
        return 'Công pháp / Chiêu thức';
      case 'realm':
        return 'Cảnh giới';
      default:
        return 'Thuật ngữ khác';
    }
  }

  static bool _isModernGenre(String? genreHint) {
    if (genreHint == null || genreHint.trim().isEmpty) return false;
    final g = genreHint.toLowerCase();
    return g.contains('đô thị') ||
        g.contains('do thi') ||
        g.contains('hiện đại') ||
        g.contains('hien dai') ||
        g.contains('urban') ||
        g.contains('modern') ||
        g.contains('hệ thống') ||
        g.contains('hunter') ||
        g.contains('khoa huyễn') ||
        g.contains('vườn trường') ||
        g.contains('ngôn tình hiện đại');
  }

  static bool _isMurimOrAncientGenre(String? genreHint) {
    if (genreHint == null || genreHint.trim().isEmpty) return false;
    final g = genreHint.toLowerCase();
    return g.contains('murim') ||
        g.contains('võ hiệp') ||
        g.contains('vo hiep') ||
        g.contains('kiếm hiệp') ||
        g.contains('kiem hiep') ||
        g.contains('tiên hiệp') ||
        g.contains('tien hiep') ||
        g.contains('tu tiên') ||
        g.contains('huyền huyễn') ||
        g.contains('cổ trang') ||
        g.contains('xianxia') ||
        g.contains('wuxia');
  }

  /// System Prompt chuẩn sau kiểm chứng chấm mù Bước 1.0 (mặc định Mức 2 = Cân bằng):
  /// - Tách quy tắc riêng cho tiếng Trung (`zh`) và tiếng Hàn (`ko`).
  /// - 3 mức Hán-Việt / từ vựng (1: Thuần Việt, 2: Cân bằng [mặc định], 3: Đậm Hán-Việt/Sát gốc).
  /// - Khóa giới tính & đại từ ngôi 3 theo Bảng Nhân Vật (ưu tiên hơn lỗi đánh máy `他/她`).
  static String buildSystemPrompt({
    required String sourceLang,
    String? genreHint,
    int styleLevel = 2,
  }) {
    final level = styleLevel.clamp(1, 3);
    final lang = sourceLang.trim().toLowerCase();
    final isZh = lang.startsWith('zh') || lang.contains('trung') || lang.contains('cn');
    final isKo = lang.startsWith('ko') || lang.contains('hàn') || lang.contains('han') || lang.contains('kr');
    final genreNote = (genreHint != null && genreHint.trim().isNotEmpty)
        ? 'Thể loại: ${genreHint.trim()}. '
        : '';

    final String langBlock;
    final String styleBlock;

    if (isZh) {
      langBlock =
          'Bạn là biên tập viên dịch tiểu thuyết mạng Trung Quốc sang tiếng Việt, '
          'giàu kinh nghiệm biên tập bản dịch mượt như sách xuất bản, tuyệt đối không viết câu cụt kiểu máy dịch/convert. $genreNote';
      final isUrban = _isModernGenre(genreHint) && !_isMurimOrAncientGenre(genreHint);
      if (isUrban) {
        if (level == 1) {
          styleBlock =
              'PHONG CÁCH (Đô thị/Hiện đại Trung Quốc — Mức 1: Thuần Việt đời thường):\n'
              '- Văn phong hiện đại tự nhiên; dùng "anh/cô/tôi/cậu/em/chị" phù hợp tuổi tác và chức vụ.\n'
              '- TUYỆT ĐỐI KHÔNG dùng đại từ cổ trang ("hắn/nàng/ngươi/ta/bản tọa/tại hạ/đạo hữu").\n'
              '- Việt hóa gọn gàng thông báo hệ thống và thuật ngữ công việc.';
        } else if (level == 3) {
          styleBlock =
              'PHONG CÁCH (Đô thị/Hiện đại Trung Quốc — Mức 3: Sát ngữ điệu webnovel Trung):\n'
              '- Giữ nhịp câu gọn, dứt khoát và thuật ngữ Hệ thống/Kỹ năng mang âm hưởng Hán-Việt rõ nét khi phù hợp.\n'
              '- Vẫn dùng đại từ hiện đại ("anh/cô/tôi/cậu/em"), KHÔNG lẫn đại từ cổ trang ("bản tọa/đạo hữu/nàng").';
        } else {
          styleBlock =
              'PHONG CÁCH (Đô thị/Hiện đại Trung Quốc — Mức 2: Hiện đại cân bằng):\n'
              '- Văn phong đô thị mượt mà, tự nhiên; dùng "anh/cô/tôi/em/chị/cậu" theo đúng quan hệ công sở/đời thường.\n'
              '- TUYỆT ĐỐI KHÔNG để lọt đại từ tiên hiệp ("hắn/nàng/bản tọa/tại hạ/đạo hữu").\n'
              '- Với bảng Hệ thống/Kỹ năng, giữ nhịp gọn kiểu webnovel hiện đại, dùng tên kỹ năng Hán-Việt đẹp khi có trong Glossary.';
        }
      } else {
        if (level == 1) {
          styleBlock =
              'PHONG CÁCH (Tiên hiệp/Cổ trang — Mức 1: Thuần Việt tự nhiên):\n'
              '- Diễn đạt mạch lạc, dễ đọc với người mới; tránh dùng từ Hán-Việt nặng nề.\n'
              '- Danh xưng và đại từ ngôi 1/2: KHÔNG giữ "bản tọa", "tại hạ", "đạo hữu"; chuyển tự nhiên sang "ta", "ngươi", "các hạ/bằng hữu" đúng sắc thái cao ngạo hay lễ phép.\n'
              '- Chỉ giữ âm Hán-Việt cho tên riêng nhân vật, tông môn, chiêu thức và cảnh giới cố định trong Glossary.';
        } else if (level == 3) {
          styleBlock =
              'PHONG CÁCH (Tiên hiệp/Cổ trang — Mức 3: Đậm Hán-Việt cổ phong):\n'
              '- Ưu tiên sắc thái cổ phong mạnh mẽ, nhịp câu gọn sắc, giữ tối đa từ Hán-Việt giàu hình ảnh, thành ngữ, danh xưng ("bản tọa", "tại hạ", "đạo hữu") và đại từ "ta/ngươi/hắn/nàng".\n'
              '- Tuyệt đối vẫn phải đúng ngữ pháp tiếng Việt, rõ nghĩa, không để nguyên cấu trúc ngữ pháp tiếng Trung.';
        } else {
          styleBlock =
              'PHONG CÁCH (Tiên hiệp/Cổ trang — Mức 2: Hán-Việt cân bằng, chuẩn ngữ pháp tiếng Việt):\n'
              '- Giữ trọn chất Tiên hiệp/Huyền huyễn: dùng đại từ cổ trang hợp ngữ cảnh ("ta/ngươi/hắn/nàng/y/lão"), giữ danh xưng đặc trưng ("bản tọa", "tại hạ", "đạo hữu", "sư huynh/sư muội").\n'
              '- Giữ âm Hán-Việt cho cảnh giới, công pháp, chiêu thức, tông môn, bảo vật và thành ngữ 4 chữ khi tạo nhịp văn hay.\n'
              '- Câu văn phải chuẩn ngữ pháp tiếng Việt, trôi chảy, KHÔNG đảo ngữ máy móc hay sượng kiểu văn convert.';
        }
      }
    } else if (isKo) {
      langBlock =
          'Bạn là biên tập viên dịch tiểu thuyết mạng Hàn Quốc (webnovel) sang tiếng Việt, '
          'nhạy bén với hệ thống kính ngữ tiếng Hàn (존댓말/반말) và văn phong từng thể loại. $genreNote';
      final isMurim = _isMurimOrAncientGenre(genreHint);
      if (isMurim) {
        styleBlock =
            'PHONG CÁCH (Võ hiệp Murim Hàn Quốc — Mức $level):\n'
            '- Sử dụng văn phong võ hiệp Hán-Việt tự nhiên: giữ tên môn phái, chiêu thức, nội công và danh xưng võ lâm ("sư đệ/sư tỷ/sư huynh/chưởng môn nhân/Ma Giáo").\n'
            '- Dùng đại từ võ hiệp ("ta/ngươi/hắn/nàng/tại hạ") đồng thời giữ rõ sắc thái kính ngữ Hàn (người dưới thưa kính cẩn, người trên nói uy nghiêm/ngang hàng).';
      } else {
        final vocabNote = level == 1
            ? 'Việt hóa tối đa thuật ngữ Hunter (Cổng, Hầm ngục, Bang hội, Phòng Trùm, Cuộc đột kích).'
            : (level == 3
                ? 'Giữ sát thuật ngữ gốc quen thuộc của dòng Hunter Hàn (Gate, Dungeon, Guild, Boss room, Raid).'
                : 'Cân bằng tự nhiên theo thói quen độc giả Việt (Cổng cấp S / hầm ngục / bang hội hoặc Raid/Boss gọn gàng nhất quán).');
        styleBlock =
            'PHONG CÁCH (Hàn Quốc Hiện đại / Hunter — Mức $level):\n'
            '- $vocabNote\n'
            '- Tôn trọng hệ thống kính ngữ Hàn: hậu bối/cấp dưới dùng lời kính cẩn ("đội trưởng/tiền bối/em/tôi"); tiền bối/cấp trên nói thân mật hoặc ra lệnh ("cậu/em/chị/tôi" hoặc gọi thẳng tên).\n'
            '- TUYỆT ĐỐI KHÔNG dùng đại từ cổ trang Trung Quốc ("hắn/nàng/ta/ngươi/bản tọa/tại hạ").';
      }
    } else {
      langBlock =
          'Bạn là dịch giả tiểu thuyết chuyên nghiệp dịch từ $sourceLang sang tiếng Việt tự nhiên, '
          'giữ đúng văn phong và xưng hô. $genreNote';
      styleBlock = 'Tuân thủ nghiêm ngặt Glossary và mạch xưng hô nhất quán.';
    }

    const pronounBlock =
        'QUY TẮC KHÓA GIỚI TÍNH & ĐẠI TỪ (ƯU TIÊN CAO NHẤT):\n'
        '- Luôn kiểm tra mục BẢNG NHÂN VẬT và GLOSSARY trước khi chọn đại từ ngôi 3 ("hắn/nàng/anh/cô/y/nó").\n'
        '- Nếu bản gốc có lỗi đánh máy chữ "他/她" ngược giới tính hoặc lược chủ ngữ, PHẢI dịch theo đúng giới tính trong BẢNG NHÂN VẬT và mạch ngữ cảnh.\n'
        '- Tuyệt đối KHÔNG để sót chữ Hán/Hàn/Ả Rập hoặc ký tự lỗi ghép vần trong bản dịch tiếng Việt.';

    const protocolBlock =
        'ĐỊNH DẠNG ĐẦU RA BẮT BUỘC:\n'
        '- Giữ ĐỦ và ĐÚNG thứ tự từng chỉ số đoạn [1]..[n] khớp 1-1 với đầu vào. TUYỆT ĐỐI không gộp đoạn, không bỏ sót đoạn.\n'
        'TITLE: <tiêu đề chương đã dịch>\n'
        '[1] <đoạn 1 đã dịch>\n'
        '[2] <đoạn 2 đã dịch>\n'
        '...\n'
        '<<<META\n'
        '{"summary":"tóm tắt 1-2 câu diễn biến chương","terms":[{"src":"tên gốc mới","vi":"tên Việt","type":"char_m|char_f|char_n|skill|org|realm|place|term"}]}\n'
        'META>>>\n'
        'Không thêm lời giải thích ngoài định dạng trên.';

    return '$langBlock\n\n$styleBlock\n\n$pronounBlock\n\n$protocolBlock';
  }

  static String buildUserPrompt(TranslationRequest request) {
    final buf = StringBuffer();
    final genderedChars = request.glossary
        .where((t) => isGenderedCharacterType(t.type))
        .toList();
    final otherGlossary = request.glossary
        .where((t) => !isGenderedCharacterType(t.type))
        .toList();

    if (genderedChars.isNotEmpty) {
      final modern = _isModernGenre(request.genreHint) &&
          !_isMurimOrAncientGenre(request.genreHint);
      buf.writeln('=== BẢNG NHÂN VẬT (KHÓA GIỚI TÍNH & ĐẠI TỪ) ===');
      for (final term in genderedChars) {
        final t = term.type.trim().toLowerCase();
        final genderLabel = t == 'char_m'
            ? 'NAM'
            : (t == 'char_f' ? 'NỮ' : 'PHI NHÂN');
        final pronoun = t == 'char_m'
            ? (modern ? 'anh' : 'hắn')
            : (t == 'char_f' ? (modern ? 'cô' : 'nàng') : 'nó');
        buf.writeln(
          '${term.src} => ${term.vi} | giới tính: $genderLabel | đại từ ngôi 3: $pronoun',
        );
      }
      buf.writeln();
    }

    if (otherGlossary.isNotEmpty) {
      buf.writeln('=== GLOSSARY BẮT BUỘC ===');
      for (final term in otherGlossary) {
        buf.writeln('${term.src} => ${term.vi} (${term.type})');
      }
      buf.writeln();
    }

    if (request.previousSummary != null &&
        request.previousSummary!.trim().isNotEmpty) {
      buf.writeln('=== TÓM TẮT CHƯƠNG TRƯỚC ===');
      buf.writeln(request.previousSummary!.trim());
      buf.writeln();
    }

    if (request.trailingContextParagraphs.isNotEmpty) {
      buf.writeln(
        '=== 2 ĐOẠN VỪA DỊCH TRƯỚC ĐÓ (CHỈ ĐỂ NỐI MẠCH XƯNG HÔ, KHÔNG DỊCH LẠI) ===',
      );
      for (final p in request.trailingContextParagraphs) {
        if (p.trim().isNotEmpty) buf.writeln(p.trim());
      }
      buf.writeln();
    }

    if (request.customInstruction != null &&
        request.customInstruction!.trim().isNotEmpty) {
      buf.writeln('=== YÊU CẦU CHỈNH SỬA CỦA NGƯỜI ĐỌC ===');
      buf.writeln(request.customInstruction!.trim());
      buf.writeln();
    }

    buf.writeln('TITLE: ${request.rawTitle}');
    for (var i = 0; i < request.paragraphs.length; i++) {
      buf.writeln('[${i + 1}] ${request.paragraphs[i]}');
    }
    return buf.toString().trim();
  }

  static ParsedAiTranslation parseResponse(
    String rawOutput, {
    required String fallbackTitle,
    int? expectedParagraphCount,
  }) {
    var text = rawOutput.trim();
    // Gỡ markdown code fence nếu model tự bọc
    text = text
        .replaceAll(RegExp(r'^```[a-zA-Z]*\r?\n'), '')
        .replaceAll(RegExp(r'\r?\n```$'), '')
        .trim();

    String bodyPart = text;
    String metaPart = '';
    final metaIdx = text.indexOf('<<<META');
    if (metaIdx >= 0) {
      bodyPart = text.substring(0, metaIdx).trim();
      metaPart = text.substring(metaIdx + '<<<META'.length).trim();
      final endIdx = metaPart.indexOf('META>>>');
      if (endIdx >= 0) {
        metaPart = metaPart.substring(0, endIdx).trim();
      }
    }

    var translatedTitle = fallbackTitle;
    final indexed = <int, String>{};
    final fallbackLines = <String>[];

    for (final rawLine in bodyPart.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;

      final titleMatch =
          RegExp(r'^TITLE\s*:\s*(.+)$', caseSensitive: false).firstMatch(line);
      if (titleMatch != null) {
        translatedTitle = titleMatch.group(1)!.trim();
        continue;
      }

      final paraMatch = RegExp(r'^\[(\d+)\]\s*(.*)$').firstMatch(line);
      if (paraMatch != null) {
        final idx = int.tryParse(paraMatch.group(1)!) ?? 0;
        final content = paraMatch.group(2)!.trim();
        if (idx > 0 && content.isNotEmpty) {
          indexed[idx] = content;
        }
        continue;
      }

      fallbackLines.add(line);
    }

    final missingIndices = <int>[];
    final List<String> paragraphs;
    if (indexed.isNotEmpty) {
      if (expectedParagraphCount != null && expectedParagraphCount > 0) {
        paragraphs = List<String>.generate(expectedParagraphCount, (i) {
          final k = i + 1;
          final val = indexed[k];
          if (val == null || val.isEmpty) {
            missingIndices.add(k);
            return '';
          }
          return val;
        });
        // Giữ thêm đoạn vượt số lượng (nếu có) ở cuối để không làm mất chữ.
        final extraKeys = indexed.keys
            .where((k) => k > expectedParagraphCount)
            .toList()
          ..sort();
        for (final k in extraKeys) {
          final val = indexed[k];
          if (val != null && val.isNotEmpty) {
            paragraphs.add(val);
          }
        }
      } else {
        paragraphs = (indexed.entries.toList()
              ..sort((a, b) => a.key.compareTo(b.key)))
            .map((e) => e.value)
            .toList();
      }
    } else {
      paragraphs = List<String>.from(fallbackLines);
      if (expectedParagraphCount != null &&
          expectedParagraphCount > paragraphs.length) {
        for (var k = paragraphs.length + 1; k <= expectedParagraphCount; k++) {
          missingIndices.add(k);
        }
      }
    }

    var summary = '';
    final newTerms = <TranslationTerm>[];
    if (metaPart.isNotEmpty) {
      try {
        final decoded = jsonDecode(metaPart);
        if (decoded is Map<String, dynamic>) {
          summary = (decoded['summary'] as String?)?.trim() ?? '';
          final rawTerms = decoded['terms'];
          if (rawTerms is List) {
            for (final item in rawTerms) {
              if (item is Map<String, dynamic>) {
                final src = (item['src'] as String?)?.trim() ?? '';
                final vi = (item['vi'] as String?)?.trim() ?? '';
                final type = (item['type'] as String?)?.trim() ?? 'term';
                if (src.isNotEmpty && vi.isNotEmpty) {
                  newTerms.add(TranslationTerm(src: src, vi: vi, type: type));
                }
              }
            }
          }
        }
      } catch (_) {
        // Nếu META bị cắt cụt do giới hạn output token, vẫn giữ nguyên toàn bộ đoạn đã dịch.
      }
    }

    return ParsedAiTranslation(
      translatedTitle: translatedTitle,
      paragraphs: paragraphs,
      summary: summary,
      newTerms: newTerms,
      indexedParagraphs: Map<int, String>.unmodifiable(indexed),
      missingParagraphIndices: List<int>.unmodifiable(missingIndices),
    );
  }
}
