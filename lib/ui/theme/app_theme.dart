import 'package:flutter/material.dart';

/// 8 bảng màu nền Trình đọc ánh xạ từ khảo sát Novel Fever (P0-6: không dùng asset thương mại).
class ReaderColorTheme {
  const ReaderColorTheme({
    required this.id,
    required this.name,
    required this.background,
    required this.foreground,
    required this.muted,
  });

  final int id;
  final String name;
  final Color background;
  final Color foreground;
  final Color muted;

  static const List<ReaderColorTheme> presets = [
    ReaderColorTheme(
      id: 0,
      name: 'Trắng tinh',
      background: Color(0xFFFFFFFF),
      foreground: Color(0xFF1A1A1A),
      muted: Color(0xFF666666),
    ),
    ReaderColorTheme(
      id: 1,
      name: 'Xám nhạt',
      background: Color(0xFFF4F4F4),
      foreground: Color(0xFF1E1E1E),
      muted: Color(0xFF666666),
    ),
    ReaderColorTheme(
      id: 2,
      name: 'Hồng phấn',
      background: Color(0xFFF8EAE8),
      foreground: Color(0xFF2B1E1E),
      muted: Color(0xFF7A6363),
    ),
    ReaderColorTheme(
      id: 3,
      name: 'Kem Sepia',
      background: Color(0xFFF5F0E1),
      foreground: Color(0xFF2E261B),
      muted: Color(0xFF7A6F5D),
    ),
    ReaderColorTheme(
      id: 4,
      name: 'Giấy cũ',
      background: Color(0xFFC4B79D),
      foreground: Color(0xFF241D12),
      muted: Color(0xFF5A4E3B),
    ),
    ReaderColorTheme(
      id: 5,
      name: 'Nâu xám',
      background: Color(0xFFB4A8A0),
      foreground: Color(0xFF221D1A),
      muted: Color(0xFF544B45),
    ),
    ReaderColorTheme(
      id: 6,
      name: 'Xám tối',
      background: Color(0xFF242424),
      foreground: Color(0xFFDCDCDC),
      muted: Color(0xFF8E8E93),
    ),
    ReaderColorTheme(
      id: 7,
      name: 'Đen OLED',
      background: Color(0xFF000000),
      foreground: Color(0xFFC8C8C8),
      muted: Color(0xFF7C7C80),
    ),
  ];

  static ReaderColorTheme byId(int id) {
    return presets.firstWhere((t) => t.id == id, orElse: () => presets.first);
  }
}

/// 7 font mở (SIL OFL 1.1) thay thế các font thương mại của app cũ (P0-6).
class ReaderFonts {
  static const List<String> openVietnameseFonts = [
    'Noto Sans',
    'Noto Serif',
    'Literata',
    'Lora',
    'Merriweather',
    'Inter',
    'Roboto',
  ];
}

class AppTheme {
  static const Color darkBg = Color(0xFF1C1C1E);
  static const Color darkSurface = Color(0xFF262628);
  static const Color accentBlue = Color(0xFF3A82F6);

  static ThemeData dark() {
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: darkBg,
      colorScheme: const ColorScheme.dark(
        primary: accentBlue,
        surface: darkSurface,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: darkBg,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      bottomNavigationBarTheme: const BottomNavigationBarThemeData(
        backgroundColor: Color(0xFF18181A),
        selectedItemColor: Colors.white,
        unselectedItemColor: Color(0xFF8E8E93),
        type: BottomNavigationBarType.fixed,
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: darkSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        ),
      ),
    );
  }
}
