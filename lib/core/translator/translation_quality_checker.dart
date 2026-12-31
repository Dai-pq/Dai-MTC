/// Bộ kiểm tra toàn vẹn văn bản bản dịch tiếng Việt (Chặng A3).
/// - Phát hiện `finish_reason` bất thường (`content_filter`, `length`, `safety`, ...).
/// - Phát hiện chữ ngoại lai sót lại (CJK, Hangul, Ả Rập, Cyrillic, Kana, Thái, Devanagari, U+FFFD).
/// - Phát hiện âm tiết tiếng Việt hỏng (≥ 2 dấu thanh trong 1 từ hoặc cụm nguyên âm bất khả thi
///   như `tiaán`, `nhưết`), đồng thời KHÔNG báo nhầm tên riêng phiên âm & từ mượn không dấu
///   (`Guild`, `Boss`, `Kang Do-hyun`, `Yoon Seo-yeon`, `S-rank`, `Dungeon`, ...).
/// - Tuyệt đối KHÔNG tự xóa ký tự khỏi bản dịch.
class TextIntegrityIssue {
  const TextIntegrityIssue({
    this.foreignScriptTokens = const [],
    this.garbledVietnameseTokens = const [],
  });

  final List<String> foreignScriptTokens;
  final List<String> garbledVietnameseTokens;

  bool get hasIssue =>
      foreignScriptTokens.isNotEmpty || garbledVietnameseTokens.isNotEmpty;

  List<String> get allSampleTokens => [
        ...foreignScriptTokens,
        ...garbledVietnameseTokens,
      ];
}

class TranslationQualityChecker {
  /// Các ký tự chữ viết không thuộc bảng chữ cái Latin/Việt:
  /// CJK (Trung/Nhật/Hán tự), Hangul (Hàn), Ả Rập, Cyrillic, Do Thái, Devanagari, Thái, Kana, U+FFFD.
  static final RegExp _foreignScriptCharRegex = RegExp(
    r'[\u4E00-\u9FFF\u3400-\u4DBF\uF900-\uFAFF'
    r'\uAC00-\uD7AF\u1100-\u11FF\u3130-\u318F'
    r'\u0600-\u06FF\u0750-\u077F\u08A0-\u08FF'
    r'\u0400-\u04FF\u0590-\u05FF\u0900-\u097F'
    r'\u0E00-\u0E7F\u3040-\u30FF\uFFFD]',
  );

  static final RegExp _foreignTokenRegex = RegExp(
    r'\S*[\u4E00-\u9FFF\u3400-\u4DBF\uF900-\uFAFF'
    r'\uAC00-\uD7AF\u1100-\u11FF\u3130-\u318F'
    r'\u0600-\u06FF\u0750-\u077F\u08A0-\u08FF'
    r'\u0400-\u04FF\u0590-\u05FF\u0900-\u097F'
    r'\u0E00-\u0E7F\u3040-\u30FF\uFFFD]\S*',
  );

  /// Tách từ Latin/tiếng Việt (kể cả ký tự có dấu) để kiểm tra lỗi âm tiết.
  static final RegExp _wordRegex = RegExp(r'[\p{L}]+', unicode: true);

  /// Mọi ký tự đặc trưng của tiếng Việt có dấu (dùng để loại trừ từ mượn tiếng Anh / tên phiên âm Hàn).
  static const String _vnDiacriticChars =
      'àáảãạăằắẳẵặâầấẩẫậđèéẻẽẹêềếểễệìíỉĩịòóỏõọôồốổỗộơờớởỡợùúủũụưừứửữựỳýỷỹỵ';

  /// Ký tự mang dấu thanh (sắc, huyền, hỏi, ngã, nặng) — một âm tiết Việt chuẩn có tối đa 1 dấu thanh.
  static const String _vnToneChars =
      'áàảãạắằẳẵặấầẩẫậéèẻẽẹếềểễệíìỉĩịóòỏõọốồổỗộớờởỡợúùủũụứừửữựýỳỷỹỵ';

