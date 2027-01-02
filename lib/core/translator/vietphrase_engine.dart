import '../ai/translation_engine.dart';

class _VpTrieNode {
  final Map<int, _VpTrieNode> children = <int, _VpTrieNode>{};
  String? value;
}

/// Quy tắc Luật Nhân (kiểu QuickTranslator `LuatNhan.txt`), hỗ trợ biến `{0}`, `{1}`, `{2}`.
/// Ví dụ: `最{0}的={0} nhất`, `越{0}越{1}=càng {0} càng {1}`, `{0}之力=chi lực {0}`.
class LuatNhanRule {
  const LuatNhanRule({
    required this.pattern,
    required this.replacement,
    required this.literalParts,
    required this.slotIndices,
    required this.literalLength,
  });

  final String pattern;
  final String replacement;

  /// Các đoạn văn bản cố định xen kẽ biến (luôn có `slotIndices.length + 1` phần tử).
  final List<String> literalParts;

  /// Thứ tự chỉ số biến `{i}` xuất hiện trong [pattern] (vd `[0]` hoặc `[0, 1]`).
  final List<int> slotIndices;

  /// Tổng độ dài phần chữ cố định để sắp xếp ưu tiên khớp đặc hiệu nhất trước.
  final int literalLength;

  bool get hasLeadingWildcard => literalParts.first.isEmpty;

  /// Độ dài tối đa an toàn cho mỗi biến `{i}` để chống ReDoS và tránh khớp tràn câu.
  static const int maxSlotChars = 12;

  static final RegExp _placeholderRegex = RegExp(r'\{([0-2])\}');

  static LuatNhanRule? tryParse(String pattern, String replacement) {
    final pat = pattern.trim();
    final rep = replacement.trim();
    if (pat.isEmpty || rep.isEmpty) return null;

    final matches = _placeholderRegex.allMatches(pat).toList();
    if (matches.isEmpty || matches.length > 3) return null;

    final literals = <String>[];
    final slots = <int>[];
    var cursor = 0;
    for (final m in matches) {
      final lit = pat.substring(cursor, m.start);
      // Không chấp nhận 2 biến liền kề không có chữ ngăn cách (`{0}{1}`).
      if (slots.isNotEmpty && lit.isEmpty) return null;
      literals.add(lit);
      slots.add(int.parse(m.group(1)!));
      cursor = m.end;
    }
    literals.add(pat.substring(cursor));

    final litLen = literals.fold<int>(0, (sum, s) => sum + s.length);
    // Phải có ít nhất 1 ký tự cố định để neo quy tắc.
    if (litLen == 0) return null;

    return LuatNhanRule(
      pattern: pat,
      replacement: rep,
      literalParts: literals,
      slotIndices: slots,
      literalLength: litLen,
    );
  }
}

/// Bộ từ điển + bộ lọc dịch offline nhiều tầng chuẩn QuickTranslator (0 API Key, `O(L)`).
/// Thứ tự ưu tiên:
/// 0. Pre-filter: xóa ký tự ẩn (`BOM/ZWSP/ZWNJ/ZWJ/WJ/SHY/NBSP`), chuẩn hóa `U+3000`,
///    quy đổi Phồn thể -> Giản thể, lọc dòng rác/watermark web, chuẩn hóa tiêu đề `第...章/回/卷/节`.
/// 1. Glossary của truyện (`glossaryOverlay`)
/// 2. `Names.txt` (Tên riêng)
/// 3. `LuatNhan.txt` (Quy tắc mẫu `{0}`, `{1}`, `{2}`)
/// 4. `VietPhrase.txt` (Cụm từ & lượng từ tránh bẫy `把`)
/// 5. `ChinesePhienAmWords.txt` (Hán-Việt đơn)
/// 6. Tầng đảo ngữ & làm mượt câu tiếng Việt theo `styleLevel` (`1/2/3`, ranh giới Unicode).
class VietPhraseDictionary {
  VietPhraseDictionary({
    Map<String, String> names = const {},
    Map<String, String> luatNhan = const {},
    Map<String, String> vietPhrase = const {},
    Map<String, String> hanViet = const {},
    bool includeStarterEntries = true,
  })  : _namesCount = names.length,
        _luatNhanCount = luatNhan.length,
        _vietPhraseCount = vietPhrase.length,
        _hanVietCount = hanViet.length {
    // Nạp từ ưu tiên thấp -> cao để tầng cao hơn ghi đè tầng thấp hơn trong Trie tổng.
    if (includeStarterEntries) {
      _insertAll(_root, _starterHanViet);
      _insertAll(_root, _starterVietPhrase);
    }
    _insertAll(_root, hanViet);
    _insertAll(_root, vietPhrase);
    _insertAll(_root, names);
    _insertAll(_namesRoot, names);

    // Nạp Luật Nhân: quy tắc người dùng ghi đè quy tắc khởi đầu cùng pattern.
    final mergedLuatNhan = <String, String>{};
    if (includeStarterEntries) {
      mergedLuatNhan.addAll(_starterLuatNhan);
    }
    mergedLuatNhan.addAll(luatNhan);
    _indexLuatNhan(mergedLuatNhan);
  }

  final _VpTrieNode _root = _VpTrieNode();
  final _VpTrieNode _namesRoot = _VpTrieNode();
  final Map<int, List<LuatNhanRule>> _anchoredLuatNhan = {};
  final List<LuatNhanRule> _leadingWildcardLuatNhan = [];

  final int _namesCount;
  final int _luatNhanCount;
  final int _vietPhraseCount;
  final int _hanVietCount;

  int get namesCount => _namesCount;
  int get luatNhanCount => _luatNhanCount;
  int get vietPhraseCount => _vietPhraseCount;
  int get hanVietCount => _hanVietCount;
  int get totalUserEntries =>
      _namesCount + _luatNhanCount + _vietPhraseCount + _hanVietCount;

  void _indexLuatNhan(Map<String, String> entries) {
    final parsed = <LuatNhanRule>[];
    for (final entry in entries.entries) {
      final rule = LuatNhanRule.tryParse(entry.key, entry.value);
      if (rule != null) parsed.add(rule);
    }
    // Ưu tiên quy tắc có nhiều chữ cố định hơn (đặc hiệu hơn) trước.
    parsed.sort((a, b) {
      final byLit = b.literalLength.compareTo(a.literalLength);
      if (byLit != 0) return byLit;
      return b.pattern.length.compareTo(a.pattern.length);
    });

    for (final rule in parsed) {
      if (rule.hasLeadingWildcard) {
        _leadingWildcardLuatNhan.add(rule);
      } else {
        final key = rule.literalParts.first.codeUnitAt(0);
        _anchoredLuatNhan.putIfAbsent(key, () => <LuatNhanRule>[]).add(rule);
      }
    }
  }

