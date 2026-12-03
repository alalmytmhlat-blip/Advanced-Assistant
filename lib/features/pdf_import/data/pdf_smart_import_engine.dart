// ignore_for_file: curly_braces_in_flow_control_structures
import 'dart:math' as math;

import 'package:unorm_dart/unorm_dart.dart' as unorm;

class PdfTextSpan {
  const PdfTextSpan({required this.text, required this.left, required this.top, required this.right, required this.bottom});
  final String text;
  final double left;
  final double top;
  final double right;
  final double bottom;
  final bool isCharacter;
  double get centerY => (top + bottom) / 2;
  double get height => (top - bottom).abs();
}

class PdfPageSnapshot {
  const PdfPageSnapshot({required this.pageNumber, required this.text, this.spans = const []});
  final int pageNumber;
  final String text;
  final List<PdfTextSpan> spans;
}

class PdfImportRecord {
  const PdfImportRecord({
    required this.name,
    this.phone = '',
    this.address = '',
    this.balance = 0,
    this.currency = '',
    required this.pageNumber,
    required this.confidence,
    this.warnings = const [],
  });
  final String name;
  final String phone;
  final String address;
  final num balance;
  final String currency;
  final int pageNumber;
  final double confidence;
  final List<String> warnings;
  bool get needsReview => confidence < .82 || warnings.isNotEmpty;
}

class PdfSmartImportResult {
  const PdfSmartImportResult({
    required this.pageCount,
    required this.processedPages,
    required this.records,
    required this.ignoredLines,
    required this.ocrRequiredPages,
    required this.strategy,
    required this.diagnostics,
  });
  final int pageCount;
  final int processedPages;
  final List<PdfImportRecord> records;
  final int ignoredLines;
  final List<int> ocrRequiredPages;
  final String strategy;
  final List<String> diagnostics;
  bool get requiresOcr => ocrRequiredPages.isNotEmpty;
}

class ArabicTextNormalizer {
  static String digits(String input) {
    const arabic = '٠١٢٣٤٥٦٧٨٩';
    const persian = '۰۱۲۳۴۵۶۷۸۹';
    var output = input;
    for (var i = 0; i < 10; i++) {
      output = output.replaceAll(arabic[i], '$i').replaceAll(persian[i], '$i');
    }
    return output;
  }

  static String normalize(String input) => digits(unorm.nfkc(input))
      .replaceAll(RegExp(r'[\u064B-\u065F\u0670]'), '')
      .replaceAll('ـ', '')
      .replaceAll(RegExp(r'[\u200e\u200f\u202a-\u202e\u2066-\u2069]'), '')
      .replaceAll('أ', 'ا')
      .replaceAll('إ', 'ا')
      .replaceAll('آ', 'ا')
      .replaceAll('ٱ', 'ا')
      .replaceAll('ى', 'ي')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .toLowerCase();

  static String compactName(String input) => normalize(input)
      .replaceAll(RegExp(r'[^\u0600-\u06ffa-z0-9]'), '');

  static double? parseBalance(String raw) {
    var value = digits(raw).trim();
    if (value.isEmpty) return null;
    final negative = value.contains('-') ||
        (value.startsWith('(') && value.endsWith(')')) ||
        value.contains('−');
    value = value.replaceAll(RegExp(r'[^0-9.,٫٬]'), '');
    if (value.isEmpty) return null;
    value = value.replaceAll('٬', '').replaceAll(',', '').replaceAll('٫', '.');
    if (value.split('.').length > 2) return null;
    final parsed = double.tryParse(value);
    if (parsed == null || !parsed.isFinite) return null;
    return negative ? -parsed.abs() : parsed;
  }
}

class PdfSmartImportEngine {
  const PdfSmartImportEngine();

  static const _nameHeaders = ['اسم العميل', 'اسم الزبون', 'اسم', 'العميل', 'الزبون', 'customer name', 'customer', 'name'];
  static const _phoneHeaders = ['رقم الهاتف', 'الهاتف', 'الجوال', 'موبايل', 'phone', 'mobile', 'tel'];
  static const _balanceHeaders = ['الرصيد', 'الرصيد الحالي', 'المبلغ', 'المتبقي', 'عليه', 'له', 'balance', 'amount', 'due'];
  static const _addressHeaders = ['العنوان', 'المنطقة', 'الموقع', 'address', 'location'];

