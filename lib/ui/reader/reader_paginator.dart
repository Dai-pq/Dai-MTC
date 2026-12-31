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

    final titleHeight =
        _measureHeight(title, titleStyle, safeWidth, textScaler) + titleGap;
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
        final available = safeHeight - usedHeight - extraGap;
        final fullHeight =
            _measureHeight(remaining, bodyStyle, safeWidth, textScaler);

        if (fullHeight <= available) {
          currentParas.add(remaining);
          usedHeight += extraGap + fullHeight;
          remaining = '';
          break;
        }

        // Nếu trang hiện tại đã có ít nhất 1 đoạn và khoảng trống quá nhỏ, sang trang mới trước.
        final singleLineHeight =
            (bodyStyle.fontSize ?? 18.0) * (bodyStyle.height ?? 1.6);
        if (currentParas.isNotEmpty && available < singleLineHeight * 2) {
          flushPage();
          continue;
        }

        // Cắt đoạn dài đúng tại ranh giới từ vừa khít chiều cao `available`.
        final splitIdx = _findSplitOffset(
          text: remaining,
          style: bodyStyle,
          maxWidth: safeWidth,
          maxHeight: available > singleLineHeight ? available : singleLineHeight,
          textScaler: textScaler,
        );

        if (splitIdx <= 0) {
          if (currentParas.isNotEmpty) {
            flushPage();
            continue;
          }
          // Trường hợp cực hẹp: vẫn đảm bảo tiến lên ít nhất 1 đoạn tránh vòng lặp vô hạn.
          currentParas.add(remaining);
          remaining = '';
          flushPage();
          break;
        }

        final head = remaining.substring(0, splitIdx).trimRight();
        final tail = remaining.substring(splitIdx).trimLeft();
        if (head.isNotEmpty) {
          currentParas.add(head);
        }
        flushPage();
        remaining = tail;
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
  ) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textScaler: textScaler,
    )..layout(maxWidth: maxWidth);
    final h = painter.height;
    painter.dispose();
    return h;
  }

  static int _findSplitOffset({
    required String text,
    required TextStyle style,
    required double maxWidth,
    required double maxHeight,
    required TextScaler textScaler,
  }) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textScaler: textScaler,
    )..layout(maxWidth: maxWidth);

    final lines = painter.computeLineMetrics();
    if (lines.isEmpty) {
      painter.dispose();
      return text.length;
    }

    var accHeight = 0.0;
    var lastFittingBottom = 0.0;
    var fittingLineCount = 0;
    for (final line in lines) {
      if (accHeight + line.height > maxHeight && fittingLineCount > 0) {
        break;
      }
      accHeight += line.height;
      lastFittingBottom = accHeight;
      fittingLineCount++;
    }

    if (fittingLineCount >= lines.length) {
      painter.dispose();
      return text.length;
    }

    final pos = painter.getPositionForOffset(
      Offset(maxWidth, (lastFittingBottom - 1).clamp(0.0, double.infinity)),
    );
    painter.dispose();

    var idx = pos.offset.clamp(0, text.length);
    if (idx <= 0 || idx >= text.length) return idx;

    // Lùi về khoảng trắng gần nhất để không cắt đứt giữa một từ tiếng Việt.
    if (!RegExp(r'\s').hasMatch(text[idx - 1]) &&
        !RegExp(r'\s').hasMatch(text[idx])) {
      final lastSpace = text.lastIndexOf(RegExp(r'\s'), idx - 1);
      if (lastSpace > idx ~/ 2) {
        idx = lastSpace + 1;
      }
    }
    return idx;
  }
}
