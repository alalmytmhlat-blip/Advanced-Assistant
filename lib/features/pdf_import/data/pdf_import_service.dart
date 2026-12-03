import 'dart:io';

import 'pdf_smart_import_engine.dart';
import 'universal_file_extractor.dart';
import '../../../core/auth/authorization_service.dart';
import '../../customers/data/customer_balance_repository.dart';
import '../../customers/data/customer_model.dart';
import '../../customers/data/customer_repository.dart';
import '../../inventory/data/inventory_repository.dart';

enum PdfImportKind { customers, inventory }

class PdfImportRow {
  const PdfImportRow({
    required this.values,
    required this.isDuplicate,
    required this.duplicateReason,
    required this.selected,
    this.confidence = 0,
    this.pageNumber = 0,
    this.warnings = const [],
  });

  /// Customers: name, phone, address, signed balance, currency.
  /// Inventory: name, code, size, quantity, unit, minimum, category.
  final List<String> values;
  final bool isDuplicate;
  final String? duplicateReason;
  final bool selected;
  final double confidence;
  final int pageNumber;
  final List<String> warnings;

  PdfImportRow copyWith({
    bool? selected,
    List<String>? values,
    bool? isDuplicate,
    String? duplicateReason,
  }) => PdfImportRow(
    values: values ?? this.values,
    isDuplicate: isDuplicate ?? this.isDuplicate,
    duplicateReason: duplicateReason ?? this.duplicateReason,
    selected: selected ?? this.selected,
    confidence: confidence,
    pageNumber: pageNumber,
    warnings: warnings,
  );
}

class PdfImportPreview {
  const PdfImportPreview({
    required this.kind,
    required this.rows,
    required this.ignoredLines,
    required this.pageCount,
    this.processedPageCount = 0,
    this.ocrRequiredPages = const [],
    this.diagnostics = const [],
  });

  final PdfImportKind kind;
  final List<PdfImportRow> rows;
  final int ignoredLines;
  final int pageCount;
  final int processedPageCount;
  final List<int> ocrRequiredPages;
  final List<String> diagnostics;

  int get selectedCount =>
      rows.where((row) => row.selected && !row.isDuplicate).length;
  int get duplicateCount => rows.where((row) => row.isDuplicate).length;
  int get reviewCount => rows.where((row) => row.warnings.isNotEmpty || row.confidence < .82).length;
}

class PdfImportResult {
  const PdfImportResult({
    required this.imported,
    required this.failed,
    required this.duplicatesSkipped,
    this.balancesImported = 0,
    this.balanceFailures = 0,
  });

  final int imported;
  final int failed;
  final int duplicatesSkipped;
  final int balancesImported;
  final int balanceFailures;
}

class PdfImportService {
  PdfImportService(this.authorization);

  final AuthorizationService authorization;
  final UniversalFileExtractor _extractor = UniversalFileExtractor();
  final PdfSmartImportEngine _pdfEngine = const PdfSmartImportEngine();

