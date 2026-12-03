// ignore_for_file: curly_braces_in_flow_control_structures
import 'dart:math' as math;

import 'package:unorm_dart/unorm_dart.dart' as unorm;

class PdfTextSpan {
  const PdfTextSpan({
    required this.text,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
    this.isCharacter = false,
    this.sequenceIndex = -1,
  });

  final String text;
  final double left;
  final double top;
  final double right;
  final double bottom;
  final bool isCharacter;
  final int sequenceIndex;

  double get centerY => (top + bottom) / 2;
  double get height => (top - bottom).abs();
}

class PdfPageSnapshot {
  const PdfPageSnapshot({
    required this.pageNumber,
    required this.text,
    this.spans = const [],
  });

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

  /// A single balance column keeps its original sign. Legacy split debit/credit
  /// columns are combined as credit minus debit. Negative means the customer owes
  /// the shop; positive means the customer has credit.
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

  static String restoreReversedArabicWords(String input) {
    final normalized = unorm.nfkc(input);
    return String.fromCharCodes(normalized.runes.toList().reversed);
  }

  static String normalizeCurrency(String input) {
    final value = input.trim().replaceAll(RegExp(r'\s+'), '').toUpperCase();
    const codes = {'YER', 'SAR', 'USD', 'EUR', 'AED', 'OMR', 'KWD', 'BHD', 'QAR', 'EGP', 'JOD', 'GBP', 'TRY', 'INR', 'PKR', 'CNY', 'JPY', 'CHF', 'CAD', 'AUD'};
    if (codes.contains(value)) return value;
    final reversedCode = String.fromCharCodes(value.runes.toList().reversed);
    if (codes.contains(reversedCode)) return reversedCode;

    // PDFium can flatten spaces or reverse glyph order in Arabic currency cells.
    // Canonicalize the common Yemeni-riyal label without changing other text.
    final arabic = normalize(input).replaceAll(' ', '');
    const yemeniRiyal = 'رياليمني';
    final reversedArabic = String.fromCharCodes(arabic.runes.toList().reversed);
    if (arabic == yemeniRiyal || reversedArabic == yemeniRiyal) {
      return 'ريال يمني';
    }
    return normalize(input);
  }

  static String compactName(String input) => normalize(input)
      .replaceAll(RegExp(r'[^\u0600-\u06ffa-z0-9]'), '');

