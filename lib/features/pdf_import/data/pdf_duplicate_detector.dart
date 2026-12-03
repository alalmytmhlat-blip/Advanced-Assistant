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

/// Conservative duplicate detection. It never merges or edits a customer.
class PdfDuplicateDetector {
  const PdfDuplicateDetector({this.possibleMatchThreshold = .88});

  final double possibleMatchThreshold;

  List<PdfDuplicateAssessment> assess({
    required List<PdfImportRecord> incoming,
    required Iterable<({String name, String? phone})> existing,
  }) {
    final index = existing.toList(growable: false);
    final accepted = <({String name, String? phone})>[];
    final output = <PdfDuplicateAssessment>[];

    for (final record in incoming) {
      final candidate = (name: record.name, phone: record.phone);
      var exact = false;
      var possible = false;
      var best = 0.0;
      String? reason;

      for (final previous in [...index, ...accepted]) {
        final leftPhone = _phone(candidate.phone);
        final rightPhone = _phone(previous.phone);
        final samePhone = leftPhone.isNotEmpty && rightPhone.isNotEmpty &&
            leftPhone == rightPhone;
        final leftName = ArabicTextNormalizer.compactName(candidate.name);
        final rightName = ArabicTextNormalizer.compactName(previous.name);
        final similarity = _similarity(leftName, rightName);
        if (similarity > best) best = similarity;

        if (samePhone) {
          exact = true;
          reason = 'رقم الهاتف مطابق لسجل موجود';
          break;
        }
        if (leftName.isNotEmpty && leftName == rightName) {
          exact = true;
          reason = 'اسم العميل مطابق بعد تطبيع الحروف والمسافات';
          break;
        }
        if (similarity >= possibleMatchThreshold) {
          possible = true;
          reason = 'اسم قريب من سجل آخر بنسبة ${(similarity * 100).round()}%؛ يحتاج مراجعة بشرية';
        }
      }

      output.add(PdfDuplicateAssessment(
        isExactDuplicate: exact,
        isPossibleDuplicate: !exact && possible,
        reason: reason,
        similarity: best,
      ));
      // Keep all incoming rows in the index so repeated customers across pages
      // are compared, but never silently collapse them.
      accepted.add(candidate);
    }
    return output;
  }

  String _phone(String? value) => ArabicTextNormalizer.digits(value ?? '')
      .replaceAll(RegExp(r'\D'), '');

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
        previous[j] = [
          previous[j] + 1,
          previous[j - 1] + 1,
          diagonal + cost,
        ].reduce((x, y) => x < y ? x : y);
        diagonal = above;
      }
    }
    final distance = previous[b.length];
    return 1 - distance / (a.length > b.length ? a.length : b.length);
  }
}