  PdfSmartImportResult parse(List<PdfPageSnapshot> pages) {
    final records = <PdfImportRecord>[];
    final ocrPages = <int>[];
    final diagnostics = <String>[];
    var ignored = 0;
    var processed = 0;

    for (final page in pages) {
      final lines = _layoutLines(page);
      if (lines.isEmpty) {
        ocrPages.add(page.pageNumber);
        diagnostics.add('الصفحة ${page.pageNumber}: لا يوجد نص قابل للاستخراج؛ تحتاج OCR أو فحص صورة الصفحة.');
        continue;
      }
      processed++;
      var header = <String>[];
      var nameIndex = -1, phoneIndex = -1, balanceIndex = -1, addressIndex = -1;
      for (final line in lines.take(35)) {
        final cells = line.cells.map(ArabicTextNormalizer.normalize).toList();
        final n = _findHeader(cells, _nameHeaders);
        final b = _findHeader(cells, _balanceHeaders);
        final debit = _findHeader(cells, _debitHeaders);
        final credit = _findHeader(cells, _creditHeaders);
        if (n >= 0 || b >= 0 || debit >= 0 || credit >= 0) {
          header = cells;
          nameIndex = n;
          phoneIndex = _findHeader(cells, _phoneHeaders);
          balanceIndex = b;
          debitIndex = debit;
          creditIndex = credit;
          currencyIndex = _findHeader(cells, _currencyHeaders);
          addressIndex = _findHeader(cells, _addressHeaders);
          break;
        }
      }

      for (final line in lines) {
        final cells = line.cells.map((v) => v.trim()).toList();
        if (cells.every((v) => v.isEmpty) || _isNoise(cells.join(' '))) {
          ignored++;
          continue;
        }
        if (header.isNotEmpty && cells.map(ArabicTextNormalizer.normalize).join('|') == header.join('|')) {
          ignored++;
          continue;
        }
        final row = _recordFromCells(cells, page.pageNumber, nameIndex, phoneIndex, balanceIndex, addressIndex);
        if (row == null) {
          ignored++;
          continue;
        }
        records.add(row);
      }
    }

    final strategy = pages.any((p) => p.spans.isNotEmpty)
        ? 'PDFium text + character geometry + row/column reconstruction'
        : 'PDFium page text + conservative line parser';
    return PdfSmartImportResult(
      pageCount: pages.length,
      processedPages: processed,
      records: records,
      ignoredLines: ignored,
      ocrRequiredPages: ocrPages,
      strategy: strategy,
      diagnostics: diagnostics,
    );
  }

  List<_LayoutLine> _layoutLines(PdfPageSnapshot page) {
    if (page.spans.isEmpty) {
      return page.text.split(RegExp(r'\r?\n')).map((line) {
        final cells = line.contains('\t')
            ? line.split('\t')
            : line.contains('|')
                ? line.split('|')
                : line.trim().split(RegExp(r'\s{2,}'));
        return _LayoutLine(cells.map((e) => e.trim()).where((e) => e.isNotEmpty).toList());
      }).where((line) => line.cells.isNotEmpty).toList();
    }

    final sorted = [...page.spans]..sort((a, b) {
      final y = b.centerY.compareTo(a.centerY);
      return y != 0 ? y : a.left.compareTo(b.left);
    });
    final groups = <List<PdfTextSpan>>[];
    for (final span in sorted) {
      final tolerance = math.max(2.5, span.height * .55);
      final match = groups.indexWhere((group) {
        final center = group.map((s) => s.centerY).reduce((a, b) => a + b) / group.length;
        return (center - span.centerY).abs() <= tolerance;
      });
      if (match < 0) {
        groups.add([span]);
      } else {
        groups[match].add(span);
      }
    }

    return groups.map((group) {
      if (group.length == 1 && RegExp(r'[|;\\t]').hasMatch(group.single.text)) {
        final delimiter = group.single.text.contains('|') ? '|' : group.single.text.contains(';') ? ';' : '\\t';
        return _LayoutLine(group.single.text.split(delimiter).map((value) => value.trim()).where((value) => value.isNotEmpty).toList());
      }
      group.sort((a, b) => a.left.compareTo(b.left));
      final runs = <List<PdfTextSpan>>[];
      final averageHeight =
          group.map((s) => s.height).fold<double>(0, (a, b) => a + b) /
          group.length;
      final gapThreshold = math.max(9.0, averageHeight * 1.35);
      for (final span in group) {
        final previousRun = runs.isEmpty ? null : runs.last;
        final previousRight = previousRun?.map((item) => item.right).reduce((a, b) => a > b ? a : b);
        final gap = previousRight == null ? 0 : span.left - previousRight;
        if (previousRun == null || gap > gapThreshold) {
          runs.add([span]);
        } else {
          previousRun.add(span);
        }
      }
      final cells = <String>[];
      for (final run in runs) {
        final isArabic = run.any(
          (span) => RegExp(r'[\\u0600-\\u06FF]').hasMatch(span.text),
        );
        run.sort(
          isArabic
              ? (a, b) => b.right.compareTo(a.right)
              : (a, b) => a.left.compareTo(b.left),
        );
        cells.add(run.map((span) => span.text.trim()).where((text) => text.isNotEmpty).join(' '));
      }
      return _LayoutLine(cells.where((e) => e.isNotEmpty).toList());
    }).where((line) => line.cells.isNotEmpty).toList();
  }