  static double? parseBalance(String raw) {
    var value = digits(unorm.nfkc(raw)).trim();
    if (value.isEmpty) return null;
    final negative = value.contains('-') ||
        value.contains('−') ||
        (value.startsWith('(') && value.endsWith(')'));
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

  static const _nameHeaders = [
    'اسم العميل', 'اسم الزبون', 'اسم', 'الاسم', 'العميل', 'الزبون',
    'customer name', 'customer', 'name', 'الحساب', 'account',
  ];
  static const _phoneHeaders = [
    'رقم الهاتف', 'الهاتف', 'الجوال', 'موبايل', 'phone', 'mobile', 'tel',
  ];
  static const _balanceHeaders = [
    'الرصيد', 'الرصيد الحالي', 'المبلغ', 'المتبقي',
    'balance', 'amount', 'due',
  ];
  static const _debitHeaders = [
    'عليك', 'عليه', 'على العميل', 'مدين', 'debit', 'owed',
  ];
  static const _creditHeaders = ['لك', 'لنا', 'دائن', 'credit'];
  static const _currencyHeaders = ['العملة', 'currency'];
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
      var headerLineIndex = -1;
      var nameIndex = -1;
      var phoneIndex = -1;
      var balanceIndex = -1;
      var debitIndex = -1;
      var creditIndex = -1;
      var currencyIndex = -1;
      var addressIndex = -1;

      for (var lineIndex = 0; lineIndex < math.min(lines.length, 35); lineIndex++) {
        final line = lines[lineIndex];
        final cells = line.cells.map(ArabicTextNormalizer.normalize).toList();
        final n = _findHeader(cells, _nameHeaders);
        final b = _findHeader(cells, _balanceHeaders);
        final debit = _findHeader(cells, _debitHeaders);
        final credit = _findHeader(cells, _creditHeaders);
        if (n >= 0 && (b >= 0 || debit >= 0 || credit >= 0)) {
          header = cells;
          headerLineIndex = lineIndex;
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

      final dataLines = headerLineIndex >= 0 ? lines.skip(headerLineIndex + 1) : lines;
      final reverseArabicWords = header.isNotEmpty &&
          (_headerIsReversed(header, _nameHeaders) ||
              _headerIsReversed(header, _debitHeaders) ||
              _headerIsReversed(header, _creditHeaders) ||
              _headerIsReversed(header, _currencyHeaders));

      for (final line in dataLines) {
        final cells = line.cells.map((v) => v.trim()).toList();
        if (cells.every((v) => v.isEmpty) || _isNoise(cells.join(' '))) {
          ignored++;
          continue;
        }
        if (header.isNotEmpty &&
            cells.map(ArabicTextNormalizer.normalize).join('|') == header.join('|')) {
          ignored++;
          continue;
        }
        final row = _recordFromCells(
          cells,
          page.pageNumber,
          nameIndex,
          phoneIndex,
          balanceIndex,
          debitIndex,
          creditIndex,
          currencyIndex,
          addressIndex,
          reverseArabicWords,
        );
        if (row == null) {
          ignored++;
          continue;
        }
        records.add(row);
      }
    }

    final strategy = pages.any((p) => p.spans.isNotEmpty)
        ? 'PDFium structured text + per-character geometry + RTL row/column reconstruction'
        : 'PDFium page text + conservative delimited-line parser';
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
      if (group.every((span) => span.isCharacter) &&
          group.any((span) => span.text == '|' || span.text == ';' || span.text == '\\t')) {
        final ordered = [...group]
          ..sort((a, b) => a.sequenceIndex.compareTo(b.sequenceIndex));
        final rawLine = ordered.map((span) => span.text).join();
        final delimiter = rawLine.contains('|')
            ? '|'
            : rawLine.contains(';')
                ? ';'
                : '\\t';
        return _LayoutLine(
          rawLine.split(delimiter).map((value) => value.trim()).toList(),
        );
      }
      if (group.length == 1 && RegExp(r'[|;\t]').hasMatch(group.single.text)) {
        final delimiter = group.single.text.contains('|')
            ? '|'
            : group.single.text.contains(';')
                ? ';'
                : '\t';
        return _LayoutLine(
          group.single.text.split(delimiter).map((value) => value.trim()).where((value) => value.isNotEmpty).toList(),
        );
      }

      group.sort((a, b) => a.left.compareTo(b.left));
      final runs = <List<PdfTextSpan>>[];
      final averageHeight =
          group.map((s) => s.height).fold<double>(0, (a, b) => a + b) / group.length;
      final gapThreshold = math.max(9.0, averageHeight * 1.35);
      for (final span in group) {
        final previousRun = runs.isEmpty ? null : runs.last;
        final previousRight = previousRun
            ?.map((item) => item.right)
            .reduce((a, b) => a > b ? a : b);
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
          (span) => RegExp(r'[\u0600-\u06FF]').hasMatch(span.text),
        );
        if (run.every((span) => span.isCharacter) &&
            run.any((span) => span.sequenceIndex >= 0)) {
          // PDFium's charRects are indexed exactly like fullText.codeUnits.
          run.sort((a, b) => a.sequenceIndex.compareTo(b.sequenceIndex));
        } else {
          run.sort(
            isArabic
                ? (a, b) => b.right.compareTo(a.right)
                : (a, b) => a.left.compareTo(b.left),
          );
        }
        final value = run.every((span) => span.isCharacter)
            ? run.map((span) => span.text).join()
            : run.map((span) => span.text.trim()).where((text) => text.isNotEmpty).join(' ');
        cells.add(value.trim());
      }
      final nonEmptyIndexes = <int>[];
      for (var i = 0; i < cells.length; i++) {
        if (cells[i].isNotEmpty) nonEmptyIndexes.add(i);
      }
      return _LayoutLine(
        nonEmptyIndexes.map((i) => cells[i]).toList(),
      );
    }).where((line) => line.cells.isNotEmpty).toList();
  }

  bool _headerIsReversed(List<String> cells, List<String> aliases) {
    for (final cell in cells) {
      final value = ArabicTextNormalizer.normalize(cell);
      if (aliases.any((alias) => value == alias || value.contains(alias))) {
        continue;
      }
      final reversed = String.fromCharCodes(value.runes.toList().reversed);
      if (aliases.any((alias) => reversed == alias || reversed.contains(alias))) {
        return true;
      }
    }
    return false;
  }

  int _findHeader(List<String> cells, List<String> aliases) {
    for (var i = 0; i < cells.length; i++) {
      if (aliases.any((alias) => cells[i] == alias || cells[i].contains(alias))) return i;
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
    bool reverseArabicWords,
  ) {
    double? amountAt(int index) {
      if (index < 0 || index >= cells.length) return null;
      return ArabicTextNormalizer.parseBalance(cells[index]);
    }

    final hasSplitBalance = debitIndex >= 0 &&
        creditIndex >= 0 &&
        debitIndex < cells.length &&
        creditIndex < cells.length;
    final debitAmount = hasSplitBalance ? amountAt(debitIndex) : null;
    final creditAmount = hasSplitBalance ? amountAt(creditIndex) : null;
    var actualBalanceIndex = balanceIndex;
    double? signedBalance;

    if (hasSplitBalance) {
      signedBalance = (creditAmount ?? 0) - (debitAmount ?? 0);
    } else if (actualBalanceIndex >= 0 && actualBalanceIndex < cells.length) {
      signedBalance = amountAt(actualBalanceIndex);
    } else if (debitIndex >= 0 && amountAt(debitIndex) != null) {
      signedBalance = -amountAt(debitIndex)!;
    } else if (creditIndex >= 0 && amountAt(creditIndex) != null) {
      signedBalance = amountAt(creditIndex)!;
    } else {
      final numeric = <int, double>{};
      for (var i = 0; i < cells.length; i++) {
        final amount = ArabicTextNormalizer.parseBalance(cells[i]);
        if (amount != null) numeric[i] = amount;
      }
      if (numeric.isNotEmpty) {
        actualBalanceIndex = numeric.keys.last;
        signedBalance = numeric[actualBalanceIndex];
      }
    }
    if (signedBalance == null) return null;

    var actualNameIndex = nameIndex;
    if (actualNameIndex < 0 ||
        actualNameIndex >= cells.length ||
        !_hasLetters(cells[actualNameIndex])) {
      actualNameIndex = -1;
      for (var i = 0; i < cells.length; i++) {
        if (i != actualBalanceIndex &&
            i != debitIndex &&
            i != creditIndex &&
            i != phoneIndex &&
            i != currencyIndex &&
            _hasLetters(cells[i])) {
          actualNameIndex = i;
          break;
        }
      }
    }
    if (actualNameIndex < 0) return null;
    var rawName = cells[actualNameIndex].trim();
    // Some Arabic ledger exports append the account currency description to
    // every customer label (e.g. "أحمد علي - ريال يمني"). It is metadata,
    // not part of the customer's name; remove it only when the suffix is
    // explicitly recognizable as a currency label.
    final currencySuffix = RegExp(
      r'\\s*[-–—]\\s*(?:ريال\\s*يمني|يمني\\s*ريال)\\s*    // Prefer PDFium's Unicode text order for data cells. Geometry is used to
    // detect columns, but an increasing X coordinate alone does not prove the
    // Arabic string is reversed: PDFium may already have returned logical text.
    // Reverse data only when the page header itself is demonstrably reversed.
    final name = reverseArabicWords
        ? ArabicTextNormalizer.restoreReversedArabicWords(rawName)
        : rawName;
    if (name.length < 2 || _isNoise(name)) return null;

    var phone = '';
    if (phoneIndex >= 0 && phoneIndex < cells.length) {
      phone = _phone(cells[phoneIndex]);
    }
    var address = '';
    if (addressIndex >= 0 && addressIndex < cells.length && addressIndex != actualNameIndex) {
      address = reverseArabicWords
          ? ArabicTextNormalizer.restoreReversedArabicWords(cells[addressIndex])
          : cells[addressIndex];
    }

    final hasHeaderMapping = nameIndex >= 0 &&
        (balanceIndex >= 0 || hasSplitBalance || debitIndex >= 0 || creditIndex >= 0);
    final confidence = hasHeaderMapping ? .94 : (phone.isNotEmpty ? .72 : .58);
    final warnings = <String>[];
    if (!hasHeaderMapping) {
      warnings.add('لم يتم العثور على صف عناوين واضح؛ راجع ربط الاسم والرصيد.');
    }
    if (phoneIndex >= 0 && phone.isEmpty) {
      warnings.add('رقم الهاتف غير موجود أو غير واضح.');
    }

    var currency = '';
    if (currencyIndex >= 0 && currencyIndex < cells.length) {
      currency = ArabicTextNormalizer.normalizeCurrency(cells[currencyIndex]);
    } else {
      currency = cells.firstWhere(
        (cell) => ArabicTextNormalizer.normalize(
          reverseArabicWords ? ArabicTextNormalizer.restoreReversedArabicWords(cell) : cell,
        ).contains('ريال'),
        orElse: () => '',
      );
    }
    if (address.isEmpty) {
      for (var i = 0; i < cells.length; i++) {
        if (i != actualNameIndex &&
            i != actualBalanceIndex &&
            i != debitIndex &&
            i != creditIndex &&
            i != currencyIndex &&
            i != phoneIndex &&
            _hasLetters(cells[i]) &&
            !ArabicTextNormalizer.normalize(cells[i]).contains('ريال')) {
          address = cells[i];
          break;
        }
      }
    }

    return PdfImportRecord(
      name: name,
      phone: phone,
      address: address,
      balance: signedBalance,
      pageNumber: page,
      confidence: confidence,
      currency: currency,
      warnings: warnings,
    );
  }

  String _phone(String value) {
    final normalized = ArabicTextNormalizer.digits(value);
    final match = RegExp(r'(?:\+?967[- ]?)?7\d{8}').firstMatch(normalized);
    return match?.group(0) ?? '';
  }

  bool _hasLetters(String value) => RegExp(r'[\u0600-\u06FFa-zA-Z]').hasMatch(value);

  bool _isNoise(String value) {
    final v = ArabicTextNormalizer.normalize(value);
    if (v.isEmpty || RegExp(r'^\d{1,4}$').hasMatch(v)) return true;
    return ['اجمالي', 'الاجمالي', 'اجمالي العمليات', 'الاجمالي عليك', 'الرصيد الاجمالي', 'اجمالي الرصيد', 'المجموع', 'رقم الصفحة', 'page', 'total', 'subtotal']
        .any((word) => v == word || v.startsWith('$word '));
  }
}

class _LayoutLine {
  const _LayoutLine(this.cells);
  final List<String> cells;
}
,
      caseSensitive: false,
    );
    if (currencySuffix.hasMatch(rawName)) {
      rawName = rawName.replaceFirst(currencySuffix, '').trim();
    }
    // Prefer PDFium's Unicode text order for data cells. Geometry is used to
    // detect columns, but an increasing X coordinate alone does not prove the
    // Arabic string is reversed: PDFium may already have returned logical text.
    // Reverse data only when the page header itself is demonstrably reversed.
    final name = reverseArabicWords
        ? ArabicTextNormalizer.restoreReversedArabicWords(rawName)
        : rawName;
    if (name.length < 2 || _isNoise(name)) return null;

    var phone = '';
    if (phoneIndex >= 0 && phoneIndex < cells.length) {
      phone = _phone(cells[phoneIndex]);
    }
    var address = '';
    if (addressIndex >= 0 && addressIndex < cells.length && addressIndex != actualNameIndex) {
      address = reverseArabicWords
          ? ArabicTextNormalizer.restoreReversedArabicWords(cells[addressIndex])
          : cells[addressIndex];
    }

    final hasHeaderMapping = nameIndex >= 0 &&
        (balanceIndex >= 0 || hasSplitBalance || debitIndex >= 0 || creditIndex >= 0);
    final confidence = hasHeaderMapping ? .94 : (phone.isNotEmpty ? .72 : .58);
    final warnings = <String>[];
    if (!hasHeaderMapping) {
      warnings.add('لم يتم العثور على صف عناوين واضح؛ راجع ربط الاسم والرصيد.');
    }
    if (phoneIndex >= 0 && phone.isEmpty) {
      warnings.add('رقم الهاتف غير موجود أو غير واضح.');
    }

    var currency = '';
    if (currencyIndex >= 0 && currencyIndex < cells.length) {
      currency = ArabicTextNormalizer.normalizeCurrency(cells[currencyIndex]);
    } else {
      currency = cells.firstWhere(
        (cell) => ArabicTextNormalizer.normalize(
          reverseArabicWords ? ArabicTextNormalizer.restoreReversedArabicWords(cell) : cell,
        ).contains('ريال'),
        orElse: () => '',
      );
    }
    if (address.isEmpty) {
      for (var i = 0; i < cells.length; i++) {
        if (i != actualNameIndex &&
            i != actualBalanceIndex &&
            i != debitIndex &&
            i != creditIndex &&
            i != currencyIndex &&
            i != phoneIndex &&
            _hasLetters(cells[i]) &&
            !ArabicTextNormalizer.normalize(cells[i]).contains('ريال')) {
          address = cells[i];
          break;
        }
      }
    }

    return PdfImportRecord(
      name: name,
      phone: phone,
      address: address,
      balance: signedBalance,
      pageNumber: page,
      confidence: confidence,
      currency: currency,
      warnings: warnings,
    );
  }

  String _phone(String value) {
    final normalized = ArabicTextNormalizer.digits(value);
    final match = RegExp(r'(?:\+?967[- ]?)?7\d{8}').firstMatch(normalized);
    return match?.group(0) ?? '';
  }

  bool _hasLetters(String value) => RegExp(r'[\u0600-\u06FFa-zA-Z]').hasMatch(value);

  bool _isNoise(String value) {
    final v = ArabicTextNormalizer.normalize(value);
    if (v.isEmpty || RegExp(r'^\d{1,4}$').hasMatch(v)) return true;
    return ['اجمالي', 'الاجمالي', 'اجمالي العمليات', 'الاجمالي عليك', 'المجموع', 'رقم الصفحة', 'page', 'total', 'subtotal']
        .any((word) => v == word || v.startsWith('$word '));
  }
}

class _LayoutLine {
  const _LayoutLine(this.cells);
  final List<String> cells;
}