  /// Cụm nguyên âm bất khả thi trong chính tả tiếng Việt (chỉ kiểm tra trên từ ĐÃ có dấu tiếng Việt).
  /// Lưu ý: giữ nguyên các vần hợp lệ như `ưu` (`lưu`, `cứu`, `hữu`), `ươ` (`người`, `được`),
  /// `uyê` (`tuyết`, `huyền`), `uô` (`quốc`, `suốt`), `oa/oá/oà` (`hòa`, `khóa`).
  static final RegExp _impossibleVnClusterRegex = RegExp(
    r'(?:'
    r'[aăâ][aáàảãạăằắẳẵặâầấẩẫậ]'
    r'|[áàảãạắằẳẵặấầẩẫậ][aăâ]'
    r'|[eê][eéèẻẽẹêềếểễệ]'
    r'|[éèẻẽẹếềểễệ][eê]'
    r'|[iíìỉĩị][iíìỉĩị]'
    r'|[ôơ][oóòỏõọôồốổỗộơờớởỡợ]'
    r'|[óòỏõọốồổỗộờớởỡợ][ôơ]'
    r'|u[uúùủũụưừứửữự]'
    r'|[úùủũụ][uư]'
    r'|ư[eéèẻẽẹêềếểễệoóòỏõọôồốổỗộưừứửữự]'
    r'|[ứừửữự][eêoôư]'
    r'|ơ[aáàảãạăằắẳẵặâầấẩẫậeéèẻẽẹêềếểễệoóòỏõọôồốổỗộuúùủũụưừứửữự]'
    r')',
  );

  /// Kiểm tra `finish_reason` từ OpenAI-compatible / Gemini response.
  /// Trả về `true` khi model dừng bất thường (vd: `length`, `content_filter`, `safety`, `recitation`).
  static bool isAbnormalFinishReason(String? finishReason) {
    if (finishReason == null) return false;
    final normalized = finishReason.trim().toLowerCase();
    if (normalized.isEmpty) return false;
    return normalized != 'stop';
  }

  static bool hasForeignScript(String text) =>
      _foreignScriptCharRegex.hasMatch(text);

  /// Kiểm tra 1 đoạn văn bản đã dịch sang tiếng Việt.
  /// Không sửa đổi hay xóa ký tự nào trong [text].
  static TextIntegrityIssue inspectText(String text) {
    if (text.trim().isEmpty) return const TextIntegrityIssue();

    final foreignTokens = <String>[];
    for (final m in _foreignTokenRegex.allMatches(text)) {
      final token = m.group(0)?.trim() ?? '';
      if (token.isNotEmpty) {
        foreignTokens.add(token);
      }
    }

    final garbledVn = <String>[];
    for (final m in _wordRegex.allMatches(text)) {
      final word = m.group(0) ?? '';
      if (word.isEmpty) continue;
      // Bỏ qua token đã chứa chữ ngoại lai để tránh báo trùng.
      if (_foreignScriptCharRegex.hasMatch(word)) continue;

      final lower = word.toLowerCase();
      // Chỉ kiểm tra quy tắc âm tiết tiếng Việt khi từ thực sự có dấu tiếng Việt.
      // Nhờ đó từ mượn/tên phiên âm không dấu (Guild, Boss, Kang, Do, hyun, Dungeon...) không bị báo nhầm.
      if (!_containsAnyChar(lower, _vnDiacriticChars)) continue;

      final toneCount = _countCharsIn(lower, _vnToneChars);
      if (toneCount >= 2 || _impossibleVnClusterRegex.hasMatch(lower)) {
        garbledVn.add(word);
      }
    }

    return TextIntegrityIssue(
      foreignScriptTokens: foreignTokens,
      garbledVietnameseTokens: garbledVn,
    );
  }

  static bool _containsAnyChar(String input, String charSet) {
    for (var i = 0; i < input.length; i++) {
      if (charSet.contains(input[i])) return true;
    }
    return false;
  }

  static int _countCharsIn(String input, String charSet) {
    var count = 0;
    for (var i = 0; i < input.length; i++) {
      if (charSet.contains(input[i])) count++;
    }
    return count;
  }
}