  static void _insertAll(_VpTrieNode root, Map<String, String> entries) {
    for (final entry in entries.entries) {
      final key = entry.key.trim();
      final val = entry.value.trim();
      if (key.isEmpty || val.isEmpty) continue;
      _insertOne(root, key, val);
    }
  }

  static void _insertOne(_VpTrieNode root, String key, String value) {
    var node = root;
    for (var i = 0; i < key.length; i++) {
      final unit = key.codeUnitAt(i);
      node = node.children.putIfAbsent(unit, _VpTrieNode.new);
    }
    node.value = value;
  }

  /// Parse định dạng từ điển VietPhrase chuẩn (`key=val1/val2/val3`).
  /// Bỏ qua dòng trống, BOM `\uFEFF` và comment `#` hoặc `//`.
  static Map<String, String> parseKeyValueText(
    String rawText, {
    bool firstMeaningOnly = true,
  }) {
    final cleaned = rawText.startsWith('\uFEFF') ? rawText.substring(1) : rawText;
    final out = <String, String>{};
    for (final rawLine in cleaned.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#') || line.startsWith('//')) {
        continue;
      }
      final eq = line.indexOf('=');
      if (eq <= 0 || eq >= line.length - 1) continue;
      final key = line.substring(0, eq).trim();
      var val = line.substring(eq + 1).trim();
      if (key.isEmpty || val.isEmpty) continue;
      if (firstMeaningOnly && val.contains('/')) {
        val = val
            .split('/')
            .map((s) => s.trim())
            .firstWhere((s) => s.isNotEmpty, orElse: () => val);
      }
      if (val.isNotEmpty) {
        out[key] = val;
      }
    }
    return out;
  }

  /// Parse tệp `LuatNhan.txt` — chỉ giữ các dòng hợp lệ có biến `{0}`..`{2}`.
  static Map<String, String> parseLuatNhanText(
    String rawText, {
    bool firstMeaningOnly = true,
  }) {
    final raw = parseKeyValueText(rawText, firstMeaningOnly: firstMeaningOnly);
    final out = <String, String>{};
    for (final entry in raw.entries) {
      if (LuatNhanRule.tryParse(entry.key, entry.value) != null) {
        out[entry.key] = entry.value;
      }
    }
    return out;
  }

  /// Kiểm tra nhanh chuỗi có chứa chữ Hán (CJK Unified Ideographs) hay không.
  static bool containsCjk(String text) {
    for (final rune in text.runes) {
      if ((rune >= 0x4E00 && rune <= 0x9FFF) ||
          (rune >= 0x3400 && rune <= 0x4DBF)) {
        return true;
      }
    }
    return false;
  }

  /// Kiểm tra chuỗi có chứa ký tự Hàn Quốc (Hangul) hay không.
  static bool containsHangul(String text) {
    for (final rune in text.runes) {
      if ((rune >= 0xAC00 && rune <= 0xD7AF) ||
          (rune >= 0x1100 && rune <= 0x11FF) ||
          (rune >= 0x3130 && rune <= 0x318F)) {
        return true;
      }
    }
    return false;
  }

  static bool _isCjkCodeUnit(int unit) =>
      (unit >= 0x4E00 && unit <= 0x9FFF) || (unit >= 0x3400 && unit <= 0x4DBF);

  static bool _isHangulCodeUnit(int unit) =>
      (unit >= 0xAC00 && unit <= 0xD7AF) ||
      (unit >= 0x1100 && unit <= 0x11FF) ||
      (unit >= 0x3130 && unit <= 0x318F);

  /// Nhận diện dòng rác / watermark web / lời nhắn tác giả thường gặp khi cào web truyện Trung.
  static bool isWebNoiseLine(String rawLine) {
    final cleaned = _stripInvisibleAndNormalizeSpaces(rawLine);
    if (cleaned.isEmpty) return false;
    final simplified = convertTraditionalToSimplified(cleaned);
    for (final pat in _webNoiseLinePatterns) {
      if (pat.hasMatch(simplified)) return true;
    }
    return false;
  }

  static final List<RegExp> _webNoiseLinePatterns = [
    RegExp(r'请记住本站域名'),
    RegExp(r'手机阅读更方便'),
    RegExp(r'本章未完[，,]?\s*点击下一页继续阅读'),
    RegExp(r'最新章节尽在.*无弹窗'),
    RegExp(r'无弹窗广告'),
    RegExp(r'防盗章节(?:提示)?'),
    RegExp(r'请勿转载'),
    RegExp(r'^(?:PS|ps|P\.S\.?)\s*[：:]\s*.*(?:推荐票|月票|收藏|打赏|订阅|加更)'),
    RegExp(r'^作者有话说\s*[：:]'),
    RegExp(r'求推荐票.*求(?:收藏|月票)'),
  ];

  /// Quy đổi nhanh chữ Phồn thể phổ biến trong tiểu thuyết mạng sang Giản thể trước khi tra Trie.
  static String convertTraditionalToSimplified(String input) {
    if (input.isEmpty) return input;
    StringBuffer? buf;
    for (var i = 0; i < input.length; i++) {
      final ch = input[i];
      final mapped = _tradToSimpMap[ch];
      if (mapped != null) {
        buf ??= StringBuffer(input.substring(0, i));
        buf.write(mapped);
      } else if (buf != null) {
        buf.write(ch);
      }
    }
    return buf == null ? input : buf.toString();
  }

  /// Dịch nhanh metadata (tên truyện, tác giả, văn án, tiêu đề chương) miễn phí 0 token.
  /// Nếu văn bản đã là tiếng Việt/Latin/Hàn không có chữ Hán thì giữ nguyên tuyệt đối.
  String translateMetadata(
    String input, {
    List<TranslationTerm> glossaryOverlay = const [],
    int styleLevel = 2,
  }) {
    final trimmed = input.trim();
    if (trimmed.isEmpty || !containsCjk(trimmed)) return input;
    return translateText(
      trimmed,
      glossaryOverlay: glossaryOverlay,
      styleLevel: styleLevel,
      filterWebNoise: false,
    );
  }

  /// Dịch 1 chuỗi văn bản bằng bộ lọc đa tầng chuẩn QuickTranslator + đảo ngữ Việt.
  /// Ưu tiên [glossaryOverlay] của truyện cao nhất, tiếp theo `Names` > `LuatNhan` > `VietPhrase` > `HanViet`.
  String translateText(
    String input, {
    List<TranslationTerm> glossaryOverlay = const [],
    int styleLevel = 2,
    bool filterWebNoise = false,
  }) {
    final cleanedInput = _stripInvisibleAndNormalizeSpaces(input);
    if (cleanedInput.isEmpty) return '';

    // Nếu không có chữ Hán (vd tiếng Hàn Hangul, tiếng Việt, số thuần, ký hiệu đặc biệt):
    // bảo toàn nguyên văn sạch sẽ, không chèn dấu cách phá vỡ từ!
    if (!containsCjk(cleanedInput)) {
      return _normalizeNonCjkText(cleanedInput);
    }

    if (filterWebNoise && isWebNoiseLine(cleanedInput)) {
      return '';
    }

    _VpTrieNode? glossaryRoot;
    if (glossaryOverlay.isNotEmpty) {
      glossaryRoot = _VpTrieNode();
      for (final term in glossaryOverlay) {
        final src = convertTraditionalToSimplified(term.src.trim());
        final vi = term.vi.trim();
        if (src.isNotEmpty && vi.isNotEmpty) {
          _insertOne(glossaryRoot, src, vi);
        }
      }
    }

    final preNormalized = _preprocessRawInput(cleanedInput);
    final tokens = _tokenizeAndTranslate(
      preNormalized,
      glossaryRoot: glossaryRoot,
      allowLuatNhan: true,
    );
    final polished = _polishConvertedText(tokens);
    return _applyVietnameseGrammarFilters(polished, styleLevel: styleLevel);
  }

  static String _normalizeNonCjkText(String input) {
    return input
        .replaceAll('……', '...')
        .replaceAll(RegExp(r'—{2,}'), '—')
        .replaceAll(RegExp(r'[ \t]{2,}'), ' ')
        .trim();
  }

  static final RegExp _structuredTokenRegex = RegExp(
    r'(?:'
    r'Lv\.\d+'
    r'|[A-Za-z0-9]+(?:[.\-/][A-Za-z0-9]+)+'
    r'|[+-]\d+(?:\.\d+)?%?'
    r'|\d+(?:[./]\d+)+%?'
    r'|\d+%'
    r')',
  );

  List<String> _tokenizeAndTranslate(
    String input, {
    required _VpTrieNode? glossaryRoot,
    required bool allowLuatNhan,
  }) {
    final tokens = <String>[];
    var i = 0;
    while (i < input.length) {
      final ch = input[i];

      if (ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r') {
        i++;
        continue;
      }

      // 0) Giữ nguyên token kỹ thuật/Hệ thống/URL/số thập phân/tỷ lệ (`Lv.15`, `+2.5%`, `+5000`, `100%`, `1/2`, `A-09`, `www.example.test`).
      final structMatch = _structuredTokenRegex.matchAsPrefix(input, i);
      if (structMatch != null) {
        tokens.add(structMatch.group(0)!);
        i = structMatch.end;
        continue;
      }

      // Giữ nguyên cụm Latin/số/tiếng Việt đã chuyển sẵn (vd "Chương 12", "EXP", "SSS", "CPU").
      if (_isAsciiWordOrVietnameseLetter(input.codeUnitAt(i))) {
        var j = i + 1;
        while (j < input.length &&
            _isAsciiWordOrVietnameseLetter(input.codeUnitAt(j))) {
          j++;
        }
        tokens.add(input.substring(i, j));
        i = j;
        continue;
      }

      // Giữ nguyên từ tiếng Hàn (Hangul) liền mạch nếu xuất hiện xen kẽ.
      if (_isHangulCodeUnit(input.codeUnitAt(i))) {
        var j = i + 1;
        while (j < input.length && _isHangulCodeUnit(input.codeUnitAt(j))) {
          j++;
        }
        tokens.add(input.substring(i, j));
        i = j;
        continue;
      }

      // 1) Khớp dài nhất từ Glossary riêng của truyện (ưu tiên cao nhất).
      final gMatch =
          glossaryRoot != null ? _longestMatch(glossaryRoot, input, i) : null;
      // 2) Khớp dài nhất từ Names.txt.
      final nMatch = _longestMatch(_namesRoot, input, i);
      // 3) Khớp dài nhất từ Trie tổng (VietPhrase / HanViet / Names).
      final dMatch = _longestMatch(_root, input, i);
      // 4) Khớp Luật Nhân `{0}/{1}` (chỉ chạy ở tầng ngoài để tránh đệ quy sâu).
      final lMatch = allowLuatNhan
          ? _matchLuatNhan(input, i, glossaryRoot: glossaryRoot)
          : null;

      ({int length, String value})? best;
      if (gMatch != null &&
          (dMatch == null || gMatch.length >= dMatch.length) &&
          (lMatch == null || gMatch.length >= lMatch.length)) {
        best = gMatch;
      } else if (nMatch != null &&
          (dMatch == null || nMatch.length >= dMatch.length) &&
          (lMatch == null || nMatch.length >= lMatch.length)) {
        best = nMatch;
      } else if (lMatch != null &&
          (dMatch == null || lMatch.length >= dMatch.length)) {
        best = lMatch;
      } else {
        best = dMatch ?? gMatch ?? nMatch;
      }

      if (best != null) {
        tokens.add(best.value);
        i += best.length;
        continue;
      }

      // Giữ dấu `...` nguyên khối thay vì tách thành 3 dấu chấm rời.
      if (input.startsWith('...', i)) {
        tokens.add('...');
        i += 3;
        continue;
      }

      final mappedPunct = _punctMap[ch];
      if (mappedPunct != null) {
        tokens.add(mappedPunct);
      } else {
        tokens.add(ch);
      }
      i++;
    }
    return tokens;
  }

  ({int length, String value})? _matchLuatNhan(
    String input,
    int start, {
    required _VpTrieNode? glossaryRoot,
  }) {
    final unit = input.codeUnitAt(start);
    final anchored = _anchoredLuatNhan[unit];
    if (anchored != null) {
      for (final rule in anchored) {
        final res = _tryApplyRule(
          rule,
          input,
          start,
          glossaryRoot: glossaryRoot,
        );
        if (res != null) return res;
      }
    }

    if (_leadingWildcardLuatNhan.isNotEmpty && _isCjkCodeUnit(unit)) {
      for (final rule in _leadingWildcardLuatNhan) {
        final res = _tryApplyRule(
          rule,
          input,
          start,
          glossaryRoot: glossaryRoot,
        );
        if (res != null) return res;
      }
    }
    return null;
  }

  ({int length, String value})? _tryApplyRule(
    LuatNhanRule rule,
    String input,
    int start, {
    required _VpTrieNode? glossaryRoot,
  }) {
    var cursor = start;
    final firstLit = rule.literalParts.first;
    if (firstLit.isNotEmpty) {
      if (!input.startsWith(firstLit, cursor)) return null;
      cursor += firstLit.length;
    }

    final captured = <int, String>{};
    for (var s = 0; s < rule.slotIndices.length; s++) {
      final slotId = rule.slotIndices[s];
      final nextLit = rule.literalParts[s + 1];

      if (nextLit.isEmpty) {
        // Biến nằm cuối mẫu (vd `越{0}越{1}`): chỉ lấy đúng 1 cụm từ khớp Trie dài nhất
        // (hoặc tối đa 1 ký tự nếu không có trong Trie) để tránh nuốt phần sau của câu.
        final end = _scanTrailingSlotEnd(
          input,
          cursor,
          glossaryRoot: glossaryRoot,
        );
        if (end <= cursor) return null;
        captured[slotId] = input.substring(cursor, end);
        cursor = end;
      } else {
        final maxLimit = (cursor + LuatNhanRule.maxSlotChars)
            .clamp(cursor, input.length);
        var foundAt = -1;
        for (var probe = cursor + 1; probe <= maxLimit; probe++) {
          if (_isSlotBoundaryChar(input[probe - 1])) break;
          if (input.startsWith(nextLit, probe)) {
            foundAt = probe;
            break;
          }
        }
        if (foundAt < 0) return null;
        final rawCapture = input.substring(cursor, foundAt);
        if (rawCapture.trim().isEmpty) return null;
        captured[slotId] = rawCapture;
        cursor = foundAt + nextLit.length;
      }
    }

    var rendered = rule.replacement;
    for (final entry in captured.entries) {
      final innerTokens = _tokenizeAndTranslate(
        entry.value,
        glossaryRoot: glossaryRoot,
        allowLuatNhan: false,
      );
      final innerText = _polishConvertedText(
        innerTokens,
        capitalize: false,
      );
      rendered = rendered.replaceAll('{${entry.key}}', innerText);
    }
    return (length: cursor - start, value: rendered.trim());
  }

  int _scanTrailingSlotEnd(
    String input,
    int start, {
    required _VpTrieNode? glossaryRoot,
  }) {
    if (start >= input.length || _isSlotBoundaryChar(input[start])) {
      return start;
    }
    final g =
        glossaryRoot != null ? _longestMatch(glossaryRoot, input, start) : null;
    final d = _longestMatch(_root, input, start);
    var bestLen = 1;
    if (g != null && g.length > bestLen) bestLen = g.length;
    if (d != null && d.length > bestLen) bestLen = d.length;
    final limit = (start + bestLen).clamp(start, input.length);
    var end = start;
    while (end < limit && !_isSlotBoundaryChar(input[end])) {
      end++;
    }
    return end;
  }

  static bool _isSlotBoundaryChar(String ch) => const {
        '，',
        '。',
        '！',
        '？',
        '；',
        '：',
        '、',
        '“',
        '”',
        '‘',
        '’',
        '（',
        '）',
        '【',
        '】',
        '《',
        '》',
        ',',
        '.',
        '!',
        '?',
        ';',
        ':',
        '"',
        "'",
        '(',
        ')',
        '[',
        ']',
        '\n',
        '\r',
      }.contains(ch);

  static bool _isAsciiWordOrVietnameseLetter(int unit) {
    if ((unit >= 0x30 && unit <= 0x39) ||
        (unit >= 0x41 && unit <= 0x5A) ||
        (unit >= 0x61 && unit <= 0x7A)) {
      return true;
    }
    // Ký tự Latin mở rộng tiếng Việt (À..ỹ, Đ/đ).
    return (unit >= 0x00C0 && unit <= 0x024F) ||
        (unit >= 0x1E00 && unit <= 0x1EFF);
  }

  static final RegExp _invisibleCharsRegex =
      RegExp(r'[\u200B\u200C\u200D\u2060\uFEFF\u00AD]');

  static final RegExp _nbspBetweenCjkRegex = RegExp(
    r'(?<=[\u4E00-\u9FFF\u3400-\u4DBF])\u00A0+(?=[\u4E00-\u9FFF\u3400-\u4DBF])',
  );

  /// Loại bỏ toàn bộ ký tự ẩn chống cào (`BOM/ZWSP/ZWNJ/ZWJ/WJ/SHY`) & chuẩn hóa `U+3000`/`U+00A0`.
  static String _stripInvisibleAndNormalizeSpaces(String input) {
    return input
        .replaceAll(_invisibleCharsRegex, '')
        .replaceAll(_nbspBetweenCjkRegex, '')
        .replaceAll('\u3000', ' ')
        .replaceAll('\u00A0', ' ')
        .replaceAll(RegExp(r'[ \t]{2,}'), ' ')
        .trim();
  }

  /// Tầng 0: Quy đổi Phồn thể -> Giản thể, chuẩn hóa dấu câu đặc biệt & tiêu đề `第...章/回/卷/节`.
  static String _preprocessRawInput(String input) {
    var cleaned = convertTraditionalToSimplified(input)
        .replaceAll('……', '...')
        .replaceAll('…', '...')
        .replaceAll(RegExp(r'—{2,}'), '—');

    cleaned = cleaned.replaceAllMapped(_chapterHeaderRegex, (m) {
      final rawNum = m.group(1)!;
      final unit = m.group(2)!;
      final number = parseChineseNumber(rawNum);
      if (number == null) return m.group(0)!;
      final label = switch (unit) {
        '章' => 'Chương',
        '回' => 'Hồi',
        '卷' => 'Quyển',
        '节' => 'Tiết',
        _ => 'Chương',
      };
      return '$label $number ';
    });

    return cleaned;
  }

  static final RegExp _chapterHeaderRegex = RegExp(
    r'第\s*([0-9零〇一二两三四五六七八九十百千万]+)\s*([章回卷节])',
  );

  /// Chuyển số Hán đơn giản (`0..99999`) hoặc số Ả Rập (kể cả `005` -> `5`) sang `int`.
  static int? parseChineseNumber(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final arabic = int.tryParse(trimmed);
    if (arabic != null) return arabic;

    const digits = <String, int>{
      '零': 0,
      '〇': 0,
      '一': 1,
      '二': 2,
      '两': 2,
      '三': 3,
      '四': 4,
      '五': 5,
      '六': 6,
      '七': 7,
      '八': 8,
      '九': 9,
    };
    const units = <String, int>{
      '十': 10,
      '百': 100,
      '千': 1000,
      '万': 10000,
    };

    // Dạng đọc từng chữ số liên tiếp (vd `二零二六` -> `2026`).
    var allDigits = true;
    for (var i = 0; i < trimmed.length; i++) {
      if (!digits.containsKey(trimmed[i])) {
        allDigits = false;
        break;
      }
    }
    if (allDigits) {
      var val = 0;
      for (var i = 0; i < trimmed.length; i++) {
        val = val * 10 + digits[trimmed[i]]!;
      }
      return val;
    }

    var total = 0;
    var section = 0;
    var number = 0;
    for (var i = 0; i < trimmed.length; i++) {
      final ch = trimmed[i];
      if (digits.containsKey(ch)) {
        number = digits[ch]!;
      } else if (units.containsKey(ch)) {
        final unit = units[ch]!;
        if (unit == 10000) {
          section = (section + number) * unit;
          total += section;
          section = 0;
          number = 0;
        } else {
          if (number == 0 && unit == 10) {
            number = 1;
          }
          section += number * unit;
          number = 0;
        }
      } else {
        return null;
      }
    }
    return total + section + number;
  }

  static ({int length, String value})? _longestMatch(
    _VpTrieNode root,
    String text,
    int start,
  ) {
    var node = root;
    String? bestVal;
    var bestLen = 0;

    for (var idx = start; idx < text.length; idx++) {
      final next = node.children[text.codeUnitAt(idx)];
      if (next == null) break;
      node = next;
      if (node.value != null) {
        bestVal = node.value;
        bestLen = idx - start + 1;
      }
    }
    if (bestVal == null) return null;
    return (length: bestLen, value: bestVal);
  }

  static const Map<String, String> _punctMap = {
    '，': ',',
    '。': '.',
    '！': '!',
    '？': '?',
    '：': ':',
    '；': ';',
    '、': ',',
    '“': '"',
    '”': '"',
    '‘': "'",
    '’': "'",
    '（': '(',
    '）': ')',
    '【': '[',
    '】': ']',
    '《': '«',
    '》': '»',
    '—': '—',
    '…': '...',
  };

  static const Set<String> _noSpaceBefore = {
    ',',
    '.',
    '!',
    '?',
    ':',
    ';',
    ')',
    ']',
    '»',
    '...',
  };

  static const Set<String> _noSpaceAfter = {
    '(',
    '[',
    '«',
  };

  static final RegExp _letterRegex = RegExp(r'\p{L}', unicode: true);

  static String _polishConvertedText(
    List<String> tokens, {
    bool capitalize = true,
  }) {
    final buf = StringBuffer();
    var lastChar = '';
    var prevWasOpenQuote = false;
    var openQuoteCount = 0;

    for (final raw in tokens) {
      final tok = raw.trim();
      if (tok.isEmpty) continue;

      if (tok == '"') {
        final isOpening = openQuoteCount.isEven;
        openQuoteCount++;
        if (isOpening) {
          if (lastChar.isNotEmpty &&
              lastChar != ' ' &&
              !_noSpaceAfter.contains(lastChar)) {
            buf.write(' ');
          }
          buf.write('"');
          lastChar = '"';
          prevWasOpenQuote = true;
        } else {
          buf.write('"');
          lastChar = '"';
          prevWasOpenQuote = false;
        }
        continue;
      }

      if (_noSpaceBefore.contains(tok)) {
        buf.write(tok);
        lastChar = tok[tok.length - 1];
        prevWasOpenQuote = false;
        continue;
      }

      if (lastChar.isNotEmpty && !prevWasOpenQuote) {
        if (lastChar != ' ' && !_noSpaceAfter.contains(lastChar)) {
          buf.write(' ');
        }
      }
      buf.write(tok);
      lastChar = tok[tok.length - 1];
      prevWasOpenQuote = false;
    }

    var text = buf
        .toString()
        .replaceAll(RegExp(r'[ \t]{2,}'), ' ')
        .replaceAllMapped(RegExp(r'\s+([,.;:!?])'), (m) => m.group(1)!)
        .trim();

    if (capitalize && text.isNotEmpty) {
      text = _capitalizeSentences(text);
    }
    return text;
  }

  /// Tầng 3: Bộ lọc đảo ngữ & làm mượt câu Trung -> Việt (rule-based, 0 phí API).
  static String _applyVietnameseGrammarFilters(
    String input, {
    required int styleLevel,
  }) {
    if (input.isEmpty) return input;
    var text = input;

    // 1) Đảo cụm sở hữu kiểu Trung: "<đại từ> của <danh từ 1..3 từ>" -> "<danh từ> của <đại từ>".
    text = text.replaceAllMapped(_pronounPossessiveRegex, (m) {
      final pronoun = m.group(1)!;
      final nounPhrase = m.group(2)!.trim();
      final startsUpper =
          pronoun.isNotEmpty && pronoun[0] == pronoun[0].toUpperCase();
      final lowerPronoun = pronoun.toLowerCase();
      final renderedNoun = startsUpper
          ? '${nounPhrase[0].toUpperCase()}${nounPhrase.substring(1)}'
          : nounPhrase;
      return '$renderedNoun của $lowerPronoun';
    });

    // 2) Lược "rồi" / "của" lặp thừa cạnh dấu câu hoặc lặp đôi (dùng ranh giới Unicode tiếng Việt).
    text = text
        .replaceAll(
          RegExp(
            r'(?<![\p{L}\p{N}_])rồi\s+rồi(?![\p{L}\p{N}_])',
            unicode: true,
            caseSensitive: false,
          ),
          'rồi',
        )
        .replaceAll(
          RegExp(
            r'(?<![\p{L}\p{N}_])của\s+của(?![\p{L}\p{N}_])',
            unicode: true,
            caseSensitive: false,
          ),
          'của',
        )
        .replaceAll(RegExp(r'[ \t]{2,}'), ' ')
        .replaceAllMapped(RegExp(r'\s+([,.;:!?])'), (m) => m.group(1)!)
        .trim();

    // 3) Điều chỉnh văn phong & xưng hô theo `styleLevel`:
    // - Mức 1 (Thuần Việt / Đô thị): chuyển đại từ cổ trang sang xưng hô hiện đại tự nhiên.
    // - Mức 2 (Cân bằng, mặc định): giữ chất Tiên hiệp/Huyền huyễn chuẩn (`hắn/nàng/ta/ngươi`).
    // - Mức 3 (Đậm Hán-Việt): giữ tối đa sắc thái cổ phong.
    if (styleLevel == 1) {
      text = _applyModernVietnameseStyle(text);
    }

    return _capitalizeSentences(text);
  }

  static String _applyModernVietnameseStyle(String input) {
    String replaceWord(String src, String pattern, String lowerRep, String upperRep) {
      return src.replaceAllMapped(
        RegExp(
          '(?<![\\p{L}\\p{N}_])$pattern(?![\\p{L}\\p{N}_])',
          unicode: true,
          caseSensitive: false,
        ),
        (m) {
          final raw = m.group(0)!;
          final isUpper = raw.isNotEmpty && raw[0] == raw[0].toUpperCase();
          return isUpper ? upperRep : lowerRep;
        },
      );
    }

    var text = input;
    text = text.replaceAllMapped(
      RegExp(
        r'(?<![\p{L}\p{N}_])chi lực\s+',
        unicode: true,
        caseSensitive: false,
      ),
      (m) => m.group(0)![0] == 'C' ? 'Sức mạnh ' : 'sức mạnh ',
    );
    text = replaceWord(text, 'tại hạ', 'tôi', 'Tôi');
    text = replaceWord(text, 'chúng ta', 'chúng tôi', 'Chúng tôi');
    text = replaceWord(text, 'các ngươi', 'các bạn', 'Các bạn');
    text = replaceWord(text, 'bọn hắn', 'bọn họ', 'Bọn họ');
    text = replaceWord(text, 'các nàng', 'các cô ấy', 'Các cô ấy');
    text = replaceWord(text, 'hắn', 'anh ấy', 'Anh ấy');
    text = replaceWord(text, 'nàng', 'cô ấy', 'Cô ấy');
    text = replaceWord(text, 'ngươi', 'cậu', 'Cậu');
    text = replaceWord(text, 'ta', 'tôi', 'Tôi');
    return text;
  }

  static final RegExp _pronounPossessiveRegex = RegExp(
    r'(?<![\p{L}\p{N}_])(Hắn|hắn|Nàng|nàng|Ta|ta|Ngươi|ngươi|Nó|nó)\s+của\s+([\p{L}\p{N}]+(?:\s+[\p{L}\p{N}]+){0,2})(?=\s*(?:[,.;:!?"\)]|$)|\s+(?:là|ở|đến|đi|có|không|đang|đã|bị|lại|liền|vừa|rất|cũng|mà|nên|rồi)(?![\p{L}\p{N}_]))',
    unicode: true,
  );

  static String _capitalizeSentences(String input) {
    final chars = input.split('');
    var capNext = true;
    var quoteOpen = false;
    for (var i = 0; i < chars.length; i++) {
      final ch = chars[i];
      if (ch == '"') {
        quoteOpen = !quoteOpen;
        if (quoteOpen) capNext = true;
        continue;
      }
      if (capNext && _letterRegex.hasMatch(ch)) {
        chars[i] = ch.toUpperCase();
        capNext = false;
      } else if (ch == '!' || ch == '?') {
        capNext = true;
      } else if (ch == '.') {
        // Chỉ viết hoa chữ sau dấu `.` khi là kết thúc câu (theo sau là khoảng trắng hoặc hết chuỗi),
        // tránh viết hoa nhầm trong `Lv.15`, `+2.5%`, `www.example.test`.
        final next = i + 1 < chars.length ? chars[i + 1] : '';
        if (next == '' || next == ' ' || next == '"') {
          capNext = true;
        }
      } else if (ch != ' ' && ch != "'" && ch != '(' && ch != '[') {
        capNext = false;
      }
    }
    return chars.join();
  }

  /// Bảng quy đổi Phồn thể -> Giản thể cốt lõi cho tiểu thuyết mạng Trung (GPL-3.0).
  static const Map<String, String> _tradToSimpMap = {
    '運': '运', '轉': '转', '體': '体', '內': '内', '靈': '灵', '氣': '气',
    '間': '间', '長': '长', '劍': '剑', '這': '这', '絕': '绝', '對': '对',
    '輸': '输', '給': '给', '敵': '敌', '說': '说', '話': '话', '師': '师',
    '門': '门', '經': '经', '過': '过', '來': '来', '後': '后', '見': '见',
    '開': '开', '關': '关', '點': '点', '頭': '头', '發': '发', '現': '现',
    '實': '实', '際': '际', '時': '时', '機': '机', '無': '无', '為': '为',
    '與': '与', '從': '从', '進': '进', '還': '还', '將': '将', '應': '应',
    '該': '该', '讓': '让', '裡': '里', '邊': '边', '動': '动', '戰': '战',
    '鬥': '斗', '殺': '杀', '傷': '伤', '滅': '灭', '飛': '飞', '龍': '龙',
    '鳳': '凤', '萬': '万', '億': '亿', '兩': '两', '個': '个', '們': '们',
    '麼': '么', '樣': '样', '種': '种', '極': '极', '強': '强', '護': '护',
    '陣': '阵', '藥': '药', '寶': '宝', '識': '识', '煉': '炼', '練': '练',
    '築': '筑', '嬰': '婴', '聖': '圣', '電': '电', '風': '风', '雲': '云',
    '書': '书', '畫': '画', '聲': '声', '聽': '听', '響': '响', '驚': '惊',
    '懼': '惧', '淚': '泪', '臉': '脸', '脈': '脉', '術': '术', '訣': '诀',
    '頁': '页', '題': '题', '號': '号', '網': '网', '讀': '读', '請': '请',
    '記': '记', '擊': '击', '繼': '继', '續': '续', '廣': '广', '彈': '弹',
    '盜': '盗', '節': '节', '載': '载', '薦': '荐', '閱': '阅', '覺': '觉',
    '變': '变', '處': '处', '當': '当', '學': '学', '國': '国', '會': '会',
    '問': '问', '難': '难', '離': '离', '雜': '杂', '傳': '传', '結': '结',
    '獨': '独', '獸': '兽', '雙': '双', '緩': '缓', '閉': '闭', '輕': '轻',
    '嘆': '叹', '語': '语', '殘': '残', '層': '层', '巔': '巅', '圓': '圆',
    '滿': '满', '廢': '废', '囂': '嚣', '張': '张', '閃': '闪', '絲': '丝',
    '勢': '势', '壓': '压', '隱': '隐', '務': '务', '獲': '获', '驗': '验',
    '幣': '币', '復': '复', '鎖': '锁', '級': '级', '賦': '赋', '卻': '却',
    '涼': '凉', '計': '计', '賠': '赔', '眾': '众', '覷': '觑', '緊': '紧',
    '賜': '赐', '舊': '旧', '瘋': '疯', '遙': '遥', '憑': '凭', '錯': '错',
    '補': '补', '試': '试', '親': '亲', '詭': '诡', '異': '异', '數': '数',
    '纏': '缠', '繞': '绕', '湧': '涌', '濃': '浓', '鮮': '鲜', '紅': '红',
    '揮': '挥', '徹': '彻', '靜': '静', '遠': '远', '蹤': '踪',
  };

  /// Bộ Luật Nhân khởi đầu (~36 mẫu ngữ pháp Trung -> Việt phổ biến, tự biên soạn GPL-3.0).
  static const Map<String, String> _starterLuatNhan = {
    '虽然{0}但是': 'tuy rằng {0} nhưng',
    '不仅{0}而且': 'không chỉ {0} mà còn',
    '连{0}也': 'ngay cả {0} cũng',
    '一边{0}一边': 'vừa {0} vừa',
    '把{0}丢进': 'ném {0} vào',
    '被{0}打飞': 'bị {0} đánh bay',
    '最{0}的': '{0} nhất',
    '越{0}越{1}': 'càng {0} càng {1}',
    '不{0}不{1}': 'không {0} không {1}',
    '一{0}一{1}': 'một {0} một {1}',
    '把{0}给': 'đem {0}',
    '被{0}击中': 'bị {0} đánh trúng',
    '比{0}更': 'còn hơn {0}',
    '比{0}还要': 'còn hơn {0}',
    '比{0}还': 'còn hơn {0}',
    '在了{0}之上': 'trên {0}',
    '在了{0}上': 'trên {0}',
    '在了{0}之中': 'trong {0}',
    '在了{0}中': 'trong {0}',
    '在了{0}之下': 'dưới {0}',
    '在了{0}下': 'dưới {0}',
    '在{0}之中': 'trong {0}',
    '在{0}中': 'trong {0}',
    '在{0}之上': 'trên {0}',
    '在{0}上': 'trên {0}',
    '在{0}之下': 'dưới {0}',
    '在{0}下': 'dưới {0}',
    '从{0}中': 'từ trong {0}',
    '向{0}走去': 'đi về phía {0}',
    '朝{0}看去': 'nhìn về phía {0}',
    '对{0}说道': 'nói với {0}',
    '对{0}说': 'nói với {0}',
    '将{0}斩杀': 'chém giết {0}',
    '{0}之力': 'chi lực {0}',
    '{0}之道': 'chi đạo {0}',
    '{0}之剑': 'chi kiếm {0}',
    '{0}之境': 'cảnh giới {0}',
  };

  /// Bộ từ vựng khởi đầu tích hợp sẵn (tự biên soạn sạch bản quyền)
  /// giúp người dùng đọc ngay chế độ bộ lọc offline trước khi nạp từ điển đầy đủ.
  static const Map<String, String> _starterVietPhrase = {
    // Tiêu đề đặc biệt & lượng từ (tránh bẫy `把` = đem khi đi sau số/chỉ định từ)
    '番外': 'Ngoại truyện',
    '序章': 'Mở đầu',
    '楔子': 'Tiết tử',
    '大结局': 'Đại kết cục',
    '那把': 'thanh kia',
    '这把': 'thanh này',
    '一把': 'một thanh',
    '两把': 'hai thanh',
    '几把': 'vài thanh',
    // Cảnh giới & tu luyện
    '筑基期': 'Trúc Cơ kỳ',
    '筑基初期': 'Trúc Cơ sơ kỳ',
    '筑基中期': 'Trúc Cơ trung kỳ',
    '筑基后期': 'Trúc Cơ hậu kỳ',
    '筑基巅峰': 'Trúc Cơ đỉnh phong',
    '筑基期巅峰': 'Trúc Cơ kỳ đỉnh phong',
    '练气期': 'Luyện Khí kỳ',
    '金丹期': 'Kim Đan kỳ',
    '金丹期大圆满': 'Kim Đan kỳ đại viên mãn',
    '元婴期': 'Nguyên Anh kỳ',
    '化神期': 'Hóa Thần kỳ',
    '渡劫期': 'Độ Kiếp kỳ',
    '灵力': 'linh lực',
    '灵气': 'linh khí',
    '神识': 'thần thức',
    '修仙': 'tu tiên',
    '修炼': 'tu luyện',
    '修为': 'tu vi',
    '修士': 'tu sĩ',
    '强者': 'cường giả',
    '强大': 'cường đại',
    '实力': 'thực lực',
    '境界': 'cảnh giới',
    '突破': 'đột phá',
    '宗门': 'tông môn',
    '宗门大比': 'tông môn đại tỷ',
    '长老': 'trưởng lão',
    '弟子': 'đệ tử',
    '师尊': 'sư tôn',
    '师父': 'sư phụ',
    '师兄': 'sư huynh',
    '师姐': 'sư tỷ',
    '师弟': 'sư đệ',
    '师妹': 'sư muội',
    '道友': 'đạo hữu',
    '前辈': 'tiền bối',
    '晚辈': 'vãn bối',
    '本座': 'bản tọa',
    '在下': 'tại hạ',
    '丹田': 'đan điền',
    '丹药': 'đan dược',
    '法宝': 'pháp bảo',
    '功法': 'công pháp',
    '阵法': 'trận pháp',
    '剑气': 'kiếm khí',
    '剑意': 'kiếm ý',
    '长剑': 'trường kiếm',
    '飞剑': 'phi kiếm',
    '秘境': 'bí cảnh',
    '妖兽': 'yêu thú',
    '天地': 'thiên địa',
    '世界': 'thế giới',
    '大殿': 'đại điện',
    '山峰': 'sơn phong',
    '目光': 'ánh mắt',
    '眼神': 'ánh mắt',
    '双眼': 'hai mắt',
    '脸色': 'sắc mặt',
    '面色': 'sắc mặt',
    '声音': 'âm thanh',
    '气息': 'khí tức',
    '身影': 'thân ảnh',
    '背影': 'bóng lưng',
    '速度': 'tốc độ',
    '力量': 'sức mạnh',
    '瞬间': 'trong nháy mắt',
    '忽然': 'đột nhiên',
    '突然': 'đột nhiên',
    '竟然': 'lại có thể',
    '居然': 'không ngờ',
    '似乎': 'dường như',
    '仿佛': 'phảng phất',
    '不过': 'bất quá',
    '但是': 'nhưng mà',
    '然而': 'tuy nhiên',
    '因为': 'bởi vì',
    '所以': 'cho nên',
    '如果': 'nếu như',
    '虽然': 'mặc dù',
    '不仅': 'không chỉ',
    '而且': 'mà còn',
    '一边': 'vừa',
    '已经': 'đã',
    '正在': 'đang',
    '没有': 'không có',
    '不是': 'không phải',
    '怎么': 'làm sao',
    '什么': 'cái gì',
    '知道': 'biết',
    '明白': 'hiểu rõ',
    '发现': 'phát hiện',
    '看见': 'nhìn thấy',
    '听到': 'nghe thấy',
    '感觉': 'cảm giác',
    '闭上': 'nhắm lại',
    '打飞': 'đánh bay',
    '出去': 'ra ngoài',
    '起来': 'lên',
    '下去': 'xuống',
    '面前': 'trước mặt',
    '眼前': 'trước mắt',
    '体内': 'trong cơ thể',
    '敌人': 'kẻ địch',
    '绝对': 'tuyệt đối',
    '不能': 'không thể',
    '说道': 'nói',
    '问道': 'hỏi',
    '答道': 'đáp',
    '冷笑': 'cười lạnh',
    '冷笑一声': 'cười lạnh một tiếng',
    '微微': 'khẽ',
    '缓缓': 'chậm rãi',
    '迅速': 'nhanh chóng',
    '立刻': 'lập tức',
    '冷哼一声': 'hừ lạnh một tiếng',
    '面色不变': 'sắc mặt không đổi',
    '话音未落': 'lời còn chưa dứt',
    '拱手道': 'chắp tay nói',
    '笑道': 'cười nói',
    '沉声道': 'trầm giọng nói',
    '点点头': 'gật gật đầu',
    '轻轻摇头': 'khẽ lắc đầu',
    '区区': 'khu khu',
    '运转': 'vận chuyển',
    '出手': 'ra tay',
    '战斗': 'chiến đấu',
    '攻击': 'tấn công',
    '防御': 'phòng ngự',
    '危险': 'nguy hiểm',
    '安全': 'an toàn',
    '现在': 'bây giờ',
    '刚才': 'vừa rồi',
    '此时': 'lúc này',
    '这时': 'lúc này',
    '众人': 'mọi người',
    '自己': 'chính mình',
    '我们': 'chúng ta',
    '你们': 'các ngươi',
    '他们': 'bọn hắn',
    '她们': 'các nàng',
  };

  static const Map<String, String> _starterHanViet = {
    '他': 'hắn',
    '她': 'nàng',
    '它': 'nó',
    '我': 'ta',
    '你': 'ngươi',
    '的': 'của',
    '了': 'rồi',
    '在': 'ở',
    '是': 'là',
    '不': 'không',
    '有': 'có',
    '无': 'vô',
    '一': 'một',
    '二': 'hai',
    '三': 'ba',
    '十': 'mười',
    '百': 'trăm',
    '千': 'ngàn',
    '万': 'vạn',
    '人': 'người',
    '心': 'tâm',
    '手': 'tay',
    '眼': 'mắt',
    '头': 'đầu',
    '身': 'thân',
    '血': 'máu',
    '火': 'hỏa',
    '水': 'thủy',
    '雷': 'lôi',
    '冰': 'băng',
    '光': 'quang',
    '暗': 'ám',
    '天': 'thiên',
    '地': 'địa',
    '神': 'thần',
    '魔': 'ma',
    '仙': 'tiên',
    '鬼': 'quỷ',
    '龙': 'long',
    '凤': 'phượng',
    '王': 'vương',
    '帝': 'đế',
    '圣': 'thánh',
    '大': 'đại',
    '小': 'tiểu',
    '多': 'nhiều',
    '少': 'ít',
    '高': 'cao',
    '低': 'thấp',
    '快': 'nhanh',
    '慢': 'chậm',
    '强': 'mạnh',
    '弱': 'yếu',
    '好': 'tốt',
    '坏': 'xấu',
    '新': 'mới',
    '老': 'lão',
    '中': 'trong',
    '上': 'trên',
    '下': 'dưới',
    '前': 'trước',
    '后': 'sau',
    '内': 'nội',
    '外': 'ngoại',
    '来': 'đến',
    '去': 'đi',
    '出': 'ra',
    '入': 'vào',
    '看': 'nhìn',
    '听': 'nghe',
    '说': 'nói',
    '笑': 'cười',
    '哭': 'khóc',
    '杀': 'giết',
    '打': 'đánh',
    '走': 'đi',
    '跑': 'chạy',
    '飞': 'bay',
    '站': 'đứng',
    '坐': 'ngồi',
    '道': 'đạo',
    '剑': 'kiếm',
    '刀': 'đao',
    '枪': 'thương',
    '风': 'phong',
    '山': 'sơn',
    '林': 'lâm',
    '海': 'hải',
    '城': 'thành',
    '夜': 'đêm',
    '日': 'ngày',
    '月': 'nguyệt',
    '星': 'tinh',
    '云': 'vân',
    '雨': 'mưa',
    '雪': 'tuyết',
    '花': 'hoa',
    '木': 'mộc',
    '金': 'kim',
    '石': 'thạch',
    '玉': 'ngọc',
    '书': 'thư',
    '门': 'môn',
    '家': 'gia',
    '族': 'tộc',
    '国': 'quốc',
    '也': 'cũng',
    '就': 'liền',
    '却': 'lại',
    '还': 'vẫn',
    '很': 'rất',
    '最': 'nhất',
    '更': 'càng',
    '只': 'chỉ',
    '都': 'đều',
    '和': 'và',
    '与': 'cùng',
    '从': 'từ',
    '向': 'hướng',
    '把': 'đem',
    '被': 'bị',
  };
}

