import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/ui/reader/reader_paginator.dart';

void main() {
  testWidgets('ReaderPaginator splits long Vietnamese text accurately by TextPainter metrics',
      (tester) async {
    final longBody = List.generate(
      18,
      (i) => 'Đoạn văn thứ ${i + 1}: Gió sớm thổi nhẹ qua sân đá, '
          'Lâm Phong tĩnh tâm điều tức linh khí trong đan điền để chuẩn bị đột phá cảnh giới mới.',
    ).join('\n\n');

    final smallFontPages = ReaderPaginator.paginate(
      title: 'Chương 1: Khởi Hành',
      bodyText: longBody,
      titleStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
      bodyStyle: const TextStyle(fontSize: 14, height: 1.5),
      maxWidth: 320,
      maxHeight: 420,
    );

    final largeFontPages = ReaderPaginator.paginate(
      title: 'Chương 1: Khởi Hành',
      bodyText: longBody,
      titleStyle: const TextStyle(fontSize: 30, fontWeight: FontWeight.bold),
      bodyStyle: const TextStyle(fontSize: 26, height: 1.7),
      maxWidth: 320,
      maxHeight: 420,
    );

    expect(smallFontPages.length, greaterThan(1));
    expect(largeFontPages.length, greaterThan(smallFontPages.length));
    expect(smallFontPages.first.isFirstPage, isTrue);
    expect(smallFontPages.first.title, 'Chương 1: Khởi Hành');
    expect(smallFontPages[1].isFirstPage, isFalse);

    // Đảm bảo không làm mất đoạn cuối khi phân trang.
    final combined = smallFontPages.map((p) => p.body).join('\n\n');
    expect(combined, contains('Đoạn văn thứ 1:'));
    expect(combined, contains('Đoạn văn thứ 18:'));
  });
}
