import 'pdf_smart_import_engine.dart';

class PdfDuplicateAssessment {
  const PdfDuplicateAssessment({
    required this.isExactDuplicate,
    required this.isPossibleDuplicate,
    required this.reason,
    required this.similarity,
  });

  final bool isExactDuplicate;
  final bool isPossibleDuplicate;
  final String? reason;
  final double similarity;
}

/// Indexed, conservative duplicate detection. It never merges or edits a customer.
class PdfDuplicateDetector {
  const PdfDuplicateDetector({this.possibleMatchThreshold = .88});

  final double possibleMatchThreshold;

  List<PdfDuplicateAssessment> assess({
    required List<PdfImportRecord> incoming,
    required Iterable<({String name, String? phone})> existing,
  }) {
    final entries = <_DuplicateEntry>[];
    final byName = <String, int>{};
    final byPhone = <String, int>{};
    final byBigram = <String, Set<int>>{};

    void addEntry(String name, String? phone) {
      final nameKey = ArabicTextNormalizer.compactName(name);
      final phoneKey = _phone(phone);
      final index = entries.length;
      entries.add(_DuplicateEntry(nameKey, phoneKey));
      if (nameKey.isNotEmpty) {
        byName.putIfAbsent(nameKey, () => index);
        for (final gram in _bigrams(nameKey)) {
          byBigram.putIfAbsent(gram, () => <int>{}).add(index);
        }
      }
      if (phoneKey.isNotEmpty) byPhone.putIfAbsent(phoneKey, () => index);
    }

    for (final customer in existing) {
      addEntry(customer.name, customer.phone);
    }

    final output = <PdfDuplicateAssessment>[];
    for (final record in incoming) {
      final nameKey = ArabicTextNormalizer.compactName(record.name);
      final phoneKey = _phone(record.phone);
      final exactIndex = (phoneKey.isNotEmpty ? byPhone[phoneKey] : null) ??
          (nameKey.isNotEmpty ? byName[nameKey] : null);

      var exact = exactIndex != null;
      var possible = false;
      var best = exactIndex != null && exactIndex < entries.length
          ? _similarity(nameKey, entries[exactIndex].name)
          : 0.0;
      String? reason;
      if (exact) {
        final matched = entries[exactIndex!];
        reason = phoneKey.isNotEmpty && phoneKey == matched.phone
            ? 'رقم الهاتف مطابق لسجل موجود'
            : 'اسم العميل مطابق بعد تطبيع الحروف والمسافات';
      } else if (nameKey.isNotEmpty) {
        final candidateIndexes = <int>{};
        for (final gram in _bigrams(nameKey)) {
          candidateIndexes.addAll(byBigram[gram] ?? const <int>{});
        }
        for (final index in candidateIndexes) {
          final candidateName = entries[index].name;
          final maxLength = nameKey.length > candidateName.length
              ? nameKey.length
              : candidateName.length;
          final allowedDistance =
              (maxLength * (1 - possibleMatchThreshold)).floor();
          if ((nameKey.length - candidateName.length).abs() >
              allowedDistance) {
            continue;
          }
          final similarity = _similarity(nameKey, candidateName);
          if (similarity > best) best = similarity;
        }
        possible = best >= possibleMatchThreshold;
        if (possible) {
          reason =
              'اسم قريب من سجل آخر بنسبة ${(best * 100).round()}%؛ يحتاج مراجعة بشرية';
        }
      }

      output.add(PdfDuplicateAssessment(
        isExactDuplicate: exact,
        isPossibleDuplicate: !exact && possible,
        reason: reason,
        similarity: best,
      ));
      addEntry(record.name, record.phone);
    }
    return output;
  }

  String _phone(String? value) => ArabicTextNormalizer.digits(value ?? '')
      .replaceAll(RegExp(r'\D'), '');

  Set<String> _bigrams(String value) {
    if (value.length < 2) return value.isEmpty ? <String>{} : {value};
    return {
      for (var i = 0; i < value.length - 1; i++)
        value.substring(i, i + 2),
    };
  }

  double _similarity(String a, String b) {
    if (a.isEmpty || b.isEmpty) return 0;
    if (a == b) return 1;
    final previous = List<int>.generate(b.length + 1, (i) => i);
    for (var i = 1; i <= a.length; i++) {
      var diagonal = previous[0];
      previous[0] = i;
      for (var j = 1; j <= b.length; j++) {
        final above = previous[j];
        final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
        final deletion = previous[j] + 1;
        final insertion = previous[j - 1] + 1;
        final substitution = diagonal + cost;
        previous[j] = deletion < insertion
            ? (deletion < substitution ? deletion : substitution)
            : (insertion < substitution ? insertion : substitution);
        diagonal = above;
      }
    }
    final distance = previous[b.length];
    return 1 - distance / (a.length > b.length ? a.length : b.length);
  }
}

class _DuplicateEntry {
  const _DuplicateEntry(this.name, this.phone);
  final String name;
  final String phone;
}
