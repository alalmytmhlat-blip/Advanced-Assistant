// ignore_for_file: deprecated_member_use, curly_braces_in_flow_control_structures
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart';
import '../../../core/auth/auth_service.dart';
import '../../../core/auth/authorization_service.dart';
import '../data/pdf_import_service.dart';
import '../data/universal_file_extractor.dart';

class PdfImportPage extends StatefulWidget {
  const PdfImportPage({super.key, required this.database, required this.authService});
  final Database database;
  final AuthService authService;
  @override
  State<PdfImportPage> createState() => _PdfImportPageState();
}

class _PdfImportPageState extends State<PdfImportPage> {
  late final PdfImportService _service;
  PdfImportKind _kind = PdfImportKind.customers;
  PdfImportPreview? _preview;
  String? _fileName;
  String? _message;
  bool _working = false;

  @override
  void initState() {
    super.initState();
    _service = PdfImportService(
      AuthorizationService(widget.database, widget.authService),
    );
  }

  Future<void> _pick() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: UniversalFileExtractor.supportedExtensions.toList(),
    );
    if (result == null || result.files.isEmpty || !mounted) return;
    final path = result.files.single.path;
    if (path == null) {
      setState(() => _message = 'تعذر الوصول إلى مسار الملف المحدد');
      return;
    }
    setState(() {
      _working = true;
      _preview = null;
      _message = null;
      _fileName = result.files.single.name;
    });
    try {
      final preview = await _service.prepare(File(path), _kind);
      if (mounted) setState(() { _preview = preview; _working = false; });
    } catch (e) {
      if (mounted) setState(() { _message = e.toString(); _working = false; });
    }
  }

  void _replaceRow(int index, PdfImportRow row) {
    final preview = _preview;
    if (preview == null) return;
    final rows = [...preview.rows];
    rows[index] = row;
    setState(() => _preview = PdfImportPreview(
      kind: preview.kind,
      rows: rows,
      ignoredLines: preview.ignoredLines,
      pageCount: preview.pageCount,
      processedPageCount: preview.processedPageCount,
      ocrRequiredPages: preview.ocrRequiredPages,
      diagnostics: preview.diagnostics,
    ));
  }

  void _toggle(int index, bool selected) {
    final row = _preview!.rows[index];
    _replaceRow(index, row.copyWith(selected: selected));
  }

  void _removeRow(int index) {
    final preview = _preview;
    if (preview == null) return;
    final rows = [...preview.rows]..removeAt(index);
    setState(() => _preview = PdfImportPreview(
      kind: preview.kind,
      rows: rows,
      ignoredLines: preview.ignoredLines + 1,
      pageCount: preview.pageCount,
      processedPageCount: preview.processedPageCount,
      ocrRequiredPages: preview.ocrRequiredPages,
      diagnostics: preview.diagnostics,
    ));
  }

  void _edit(int rowIndex, int fieldIndex, String value) {
    final row = _preview!.rows[rowIndex];
    final values = [...row.values];
    values[fieldIndex] = value;
    _replaceRow(rowIndex, row.copyWith(values: values));
  }

  void _toggleAll(bool selected) {
    final preview = _preview;
    if (preview == null) return;
    final rows = preview.rows.map((row) => row.copyWith(
      selected: selected,
    )).toList();
    setState(() => _preview = PdfImportPreview(
      kind: preview.kind,
      rows: rows,
      ignoredLines: preview.ignoredLines,
      pageCount: preview.pageCount,
      processedPageCount: preview.processedPageCount,
      ocrRequiredPages: preview.ocrRequiredPages,
      diagnostics: preview.diagnostics,
    ));
  }

  Future<void> _commit() async {
    final preview = _preview;
    if (preview == null || preview.selectedCount == 0) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('اعتماد الاستيراد'),
        content: Text(
          'سيتم حفظ ${preview.selectedCount} سجلًا محددًا. '
          'المكرر لن يدمج تلقائياً، والصفحات التي تحتاج OCR لن تُحتسب كسجلات مستوردة.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('مراجعة')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('اعتماد')),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() { _working = true; _message = null; });
    try {
      final result = await _service.commit(preview);
      if (mounted) setState(() {
        _message = 'تم حفظ العملاء: ${result.imported} • الأرصدة المحفوظة: ${result.balancesImported} • '
            'تعذر حفظ العميل: ${result.failed} • تعذر حفظ الرصيد: ${result.balanceFailures} • '
            'المكرر المتجاوز: ${result.duplicatesSkipped}';
        _preview = null;
        _working = false;
      });
    } catch (e) {
      if (mounted) setState(() { _message = 'فشل الاستيراد: $e'; _working = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    final beforeRows = <Widget>[
      const Card(
        child: Padding(
          padding: EdgeInsets.all(14),
          child: Text(
            'محرك PDF يقرأ النص وإحداثيات كل حرف لإعادة بناء الصفوف والأعمدة، '
            'ويكتشف ترتيب العناوين في كل صفحة. الصفحات المصورة التي لا تحتوي نصاً '
            'تظهر بوضوح كصفحات تحتاج OCR أو مراجعة صورة، ولا تُحتسب كسجلات مستوردة.',
          ),
        ),
      ),
      const SizedBox(height: 12),
      SegmentedButton<PdfImportKind>(
        segments: const [
          ButtonSegment(value: PdfImportKind.customers, label: Text('العملاء')),
          ButtonSegment(value: PdfImportKind.inventory, label: Text('الأصناف')),
        ],
        selected: {_kind},
        onSelectionChanged: (value) => setState(() {
          _kind = value.first;
          _preview = null;
          _fileName = null;
          _message = null;
        }),
      ),
      const SizedBox(height: 12),
      FilledButton.icon(
        onPressed: _working ? null : _pick,
        icon: const Icon(Icons.file_open),
        label: const Text('اختيار ملف للاستيراد'),
      ),
      if (_fileName != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text('الملف: $_fileName'),
        ),
      if (_working)
        const Padding(
          padding: EdgeInsets.all(20),
          child: Center(child: CircularProgressIndicator()),
        ),
      if (_message != null)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Text(_message!),
          ),
        ),
      if (preview != null) ...[
        const SizedBox(height: 12),
        _summaryCard(preview),
        if (preview.ocrRequiredPages.isNotEmpty)
          Card(
            color: Theme.of(context).colorScheme.errorContainer,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                'تحتاج هذه الصفحات إلى OCR عربي أو مراجعة صورة الصفحة: '
                '${preview.ocrRequiredPages.join('، ')}. '
                'لم يتم احتسابها كبيانات مستوردة.',
              ),
            ),
          ),
        if (preview.diagnostics.isNotEmpty)
          ExpansionTile(
            title: const Text('تفاصيل الصفحات والملاحظات'),
            children: preview.diagnostics
                .map((line) => ListTile(dense: true, title: Text(line)))
                .toList(),
          ),
        Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(children: [
              Expanded(child: Text('تم تحديد ${preview.selectedCount} من ${preview.rows.length} سجل', style: const TextStyle(fontWeight: FontWeight.w700))),
              TextButton.icon(onPressed: () => _toggleAll(true), icon: const Icon(Icons.select_all), label: const Text('تحديد الجميع')),
              TextButton(onPressed: () => _toggleAll(false), child: const Text('إلغاء')),
            ]),
          ),
        ),
      ],
    ];
    final afterRows = <Widget>[];
    final rowCount = preview?.rows.length ?? 0;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('استيراد البيانات'),
          backgroundColor: Theme.of(context).colorScheme.surface,
          surfaceTintColor: Colors.transparent,
          titleTextStyle: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800, color: Theme.of(context).colorScheme.onSurface),
        ),
        body: ListView.builder(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 28),
          itemCount: beforeRows.length + rowCount + afterRows.length,
          itemBuilder: (context, index) {
            if (index < beforeRows.length) return beforeRows[index];
            final rowIndex = index - beforeRows.length;
            if (rowIndex < rowCount) {
              return _recordCard(rowIndex, preview!.rows[rowIndex]);
            }
            return afterRows[rowIndex - rowCount];
          },
        ),
      ),
    );
  }

  Widget _summaryCard(PdfImportPreview preview) => Card(
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text('معاينة الاستيراد', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800))),
          FilledButton.icon(
            onPressed: _working || preview.selectedCount == 0 ? null : _commit,
            icon: const Icon(Icons.arrow_forward_rounded, size: 18),
            label: const Text('متابعة'),
          ),
        ]),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          _metric('الصفحات', '${preview.pageCount}'),
          _metric('تمت معالجتها', '${preview.processedPageCount}'),
          _metric('السجلات', '${preview.rows.length}'),
          _metric('تطابق مؤكد', '${preview.duplicateCount}'),
          _metric('تطابق محتمل', '${preview.possibleDuplicateCount}'),
          _metric('للمراجعة', '${preview.reviewCount}'),
          _metric('صفحات OCR', '${preview.ocrRequiredPages.length}'),
          _metric('أسطر متجاهلة', '${preview.ignoredLines}'),
          _metric('محدد للحفظ', '${preview.selectedCount}'),
        ]),
        const SizedBox(height: 8),
        const Text('راجع الحقول قبل الاعتماد. السالب يعني أن على العميل مبلغاً للمتجر، والموجب يعني أن للعميل رصيداً لدى المتجر.'),
      ]),
    ),
  );

  Widget _metric(String label, String value) => Chip(
    label: Text('$label: $value'),
    visualDensity: VisualDensity.compact,
  );

  Widget _recordCard(int index, PdfImportRow row) {
    final labels = _preview!.kind == PdfImportKind.customers
        ? const ['اسم العميل', 'الهاتف', 'العنوان', 'الرصيد الصافي (لك - عليك)', 'العملة']
        : const ['اسم الصنف', 'الكود', 'المقاس', 'الكمية', 'الوحدة', 'حد التنبيه', 'الفئة'];
    final color = row.isDuplicate
        ? Theme.of(context).colorScheme.errorContainer
        : row.possibleDuplicate
            ? Theme.of(context).colorScheme.tertiaryContainer
            : row.confidence >= .82
            ? Theme.of(context).colorScheme.surfaceContainerHighest
            : Theme.of(context).colorScheme.tertiaryContainer;
    return Card(
      key: ValueKey('pdf-record-$index'),
      color: color,
      child: ExpansionTile(
        leading: row.isDuplicate
            ? const Icon(Icons.content_copy)
            : row.possibleDuplicate
                ? const Icon(Icons.find_in_page_outlined)
                : Icon(row.confidence >= .82 ? Icons.verified_outlined : Icons.rate_review_outlined),
        title: Text(row.values.first.isEmpty ? 'سجل بلا اسم' : row.values.first),
        trailing: IconButton(
          tooltip: 'استبعاد السجل من الاستيراد',
          onPressed: () => _removeRow(index),
          icon: const Icon(Icons.delete_outline),
        ),
        subtitle: Text(
          'صفحة ${row.pageNumber} • ثقة ${(row.confidence * 100).round()}%'
          '${row.isDuplicate ? ' • ${row.duplicateReason}' : row.possibleDuplicate ? ' • تطابق محتمل يحتاج مراجعتك' : ''}',
        ),
        children: [
          CheckboxListTile(
            value: row.selected,
            onChanged: (value) => _toggle(index, value ?? false),
            title: Text(row.isDuplicate
                ? 'استيراد كسجل مستقل رغم وجود تطابق'
                : row.possibleDuplicate
                    ? 'تأكيد استيراد هذا التطابق المحتمل'
                    : 'تحديد هذا السجل للحفظ'),
          ),
          if (row.warnings.isNotEmpty) Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Text(row.warnings.join('\n')),
          ),
          ...List.generate(row.values.length, (field) => Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
            child: TextFormField(
              key: ValueKey('pdf-row-$index-field-$field'),
              initialValue: row.values[field],
              decoration: InputDecoration(labelText: field < labels.length ? labels[field] : 'حقل ${field + 1}'),
              textDirection: TextDirection.rtl,
              onChanged: (value) => _edit(index, field, value),
            ),
          )),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}
