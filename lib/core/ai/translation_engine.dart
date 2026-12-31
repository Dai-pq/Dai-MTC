/// Cấu hình preset nhà cung cấp AI (Onboarding mặc định: Gemini #1, DeepSeek #2).
enum AiProviderKind {
  gemini,
  deepseek,
  openaiCompatible,
  openRouter,
  vietphraseOffline,
  ollama,
}

class AiProviderPreset {
  const AiProviderPreset({
    required this.kind,
    required this.displayName,
    required this.defaultBaseUrl,
    required this.defaultModel,
    required this.note,
    required this.supportsBatchDiscount,
  });

  final AiProviderKind kind;
  final String displayName;
  final String defaultBaseUrl;
  final String defaultModel;
  final String note;
  final bool supportsBatchDiscount;

  static const List<AiProviderPreset> onboardingPresets = [
    AiProviderPreset(
      kind: AiProviderKind.gemini,
      displayName: 'Google Gemini (Mặc định)',
      defaultBaseUrl: 'https://generativelanguage.googleapis.com/v1beta/openai',
      defaultModel: 'gemini-3.5-flash-lite',
      note: 'Dễ lấy API Key miễn phí, hỗ trợ Batch (-50%) & Implicit Cache.',
      supportsBatchDiscount: true,
    ),
    AiProviderPreset(
      kind: AiProviderKind.deepseek,
      displayName: 'DeepSeek',
      defaultBaseUrl: 'https://api.deepseek.com/v1',
      defaultModel: 'deepseek-flash',
      note: 'Chi phí thấp, tối ưu cho truyện tiếng Trung, tự động cache ngữ cảnh & giảm giá giờ thấp điểm.',
      supportsBatchDiscount: false,
    ),
    AiProviderPreset(
      kind: AiProviderKind.openRouter,
      displayName: 'OpenRouter',
      defaultBaseUrl: 'https://openrouter.ai/api/v1',
      defaultModel: 'google/gemini-3.5-flash-lite',
      note: 'Dùng 1 key cho nhiều model.',
      supportsBatchDiscount: false,
    ),
    AiProviderPreset(
      kind: AiProviderKind.openaiCompatible,
      displayName: 'OpenAI / Tương thích OpenAI',
      defaultBaseUrl: 'https://api.openai.com/v1',
      defaultModel: 'gpt-4o-mini',
      note: 'Chuẩn OpenAI API.',
      supportsBatchDiscount: true,
    ),
    AiProviderPreset(
      kind: AiProviderKind.vietphraseOffline,
      displayName: 'VietPhrase Offline (Miễn phí, 0 API Key)',
      defaultBaseUrl: 'offline://vietphrase',
      defaultModel: 'vietphrase-offline',
      note: 'Dịch convert cục bộ siêu tốc bằng từ điển VietPhrase/Names/Hán-Việt (không cần mạng hay API Key).',
      supportsBatchDiscount: false,
    ),
    AiProviderPreset(
      kind: AiProviderKind.ollama,
      displayName: 'Ollama (Chạy cục bộ)',
      defaultBaseUrl: 'http://127.0.0.1:11434/v1',
      defaultModel: 'qwen2.5:7b',
      note: 'Miễn phí, chạy offline trên máy tính cá nhân.',
      supportsBatchDiscount: false,
    ),
  ];
}

class TranslationTerm {
  const TranslationTerm({
    required this.src,
    required this.vi,
    required this.type,
  });

  final String src;
  final String vi;
  final String type;
}

class TranslationRequest {
  const TranslationRequest({
    required this.rawTitle,
    required this.paragraphs,
    required this.sourceLang,
    this.genreHint,
    this.previousSummary,
    this.glossary = const [],
    this.styleLevel = 2,
    this.trailingContextParagraphs = const [],
    this.customInstruction,
  });

  final String rawTitle;
  final List<String> paragraphs;
  final String sourceLang;
  final String? genreHint;
  final String? previousSummary;
  final List<TranslationTerm> glossary;

  /// Mức văn phong / Hán-Việt (1 = Thuần Việt, 2 = Cân bằng [mặc định Bước 1.0], 3 = Đậm Hán-Việt/Sát gốc).
  final int styleLevel;

  /// Tối đa 2 đoạn vừa dịch ở chunk trước để nối mạch xưng hô (Chặng C1, không dịch lại).
  final List<String> trailingContextParagraphs;

  /// Ghi chú chỉnh sửa bổ sung khi người đọc dùng "Dịch lại đoạn này" (Chặng C3).
  final String? customInstruction;
}

class TranslationResult {
  const TranslationResult({
    required this.translatedTitle,
    required this.paragraphs,
    required this.newTerms,
    required this.summary,
    required this.model,
    required this.tokensIn,
    required this.tokensOut,
    this.finishReason,
    this.missingParagraphIndices = const [],
    this.warnings = const [],
  });

  final String translatedTitle;
  final List<String> paragraphs;
  final List<TranslationTerm> newTerms;
  final String summary;
  final String model;
  final int tokensIn;
  final int tokensOut;

  /// Lý do kết thúc từ phản hồi AI (`stop`, `length`, `content_filter`, ...).
  final String? finishReason;

  /// Các chỉ số đoạn (1-based) bị thiếu trong phản hồi AI so với yêu cầu.
  final List<int> missingParagraphIndices;

  /// Cảnh báo chất lượng cho người đọc (vd: còn chữ sót/thiếu đoạn/AI dừng bất thường sau 1 lần thử lại).
  final List<String> warnings;
}

/// Interface trừu tượng cho mọi engine dịch thuật (BYOK AI hiện tại và VietPhrase offline ở v0.5).
abstract class TranslationEngine {
  String get engineId;
  bool get requiresApiKey;

  Future<TranslationResult> translate(TranslationRequest request);
  Stream<String> translateStream(TranslationRequest request);
}