/// Engine dịch bằng bộ lọc offline hoàn toàn miễn phí (0 API Key, 0 kết nối mạng).
/// Cắm trực tiếp vào interface trừu tượng [TranslationEngine] mà không cần refactor pipeline.
class VietPhraseEngine implements TranslationEngine {
  VietPhraseEngine({VietPhraseDictionary? dictionary})
      : dictionary = dictionary ?? VietPhraseDictionary();

  final VietPhraseDictionary dictionary;

  @override
  String get engineId => 'vietphrase:offline';

  @override
  bool get requiresApiKey => false;

  @override
  Future<TranslationResult> translate(TranslationRequest request) async {
    final translatedTitle = dictionary.translateText(
      request.rawTitle,
      glossaryOverlay: request.glossary,
      styleLevel: request.styleLevel,
    );
    final translatedParagraphs = <String>[];
    for (final p in request.paragraphs) {
      if (VietPhraseDictionary.isWebNoiseLine(p)) {
        // Giữ ánh xạ số đoạn 1-1 an toàn cho Reader/Retranslate: chỉ lọc khi là dòng rác ròng,
        // nếu kết quả lọc rỗng vẫn tránh làm sai độ dài danh sách đoạn.
        translatedParagraphs.add('');
        continue;
      }
      translatedParagraphs.add(
        dictionary.translateText(
          p,
          glossaryOverlay: request.glossary,
          styleLevel: request.styleLevel,
        ),
      );
    }

    return TranslationResult(
      translatedTitle:
          translatedTitle.isNotEmpty ? translatedTitle : request.rawTitle,
      paragraphs: translatedParagraphs,
      newTerms: const [],
      summary: '',
      model: 'vietphrase-offline',
      tokensIn: 0,
      tokensOut: 0,
      finishReason: 'stop',
    );
  }

  @override
  Stream<String> translateStream(TranslationRequest request) async* {
    final res = await translate(request);
    yield 'TITLE: ${res.translatedTitle}\n';
    for (var i = 0; i < res.paragraphs.length; i++) {
      yield '[${i + 1}] ${res.paragraphs[i]}\n';
    }
  }
}