  int _findHeader(List<String> cells, List<String> aliases) {
    for (var i = 0; i < cells.length; i++) {
      if (aliases.any((alias) => cells[i] == alias || cells[i].contains(alias))) return i;
      // Reverse only known header candidates, never arbitrary customer names.
      final reversed = String.fromCharCodes(cells[i].runes.toList().reversed);
      if (aliases.any((alias) => ArabicTextNormalizer.normalize(reversed) == alias)) return i;
    }
    return -1;
  }

  PdfImportRecord? _recordFromCells(
    List<String> cells,
    int page,
    int nameIndex,
    int phoneIndex,
    int balanceIndex,
    int debitIndex,
    int creditIndex,
    int currencyIndex,
    int addressIndex,
  ) {
    final numeric = <int, double>{};
    for (var i = 0; i < cells.length; i++) {
      final amount = ArabicTextNormalizer.parseBalance(cells[i]);
      if (amount != null) numeric[i] = amount;
    }
    var actualBalanceIndex = balanceIndex;
    if (actualBalanceIndex < 0 || actualBalanceIndex >= cells.length ||
        !numeric.containsKey(actualBalanceIndex)) {
      actualBalanceIndex = numeric.keys.isEmpty ? -1 : numeric.keys.last;
    }
    if (actualBalanceIndex < 0) return null;

    var actualNameIndex = nameIndex;
    if (actualNameIndex < 0 || actualNameIndex >= cells.length ||
        !_hasLetters(cells[actualNameIndex])) {
      actualNameIndex = -1;
      for (var i = 0; i < cells.length; i++) {
        if (i != actualBalanceIndex && i != phoneIndex && _hasLetters(cells[i])) {
          actualNameIndex = i;
          break;
        }
      }
    }
    if (actualNameIndex < 0) return null;
    final name = cells[actualNameIndex].trim();
    if (name.length < 2 || _isNoise(name)) return null;

    var phone = '';
    if (phoneIndex >= 0 && phoneIndex < cells.length) phone = _phone(cells[phoneIndex]);
    if (phone.isEmpty && phoneIndex >= 0) {
      for (final cell in cells) {
        final candidate = _phone(cell);
        if (candidate.isNotEmpty) { phone = candidate; break; }
      }
    }
    var address = '';
    if (addressIndex >= 0 && addressIndex < cells.length && addressIndex != actualNameIndex) {
      address = cells[addressIndex];
    }
    if (address.isEmpty) {
      for (var i = 0; i < cells.length; i++) {
        if (i != actualNameIndex && i != actualBalanceIndex && i != phoneIndex && _hasLetters(cells[i])) {
          address = cells[i];
          break;
        }
      }
    }
    final hasHeaderMapping = nameIndex >= 0 &&
        (balanceIndex >= 0 || (debitIndex >= 0 && creditIndex >= 0));
    final confidence = hasHeaderMapping ? .94 : (phone.isNotEmpty ? .72 : .58);
    final warnings = <String>[];
    if (!hasHeaderMapping) warnings.add('لم يتم العثور على صف عناوين واضح؛ راجع ربط الاسم والرصيد.');
    if (phoneIndex >= 0 && phone.isEmpty) warnings.add('رقم الهاتف غير موجود أو غير واضح.');
    return PdfImportRecord(
      name: name,
      phone: phone,
      address: address,
      balance: signedBalance,
      pageNumber: page,
      confidence: confidence,
      currency: currencyIndex >= 0 && currencyIndex < cells.length
          ? cells[currencyIndex]
          : cells.firstWhere((cell) => ArabicTextNormalizer.normalize(cell).contains('ريال'), orElse: () => ''),
      warnings: warnings,
    );
  }

  String _phone(String value) {
    final normalized = ArabicTextNormalizer.digits(value);
    final match = RegExp(r'(?:\+?967[- ]?)?7\d{8}|\b\d{9,15}\b').firstMatch(normalized);
    return match?.group(0) ?? '';
  }

  bool _hasLetters(String value) => RegExp(r'[\u0600-\u06FFa-zA-Z]').hasMatch(value);
  bool _isNoise(String value) {
    final v = ArabicTextNormalizer.normalize(value);
    if (v.isEmpty || RegExp(r'^\d{1,4}$').hasMatch(v)) return true;
    return ['اجمالي', 'المجموع', 'الاجمالي العام', 'رقم الصفحة', 'page', 'total', 'subtotal']
        .any((word) => v == word || v.startsWith('$word '));
  }
}

class _LayoutLine {
  const _LayoutLine(this.cells);
  final List<String> cells;
}