  Future<PdfImportPreview> prepare(File file, PdfImportKind kind) async {
    final extracted = await _extractor.extract(file);
    if (kind == PdfImportKind.customers && extracted.format == 'PDF') {
      final result = _pdfEngine.parse(extracted.pdfPages);
      final existing = await CustomerRepository(
        authorization.database,
        authorization,
      ).search('', includeArchived: true);
      final existingNames = existing
          .map((customer) => ArabicTextNormalizer.compactName(customer.name))
          .where((name) => name.isNotEmpty)
          .toSet();
      final existingPhones = existing
          .map((customer) => ArabicTextNormalizer.digits(customer.phone ?? '').replaceAll(RegExp(r'\D'), ''))
          .where((phone) => phone.isNotEmpty)
          .toSet();
      final seenNames = <String>{};
      final seenPhones = <String>{};
      final rows = result.records.map((record) {
        final nameKey = ArabicTextNormalizer.compactName(record.name);
        final phoneKey = ArabicTextNormalizer.digits(record.phone).replaceAll(RegExp(r'\D'), '');
        final sameName = nameKey.isNotEmpty &&
            (existingNames.contains(nameKey) || !seenNames.add(nameKey));
        final samePhone = phoneKey.isNotEmpty &&
            (existingPhones.contains(phoneKey) || !seenPhones.add(phoneKey));
        final duplicate = sameName || samePhone;
        final values = [
          record.name,
          record.phone,
          record.address,
          record.balance.toString(),
          record.currency,
        ];
        return PdfImportRow(
          values: values,
          isDuplicate: duplicate,
          duplicateReason: duplicate
              ? (samePhone ? 'رقم الهاتف موجود مسبقاً أو تكرر في الملف' : 'اسم العميل مطابق أو متكرر')
              : null,
          selected: !duplicate && !record.needsReview,
          confidence: record.confidence,
          pageNumber: record.pageNumber,
          warnings: record.warnings,
        );
      }).toList();
      return PdfImportPreview(
        kind: kind,
        rows: rows,
        ignoredLines: result.ignoredLines,
        pageCount: result.pageCount,
        processedPageCount: result.processedPages,
        ocrRequiredPages: result.ocrRequiredPages,
        diagnostics: result.diagnostics,
      );
    }

    if (extracted.text.trim().isEmpty) {
      throw FormatException(
        'لم يتم استخراج نص من ملف ${extracted.format}. '
        'إذا كان PDF مصوراً فصفحات OCR المطلوبة تظهر في تقرير المعاينة.',
      );
    }
    return kind == PdfImportKind.customers
        ? _prepareDelimitedCustomers(extracted.text, extracted.pageCount)
        : _prepareInventory(extracted.text, extracted.pageCount);
  }

  Future<PdfImportPreview> _prepareDelimitedCustomers(String text, int pages) async {
    final existing = await CustomerRepository(
      authorization.database,
      authorization,
    ).search('', includeArchived: true);
    final names = existing.map((c) => ArabicTextNormalizer.compactName(c.name)).toSet();
    final phones = existing.map((c) => (c.phone ?? '').replaceAll(RegExp(r'\D'), '')).toSet();
    final seenNames = <String>{};
    final seenPhones = <String>{};
    final rows = <PdfImportRow>[];
    var ignored = 0;
    for (final raw in text.split(RegExp(r'\r?\n'))) {
      final cells = _split(raw);
      if (cells.length < 2 || _isHeader(raw)) {
        ignored++;
        continue;
      }
      final name = cells.first.trim();
      final phone = cells.length > 1 ? cells[1].trim() : '';
      final balance = cells.length > 2
          ? (ArabicTextNormalizer.parseBalance(cells[2])?.toString() ?? '')
          : '';
      if (name.length < 2 || !RegExp(r'[\u0600-\u06FFa-zA-Z]').hasMatch(name)) {
        ignored++;
        continue;
      }
      final nameKey = ArabicTextNormalizer.compactName(name);
      final phoneKey = phone.replaceAll(RegExp(r'\D'), '');
      final duplicate = names.contains(nameKey) ||
          (nameKey.isNotEmpty && !seenNames.add(nameKey)) ||
          (phoneKey.isNotEmpty && (phones.contains(phoneKey) || !seenPhones.add(phoneKey)));
      rows.add(PdfImportRow(
        values: [name, phone, '', balance, ''],
        isDuplicate: duplicate,
        duplicateReason: duplicate ? 'اسم أو هاتف مكرر' : null,
        selected: !duplicate && balance.isNotEmpty,
        confidence: .55,
        warnings: const ['ملف غير PDF أو لا يحتوي على إحداثيات PDF؛ راجع الحقول قبل الحفظ.'],
      ));
    }
    return PdfImportPreview(
      kind: PdfImportKind.customers,
      rows: rows,
      ignoredLines: ignored,
      pageCount: pages,
      processedPageCount: pages,
    );
  }

