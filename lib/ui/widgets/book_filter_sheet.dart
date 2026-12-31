import 'package:flutter/material.dart';

import '../../core/parser/source_repo_manager.dart';

enum BookSortMode {
  defaultOrder('Mặc định'),
  highestRating('Điểm cao'),
  mostChapters('Nhiều chương');

  const BookSortMode(this.label);
  final String label;
}

class BookFilterCriteria {
  const BookFilterCriteria({
    this.status = 'all', // 'all' | 'ongoing' | 'completed'
    this.genreKeyword = '',
    this.sourceLang = 'all', // 'all' | 'vi' | 'zh' | 'ko'
    this.sortMode = BookSortMode.defaultOrder,
  });

  final String status;
  final String genreKeyword;
  final String sourceLang;
  final BookSortMode sortMode;

  bool get isActive =>
      status != 'all' ||
      genreKeyword.isNotEmpty ||
      sourceLang != 'all' ||
      sortMode != BookSortMode.defaultOrder;

  int get activeCount {
    var c = 0;
    if (status != 'all') c++;
    if (genreKeyword.isNotEmpty) c++;
    if (sourceLang != 'all') c++;
    if (sortMode != BookSortMode.defaultOrder) c++;
    return c;
  }

  BookFilterCriteria copyWith({
    String? status,
    String? genreKeyword,
    String? sourceLang,
    BookSortMode? sortMode,
  }) {
    return BookFilterCriteria(
      status: status ?? this.status,
      genreKeyword: genreKeyword ?? this.genreKeyword,
      sourceLang: sourceLang ?? this.sourceLang,
      sortMode: sortMode ?? this.sortMode,
    );
  }

  /// Lọc & sắp xếp danh sách [ExploreBookItem] hoàn toàn cục bộ (0 request, 0 token AI).
  List<ExploreBookItem> apply(
    List<ExploreBookItem> items, {
    Map<String, String> sourceLangBySourceId = const {},
  }) {
    final out = items.where((item) {
      if (status != 'all' && item.status.toLowerCase() != status) {
        return false;
      }
      if (sourceLang != 'all') {
        final lang =
            (sourceLangBySourceId[item.sourceId] ?? '').toLowerCase();
        if (lang.isNotEmpty && !lang.startsWith(sourceLang)) {
          return false;
        }
      }
      if (genreKeyword.isNotEmpty) {
        final kw = genreKeyword.toLowerCase();
        final haystack =
            '${item.genre} ${item.title} ${item.intro}'.toLowerCase();
        if (!haystack.contains(kw)) return false;
      }
      return true;
    }).toList();

    switch (sortMode) {
      case BookSortMode.defaultOrder:
        break;
      case BookSortMode.highestRating:
        out.sort((a, b) => b.rating.compareTo(a.rating));
        break;
      case BookSortMode.mostChapters:
        out.sort((a, b) => b.totalChapters.compareTo(a.totalChapters));
        break;
    }
    return out;
  }
}

/// Bottom Sheet Bộ lọc nâng cao nhiều nhóm chip giống Novel Fever (`P1-1`).
class BookFilterSheet extends StatefulWidget {
  const BookFilterSheet({
    required this.initial,
    this.showSourceLangFilter = true,
    super.key,
  });

  final BookFilterCriteria initial;
  final bool showSourceLangFilter;

  static Future<BookFilterCriteria?> show(
    BuildContext context, {
    required BookFilterCriteria initial,
    bool showSourceLangFilter = true,
  }) {
    return showModalBottomSheet<BookFilterCriteria>(
      context: context,
      isScrollControlled: true,
      builder: (_) => BookFilterSheet(
        initial: initial,
        showSourceLangFilter: showSourceLangFilter,
      ),
    );
  }

  @override
  State<BookFilterSheet> createState() => _BookFilterSheetState();
}

class _BookFilterSheetState extends State<BookFilterSheet> {
  static const List<(String, String)> _genrePresets = [
    ('', 'Tất cả'),
    ('tiên hiệp', 'Tiên hiệp'),
    ('huyền huyễn', 'Huyền huyễn'),
    ('đô thị', 'Đô thị'),
    ('võ hiệp', 'Võ hiệp / Murim'),
    ('khoa huyễn', 'Khoa huyễn'),
    ('hệ thống', 'Hệ thống'),
    ('lịch sử', 'Lịch sử'),
  ];

  late BookFilterCriteria _draft;

  @override
  void initState() {
    super.initState();
    _draft = widget.initial;
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Bộ lọc nâng cao',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                ),
                TextButton(
                  onPressed: () =>
                      setState(() => _draft = const BookFilterCriteria()),
                  child: const Text('Đặt lại'),
                ),
              ],
            ),
            const Divider(height: 12),
            const Text('Trạng thái', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final pair in const [
                  ('all', 'Tất cả'),
                  ('ongoing', 'Đang ra'),
                  ('completed', 'Hoàn thành'),
                ])
                  ChoiceChip(
                    label: Text(pair.$2),
                    selected: _draft.status == pair.$1,
                    onSelected: (_) =>
                        setState(() => _draft = _draft.copyWith(status: pair.$1)),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            const Text('Thể loại', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final pair in _genrePresets)
                  ChoiceChip(
                    label: Text(pair.$2),
                    selected: _draft.genreKeyword == pair.$1,
                    onSelected: (_) => setState(
                      () => _draft = _draft.copyWith(genreKeyword: pair.$1),
                    ),
                  ),
              ],
            ),
            if (widget.showSourceLangFilter) ...[
              const SizedBox(height: 12),
              const Text(
                'Ngôn ngữ nguồn',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final pair in const [
                    ('all', 'Tất cả'),
                    ('vi', 'Tiếng Việt'),
                    ('zh', 'Tiếng Trung'),
                    ('ko', 'Tiếng Hàn'),
                  ])
                    ChoiceChip(
                      label: Text(pair.$2),
                      selected: _draft.sourceLang == pair.$1,
                      onSelected: (_) => setState(
                        () => _draft = _draft.copyWith(sourceLang: pair.$1),
                      ),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            const Text('Sắp xếp', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final mode in BookSortMode.values)
                  ChoiceChip(
                    label: Text(mode.label),
                    selected: _draft.sortMode == mode,
                    onSelected: (_) =>
                        setState(() => _draft = _draft.copyWith(sortMode: mode)),
                  ),
              ],
            ),
            const SizedBox(height: 18),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(_draft),
              child: const Text('Áp dụng bộ lọc'),
            ),
          ],
        ),
      ),
    );
  }
}
