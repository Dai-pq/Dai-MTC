import 'package:flutter/material.dart';

class ReaderPageSlice {
  const ReaderPageSlice({
    required this.isFirstPage,
    required this.body,
    this.title = '',
  });

  final bool isFirstPage;
  final String title;
  final String body;
}

/// Bộ chia trang chuẩn `TextPainter` theo kích thước màn hình, cỡ chữ & chiều cao dòng thật (GĐ 14.5).
/// Đảm bảo mỗi trang nằm trọn trong khung nhìn mà không cần cuộn dọc bên trong trang.
class ReaderPaginator {
  static List<ReaderPageSlice> paginate({
    required String title,
    required String bodyText,
    required TextStyle titleStyle,
    required TextStyle bodyStyle,
    required double maxWidth,
    required double maxHeight,
    TextScaler textScaler = TextScaler.noScaling,
    double titleGap = 16.0,
    double paragraphSpacing = 12.0,
    void Function()? onTextPainterLayout,
  }) {
    final safeWidth = maxWidth > 40 ? maxWidth : 300.0;
    final safeHeight = maxHeight > 80 ? maxHeight : 500.0;

    final cleanText = bodyText.trim();
    if (cleanText.isEmpty) {
      return [
        ReaderPageSlice(
          isFirstPage: true,
          title: title,
          body: '(Chương chưa tải nội dung)',
        ),
      ];
    }

    final titleHeight = _measureHeight(
          title,
          titleStyle,
          safeWidth,
          textScaler,
          onTextPainterLayout,
        ) +
        titleGap;
    final rawParagraphs = cleanText
        .split(RegExp(r'\r?\n+'))
        .map((p) => p.trim())
        .where((p) => p.isNotEmpty)
        .toList();

    final pages = <ReaderPageSlice>[];
    final currentParas = <String>[];
    var isFirst = true;
    var usedHeight = titleHeight;

    void flushPage() {
      pages.add(
        ReaderPageSlice(
          isFirstPage: isFirst,
          title: isFirst ? title : '',
          body: currentParas.join('\n\n'),
        ),
      );
      currentParas.clear();
      isFirst = false;
      usedHeight = 0.0;
    }

    for (final para in rawParagraphs) {
      var remaining = para;
      while (remaining.isNotEmpty) {
        final extraGap = currentParas.isEmpty ? 0.0 : paragraphSpacing;
        var available = safeHeight - usedHeight - extraGap;
        final painter = TextPainter(
          text: TextSpan(text: remaining, style: bodyStyle),
          textDirection: TextDirection.ltr,
          textScaler: textScaler,
        );
        try {
          painter.layout(maxWidth: safeWidth);
          onTextPainterLayout?.call();

          if (painter.height <= available) {
            currentParas.add(remaining);
            usedHeight += extraGap + painter.height;
            remaining = '';
            break;
          }

          final singleLineHeight = textScaler.scale(bodyStyle.fontSize ?? 18.0) *
              (bodyStyle.height ?? 1.6);
          // Giữ painter đã layout khi chuyển sang trang mới, kể cả khi
          // tiêu đề chiếm hết chỗ của dòng nội dung đầu tiên.
          if ((currentParas.isNotEmpty && available < singleLineHeight * 2) ||
              (isFirst && available < singleLineHeight)) {
            flushPage();
            available = safeHeight;
            if (painter.height <= available) {
              currentParas.add(remaining);
              usedHeight = painter.height;
              remaining = '';
              break;
            }
          }

          final splitIdx = _findSplitOffsetFromPainter(
            painter: painter,
            text: remaining,
            maxWidth: safeWidth,
            maxHeight: available,
          );
          final head = remaining.substring(0, splitIdx).trimRight();
          final tail = remaining.substring(splitIdx).trimLeft();
          if (head.isNotEmpty) {
            currentParas.add(head);
          }
          flushPage();
          remaining = tail;
        } finally {
          painter.dispose();
        }
      }
    }

    if (currentParas.isNotEmpty || pages.isEmpty) {
      pages.add(
        ReaderPageSlice(
          isFirstPage: isFirst,
          title: isFirst ? title : '',
          body: currentParas.join('\n\n'),
        ),
      );
    }

    return pages;
  }

  static double _measureHeight(
    String text,
    TextStyle style,
    double maxWidth,
    TextScaler textScaler,
    void Function()? onTextPainterLayout,
  ) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textScaler: textScaler,
    );
    try {
      painter.layout(maxWidth: maxWidth);
      onTextPainterLayout?.call();
      return painter.height;
    } finally {
      painter.dispose();
    }
  }

  static int _findSplitOffsetFromPainter({
    required TextPainter painter,
    required String text,
    required double maxWidth,
    required double maxHeight,
  }) {
    final lines = painter.computeLineMetrics();
    if (lines.isEmpty) {
      return text.length;
    }

    var accHeight = 0.0;
    var fittingLineCount = 0;
    for (final line in lines) {
      if (accHeight + line.height > maxHeight && fittingLineCount > 0) {
        break;
      }
      accHeight += line.height;
      fittingLineCount++;
    }

    if (fittingLineCount >= lines.length) {
      return text.length;
    }

    final pos = painter.getPositionForOffset(
      Offset(maxWidth, lines[fittingLineCount - 1].baseline),
    );

    var idx = pos.offset.clamp(0, text.length);
    if (idx >= text.length) return idx;

    // Lùi về khoảng trắng gần nhất để không cắt đứt giữa một từ tiếng Việt.
    if (idx > 0 &&
        !RegExp(r'\s').hasMatch(text[idx - 1]) &&
        !RegExp(r'\s').hasMatch(text[idx])) {
      final lastSpace = text.lastIndexOf(RegExp(r'\s'), idx - 1);
      if (lastSpace > idx ~/ 2) {
        idx = lastSpace + 1;
      }
    }

    // TextPosition dùng UTF-16: không cắt giữa high/low surrogate.
    if (idx > 0 &&
        _isHighSurrogate(text.codeUnitAt(idx - 1)) &&
        _isLowSurrogate(text.codeUnitAt(idx))) {
      idx--;
    }
    // Luôn tiêu thụ ít nhất một code point, kể cả khi một ký tự đã lớn
    // hơn khung trang. Không đẩy nguyên từ dài sang một trang tràn chiều cao.
    if (idx == 0) {
      return text.length > 1 &&
              _isHighSurrogate(text.codeUnitAt(0)) &&
              _isLowSurrogate(text.codeUnitAt(1))
          ? 2
          : 1;
    }
    return idx;
  }

  static bool _isHighSurrogate(int unit) => unit >= 0xD800 && unit <= 0xDBFF;

  static bool _isLowSurrogate(int unit) => unit >= 0xDC00 && unit <= 0xDFFF;
}