  Future<PdfImportPreview> _prepareInventory(String text, int pages) async {
    final existing = await InventoryRepository(
      authorization.database,
      authorization,
    ).list(includeArchived: true, limit: 1000);
    final keys = existing
        .map((item) => '${ArabicTextNormalizer.compactName(item.name)}|${item.code ?? ''}')
        .toSet();
    final seen = <String>{};
    final rows = <PdfImportRow>[];
    var ignored = 0;
    for (final raw in text.split(RegExp(r'\r?\n'))) {
      final columns = _split(raw);
      if (columns.isEmpty || _isHeader(raw)) {
        ignored++;
        continue;
      }
      final name = columns[0];
      if (name.length < 2) { ignored++; continue; }
      final code = columns.length > 1 ? columns[1] : '';
      final key = '${ArabicTextNormalizer.compactName(name)}|$code';
      final duplicate = keys.contains(key) || !seen.add(key);
      rows.add(PdfImportRow(
        values: [
          name,
          code,
          columns.length > 2 ? columns[2] : '',
          columns.length > 3 ? columns[3] : '0',
          columns.length > 4 ? columns[4] : '',
          columns.length > 5 ? columns[5] : '0',
          columns.length > 6 ? columns[6] : '',
        ],
        isDuplicate: duplicate,
        duplicateReason: duplicate ? 'اسم الصنف والكود موجودان مسبقاً' : null,
        selected: !duplicate,
        confidence: .65,
        warnings: const ['راجع حقول الصنف قبل الحفظ.'],
      ));
    }
    return PdfImportPreview(
      kind: PdfImportKind.inventory,
      rows: rows,
      ignoredLines: ignored,
      pageCount: pages,
      processedPageCount: pages,
    );
  }

  Future<PdfImportResult> commit(PdfImportPreview preview) async {
    var imported = 0, failed = 0, duplicates = preview.duplicateCount;
    var balancesImported = 0, balanceFailures = 0;
    if (preview.kind == PdfImportKind.customers) {
      final customers = CustomerRepository(authorization.database, authorization);
      final balances = CustomerBalanceRepository(authorization.database, authorization);
      for (final row in preview.rows.where((r) => r.selected && !r.isDuplicate)) {
        try {
          final customer = await customers.create(CustomerDraft(
            name: row.values[0],
            phone: row.values[1],
            address: row.values[2],
            importSource: 'PDF Smart Import',
          ));
          imported++;
          final amount = ArabicTextNormalizer.parseBalance(row.values[3]);
          if (amount != null && amount != 0) {
            try {
              await balances.updateBalance(
                customerId: customer.id,
                newBalance: amount.toString(),
                reason: 'استيراد رصيد من ملف PDF',
              );
              balancesImported++;
            } catch (_) {
              balanceFailures++;
            }
          }
        } catch (_) {
          failed++;
        }
      }
    } else {
      final repository = InventoryRepository(authorization.database, authorization);
      for (final row in preview.rows.where((r) => r.selected && !r.isDuplicate)) {
        try {
          await repository.create(
            name: row.values[0],
            code: row.values[1],
            size: row.values[2],
            quantity: row.values[3].isEmpty ? '0' : row.values[3],
            unit: row.values[4],
            minimumQuantity: row.values[5].isEmpty ? '0' : row.values[5],
            category: row.values[6],
          );
          imported++;
        } catch (_) {
          failed++;
        }
      }
    }
    return PdfImportResult(
      imported: imported,
      failed: failed,
      duplicatesSkipped: duplicates,
      balancesImported: balancesImported,
      balanceFailures: balanceFailures,
    );
  }

  List<String> _split(String line) {
    final delimiter = line.contains('\t') ? '\t' : line.contains('|') ? '|' : ',';
    final cells = <String>[];
    final current = StringBuffer();
    var quoted = false;
    for (var i = 0; i < line.length; i++) {
      final c = line[i];
      if (c == '"') {
        if (quoted && i + 1 < line.length && line[i + 1] == '"') {
          current.write('"');
          i++;
        } else {
          quoted = !quoted;
        }
      } else if (c == delimiter && !quoted) {
        cells.add(current.toString().trim());
        current.clear();
      } else {
        current.write(c);
      }
    }
    cells.add(current.toString().trim());
    return cells;
  }

  bool _isHeader(String line) {
    final value = ArabicTextNormalizer.normalize(line);
    return ['اسم العميل', 'العميل', 'الرصيد', 'name,phone', 'customer,phone']
        .any((v) => value.startsWith(ArabicTextNormalizer.normalize(v)));
  }
}
