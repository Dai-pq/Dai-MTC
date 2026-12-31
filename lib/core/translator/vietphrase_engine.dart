import '../ai/translation_engine.dart';

class _VpTrieNode {
  final Map<int, _VpTrieNode> children = <int, _VpTrieNode>{};
  String? value;
}

/// Bộ từ điển VietPhrase nhiều tầng dùng cấu trúc Trie khớp dài nhất (Longest-Match-First, `O(L)`).
/// Thứ tự ưu tiên: Glossary của truyện > Names.txt > VietPhrase.txt > ChinesePhienAmWords.txt.
class VietPhraseDictionary {
  VietPhraseDictionary({
    Map<String, String> names = const {},
    Map<String, String> vietPhrase = const {},
    Map<String, String> hanViet = const {},
    bool includeStarterEntries = true,
  })  : _namesCount = names.length,
        _vietPhraseCount = vietPhrase.length,
        _hanVietCount = hanViet.length {
    // Nạp từ ưu tiên thấp -> cao để tầng cao hơn ghi đè tầng thấp hơn.
    if (includeStarterEntries) {
      _insertAll(_starterHanViet);
      _insertAll(_starterVietPhrase);
    }
    _insertAll(hanViet);
    _insertAll(vietPhrase);
    _insertAll(names);
  }

  final _VpTrieNode _root = _VpTrieNode();
  final int _namesCount;
  final int _vietPhraseCount;
  final int _hanVietCount;

  int get namesCount => _namesCount;
  int get vietPhraseCount => _vietPhraseCount;
  int get hanVietCount => _hanVietCount;
  int get totalUserEntries => _namesCount + _vietPhraseCount + _hanVietCount;

  void _insertAll(Map<String, String> entries) {
    for (final entry in entries.entries) {
      final key = entry.key.trim();
      final val = entry.value.trim();
      if (key.isEmpty || val.isEmpty) continue;
      _insertOne(_root, key, val);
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

  /// Dịch 1 chuỗi văn bản bằng thuật toán khớp dài nhất (Longest-Match-First),
  /// ưu tiên [glossaryOverlay] của truyện cao nhất trước khi tra Trie từ điển.
  String translateText(
    String input, {
    List<TranslationTerm> glossaryOverlay = const [],
  }) {
    if (input.trim().isEmpty) return '';

    _VpTrieNode? glossaryRoot;
    if (glossaryOverlay.isNotEmpty) {
      glossaryRoot = _VpTrieNode();
      for (final term in glossaryOverlay) {
        final src = term.src.trim();
        final vi = term.vi.trim();
        if (src.isNotEmpty && vi.isNotEmpty) {
          _insertOne(glossaryRoot, src, vi);
        }
      }
    }

    final tokens = <String>[];
    var i = 0;
    while (i < input.length) {
      // 1) Khớp dài nhất từ Glossary riêng của truyện (ưu tiên tuyệt đối).
      final gMatch = glossaryRoot != null ? _longestMatch(glossaryRoot, input, i) : null;
      // 2) Khớp dài nhất từ Trie VietPhrase/Names/HanViet.
      final dMatch = _longestMatch(_root, input, i);

      ({int length, String value})? best;
      if (gMatch != null && dMatch != null) {
        best = gMatch.length >= dMatch.length ? gMatch : dMatch;
      } else {
        best = gMatch ?? dMatch;
      }

      if (best != null) {
        tokens.add(best.value);
        i += best.length;
        continue;
      }

      final ch = input[i];
      final mappedPunct = _punctMap[ch];
      if (mappedPunct != null) {
        tokens.add(mappedPunct);
      } else {
        tokens.add(ch);
      }
      i++;
    }

    return _polishConvertedText(tokens);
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
    '—': '-',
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

  static String _polishConvertedText(List<String> tokens) {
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

    // Viết hoa chữ cái đầu đoạn và đầu câu sau dấu `.`, `!`, `?`.
    if (text.isNotEmpty) {
      text = _capitalizeSentences(text);
    }
    return text;
  }

  static String _capitalizeSentences(String input) {
    final chars = input.split('');
    var capNext = true;
    for (var i = 0; i < chars.length; i++) {
      final ch = chars[i];
      if (capNext && _letterRegex.hasMatch(ch)) {
        chars[i] = ch.toUpperCase();
        capNext = false;
      } else if (ch == '.' || ch == '!' || ch == '?') {
        capNext = true;
      } else if (ch != ' ' && ch != '"' && ch != "'" && ch != '(' && ch != '[') {
        capNext = false;
      }
    }
    return chars.join();
  }

  /// Bộ khởi đầu nhỏ tích hợp sẵn (không chứa dữ liệu bản quyền từ điển ngoài)
  /// để người dùng chạy thử ngay chế độ VietPhrase offline trước khi nạp bộ từ điển đầy đủ.
  static const Map<String, String> _starterVietPhrase = {
    '第一章': 'Chương 1',
    '第二章': 'Chương 2',
    '第三章': 'Chương 3',
    '筑基期': 'Trúc Cơ kỳ',
    '筑基初期': 'Trúc Cơ sơ kỳ',
    '练气期': 'Luyện Khí kỳ',
    '金丹期': 'Kim Đan kỳ',
    '元婴期': 'Nguyên Anh kỳ',
    '灵力': 'linh lực',
    '灵气': 'linh khí',
    '修仙': 'tu tiên',
    '修士': 'tu sĩ',
    '宗门': 'tông môn',
    '师兄': 'sư huynh',
    '师姐': 'sư tỷ',
    '师弟': 'sư đệ',
    '师妹': 'sư muội',
    '道友': 'đạo hữu',
    '本座': 'bản tọa',
    '在下': 'tại hạ',
    '丹田': 'đan điền',
    '剑气': 'kiếm khí',
    '长剑': 'trường kiếm',
    '秘境': 'bí cảnh',
    '妖兽': 'yêu thú',
    '冷哼一声': 'hừ lạnh một tiếng',
    '面色不变': 'sắc mặt không đổi',
    '话音未落': 'lời còn chưa dứt',
    '拱手道': 'chắp tay nói',
    '笑道': 'cười nói',
    '沉声道': 'trầm giọng nói',
    '点点头': 'gật gật đầu',
    '轻轻摇头': 'khẽ lắc đầu',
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
    '一': 'một',
    '人': 'người',
    '中': 'trong',
    '上': 'trên',
    '下': 'dưới',
    '来': 'đến',
    '去': 'đi',
    '说': 'nói',
    '道': 'đạo',
    '剑': 'kiếm',
    '风': 'phong',
    '山': 'sơn',
    '林': 'lâm',
    '夜': 'đêm',
    '日': 'ngày',
  };
}

/// Engine dịch VietPhrase offline hoàn toàn miễn phí (0 API Key, 0 kết nối mạng — GĐ 16.2 / v0.5).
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
    );
    final translatedParagraphs = request.paragraphs
        .map(
          (p) => dictionary.translateText(
            p,
            glossaryOverlay: request.glossary,
          ),
        )
        .toList();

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
