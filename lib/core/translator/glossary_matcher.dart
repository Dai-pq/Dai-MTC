import 'dart:collection';

import '../ai/translation_engine.dart';

class _TrieNode {
  final Map<int, _TrieNode> children = <int, _TrieNode>{};
  _TrieNode? fail;
  final List<int> termIndices = <int>[];
}

/// Bộ lọc Glossary dùng thuật toán Aho-Corasick (Trie + Failure Links) — GĐ 15.2.
/// Quét văn bản nguồn trong đúng 1 lượt `O(L + matches)` thay vì `O(N * L)`,
/// giữ hiệu năng mượt ngay cả với truyện >3.000 chương và hàng nghìn thuật ngữ.
class GlossaryAhoCorasickMatcher {
  GlossaryAhoCorasickMatcher(this.terms) {
    _buildAutomaton();
  }

  final List<TranslationTerm> terms;
  final _TrieNode _root = _TrieNode();

  void _buildAutomaton() {
    for (var i = 0; i < terms.length; i++) {
      final key = terms[i].src;
      if (key.isEmpty) continue;
      var node = _root;
      for (var c = 0; c < key.length; c++) {
        final unit = key.codeUnitAt(c);
        node = node.children.putIfAbsent(unit, _TrieNode.new);
      }
      node.termIndices.add(i);
    }

    // BFS dựng failure links.
    final queue = Queue<_TrieNode>();
    for (final child in _root.children.values) {
      child.fail = _root;
      queue.add(child);
    }

    while (queue.isNotEmpty) {
      final current = queue.removeFirst();
      current.children.forEach((unit, child) {
        var fallback = current.fail;
        while (fallback != null && !fallback.children.containsKey(unit)) {
          fallback = fallback.fail;
        }
        child.fail = fallback?.children[unit] ?? _root;
        if (child.fail!.termIndices.isNotEmpty) {
          child.termIndices.addAll(child.fail!.termIndices);
        }
        queue.add(child);
      });
    }
  }

  /// Trả về danh sách các thuật ngữ xuất hiện trong [rawText], giữ đúng thứ tự gốc
  /// và không lặp trùng.
  List<TranslationTerm> findMatches(String rawText) {
    if (terms.isEmpty || rawText.isEmpty) return const [];
    final matchedIndices = <int>{};
    var node = _root;

    for (var i = 0; i < rawText.length; i++) {
      final unit = rawText.codeUnitAt(i);
      while (node != _root && !node.children.containsKey(unit)) {
        node = node.fail ?? _root;
      }
      node = node.children[unit] ?? _root;
      if (node.termIndices.isNotEmpty) {
        matchedIndices.addAll(node.termIndices);
      }
    }

    if (matchedIndices.isEmpty) return const [];
    final ordered = matchedIndices.toList()..sort();
    return [for (final idx in ordered) terms[idx]];
  }
}
