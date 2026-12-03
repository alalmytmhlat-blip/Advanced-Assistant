import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:advanced_assistant/features/pdf_import/data/pdf_smart_import_engine.dart';
import 'package:advanced_assistant/features/pdf_import/data/pdf_duplicate_detector.dart';
import 'package:advanced_assistant/features/pdf_import/data/universal_file_extractor.dart';

import 'pdf_fixture_builder.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

List<PdfTextSpan> characterSpans(
  String value, {
  required double left,
  required double top,
  required int sequenceStart,
  bool rtl = false,
}) {
  final characters = value.runes.map(String.fromCharCode).toList();
  return List.generate(characters.length, (index) {
    final x = rtl
        ? left - index * 8.0
        : left + index * 8.0;
    return PdfTextSpan(
      text: characters[index],
      left: x,
      top: top,
      right: x + 7,
      bottom: top - 12,
      isCharacter: true,
      sequenceIndex: sequenceStart + index,
    );
  });
}

  group('ArabicTextNormalizer', () {
    test('normalizes Arabic and Persian digits without dropping minus sign', () {
      expect(ArabicTextNormalizer.digits('١٢٣٤٥٦٧٨٩٠'), '1234567890');
      expect(ArabicTextNormalizer.digits('۱۲۳'), '123');
      expect(ArabicTextNormalizer.normalize('ﻣﺤﻤﺪ'), 'محمد');
      expect(ArabicTextNormalizer.parseBalance('-١٢٥٬٠٠٠'), -125000);
      expect(
        ArabicTextNormalizer.cleanCustomerName('عبدالله حسن فتيۚܣ-رʈال يمۚܣ'),
        'عبدالله حسن فتي',
      );
    });

    test('recognizes trailing minus and accounting parentheses', () {
      expect(ArabicTextNormalizer.parseBalance('125000-'), -125000);
      expect(ArabicTextNormalizer.parseBalance('(125000)'), -125000);
      expect(ArabicTextNormalizer.parseBalance('125,000.50'), 125000.5);
      expect(ArabicTextNormalizer.parseBalance('0'), 0);
      expect(ArabicTextNormalizer.parseBalance('not-a-number'), isNull);
    });
  });

  group('PdfSmartImportEngine geometry parsing', () {
    const engine = PdfSmartImportEngine();

    test('maps Arabic columns by their page coordinates, not text order', () {
      final page = const PdfPageSnapshot(
        pageNumber: 1,
        text: '',
        spans: [
          PdfTextSpan(text: 'الرصيد', left: 20, top: 750, right: 62, bottom: 738),
          PdfTextSpan(text: 'الهاتف', left: 160, top: 750, right: 200, bottom: 738),
          PdfTextSpan(text: 'اسم العميل', left: 300, top: 750, right: 370, bottom: 738),
          PdfTextSpan(text: '-١٢٥٬٠٠٠', left: 20, top: 728, right: 70, bottom: 716),
          PdfTextSpan(text: '٧٧٧١٢٣٤٥٦', left: 160, top: 728, right: 220, bottom: 716),
          PdfTextSpan(text: 'أحمد محمد', left: 300, top: 728, right: 370, bottom: 716),
        ],
      );
      final result = engine.parse([page]);
      expect(result.processedPages, 1);
      expect(result.records, hasLength(1));
      expect(result.records.single.name, 'أحمد محمد');
      expect(result.records.single.phone, '777123456');
      expect(result.records.single.balance, -125000);
      expect(result.records.single.confidence, greaterThan(.9));
    });

    test('keeps RTL word order inside a name cell while mapping columns', () {
      final page = const PdfPageSnapshot(
        pageNumber: 1,
        text: '',
        spans: [
          PdfTextSpan(text: 'الرصيد', left: 20, top: 750, right: 62, bottom: 738),
          PdfTextSpan(text: 'الهاتف', left: 160, top: 750, right: 200, bottom: 738),
          PdfTextSpan(text: 'اسم العميل', left: 300, top: 750, right: 370, bottom: 738),
          PdfTextSpan(text: '-١٢٥٬٠٠٠', left: 20, top: 728, right: 70, bottom: 716),
          PdfTextSpan(text: '٧٧٧١٢٣٤٥٦', left: 160, top: 728, right: 220, bottom: 716),
          PdfTextSpan(text: 'أحمد', left: 300, top: 728, right: 330, bottom: 716),
          PdfTextSpan(text: 'محمد', left: 338, top: 728, right: 370, bottom: 716),
        ],
      );
      final result = engine.parse([page]);
      expect(result.records.single.name, 'محمد أحمد');
    });

    test('reconstructs Arabic cells from per-character PDFium rectangles', () {
      final spans = <PdfTextSpan>[
        ...characterSpans('العملة', left: 20, top: 750, sequenceStart: 0, rtl: true),
        ...characterSpans('لك', left: 150, top: 750, sequenceStart: 10, rtl: true),
        ...characterSpans('عليك', left: 260, top: 750, sequenceStart: 20, rtl: true),
        ...characterSpans('الاسم', left: 480, top: 750, sequenceStart: 30, rtl: true),
        ...characterSpans('ريال يمني', left: 20, top: 728, sequenceStart: 40, rtl: true),
        ...characterSpans('119,467.5', left: 120, top: 728, sequenceStart: 60),
        ...characterSpans('0', left: 260, top: 728, sequenceStart: 80),
        ...characterSpans('سليمان مساوى / مؤقت', left: 520, top: 728, sequenceStart: 90, rtl: true),
      ];
      final result = engine.parse([
        PdfPageSnapshot(pageNumber: 1, text: '', spans: spans),
      ]);
      expect(result.records, hasLength(1));
      expect(result.records.single.name, 'سليمان مساوى / مؤقت');
      expect(result.records.single.balance, 119467.5);
      expect(result.records.single.currency, 'ريال يمني');
    });

    test('recognizes the real ledger header الحساب | الرصيد | العملة and YER rows', () {
      final page = const PdfPageSnapshot(
        pageNumber: 1,
        text: '',
        spans: [
          // Left-to-right page geometry: currency, balance, account.
          PdfTextSpan(text: 'العملة', left: 20, top: 750, right: 70, bottom: 738),
          PdfTextSpan(text: 'الرصيد', left: 240, top: 750, right: 290, bottom: 738),
          PdfTextSpan(text: 'الحساب', left: 500, top: 750, right: 560, bottom: 738),
          PdfTextSpan(text: 'YER', left: 20, top: 728, right: 55, bottom: 716),
          PdfTextSpan(text: '200.00', left: 240, top: 728, right: 290, bottom: 716),
          PdfTextSpan(text: 'أحمد علي - ريال يمني', left: 430, top: 728, right: 560, bottom: 716),
          PdfTextSpan(text: 'YER', left: 20, top: 706, right: 55, bottom: 694),
          PdfTextSpan(text: '-40.00', left: 240, top: 706, right: 290, bottom: 694),
          PdfTextSpan(text: 'محمد صالح - ريال يمني', left: 430, top: 706, right: 560, bottom: 694),
        ],
      );
      final result = engine.parse([page]);
      expect(result.records, hasLength(2));
      expect(result.records[0].name, 'أحمد علي');
      expect(result.records[0].balance, 200);
      expect(result.records[0].currency, 'YER');
      expect(result.records[1].name, 'محمد صالح');
      expect(result.records[1].balance, -40);
      expect(result.records[1].currency, 'YER');
      expect(result.records.every((row) => row.confidence > .9), isTrue);
    });

    test('redetects a different column order on a later page', () {
      final first = const PdfPageSnapshot(pageNumber: 1, text: '''
اسم العميل | الهاتف | الرصيد
أحمد محمد | 777123456 | -125000
''');
      final second = const PdfPageSnapshot(pageNumber: 2, text: '''
الرصيد | اسم العميل | الهاتف
2500 | سالم علي | 777222333
''');
      final result = engine.parse([first, second]);
      expect(result.records, hasLength(2));
      expect(result.records[0].name, 'أحمد محمد');
      expect(result.records[0].balance, -125000);
      expect(result.records[1].name, 'سالم علي');
      expect(result.records[1].phone, '777222333');
      expect(result.records[1].balance, 2500);
    });

    test('does not parse numeric address or masthead text as customers', () {
      final result = engine.parse([
        const PdfPageSnapshot(
          pageNumber: 1,
          text: '''
اسم المتجر | كيلو | 38 | طريق رئيسي
العملة | لك | عليك | الاسم
ريال يمني | 0 | 500 | أحمد سالم
''',
        ),
      ]);
      expect(result.records, hasLength(1));
      expect(result.records.single.name, 'أحمد سالم');
      expect(result.records.single.balance, -500);
    });

    test('maps separate عليك and لك columns to a signed net balance', () {
      final result = engine.parse([
        const PdfPageSnapshot(
          pageNumber: 1,
          text: '''
العملة | لك | عليك | الاسم
ريال يمني | 119,467.5 | 0 | سليمان مساوى / مؤقت
ريال يمني | 0 | 90,140 | سليمان مساوى / نقدي
''',
        ),
      ]);
      expect(result.records, hasLength(2));
      expect(result.records[0].name, 'سليمان مساوى / مؤقت');
      expect(result.records[0].balance, 119467.5);
      expect(result.records[0].currency, 'ريال يمني');
      expect(result.records[1].balance, -90140);
    });

    test('does not import page footer totals as a customer', () {
      final result = engine.parse([
        const PdfPageSnapshot(
          pageNumber: 55,
          text: '''
العملة | لك | عليك | الاسم
ريال يمني | 1,326,551.0 | 6,327,299 | إجمالي العمليات
ريال يمني | 5,000,747.933 | | الإجمالي - عليك
''',
        ),
      ]);
      expect(result.records, isEmpty);
    });

    test('restores reversed Arabic only when the detected header proves it', () {
      final result = engine.parse([
        const PdfPageSnapshot(
          pageNumber: 1,
          text: '''
ليمعلا | ديصرلا
دمحأ | 100-
''',
        ),
      ]);
      expect(result.records, hasLength(1));
      expect(result.records.single.name, 'أحمد');
      expect(result.records.single.balance, -100);
    });

    test('does not invent records for image-only pages', () {
      final result = engine.parse([
        const PdfPageSnapshot(pageNumber: 1, text: ''),
      ]);
      expect(result.records, isEmpty);
      expect(result.ocrRequiredPages, [1]);
      expect(result.requiresOcr, isTrue);
      expect(result.diagnostics.single, contains('تحتاج OCR'));
    });

    test('ignores report totals and page number noise', () {
      final result = engine.parse([
        const PdfPageSnapshot(pageNumber: 1, text: '''
اسم العميل | الهاتف | الرصيد
أحمد محمد | 777123456 | -125000
الإجمالي | | -125000
1
'''),
      ]);
      expect(result.records, hasLength(1));
      expect(result.records.single.name, 'أحمد محمد');
    });
  });

  group('PdfDuplicateDetector', () {
    const detector = PdfDuplicateDetector();
    test('detects exact normalized name and phone duplicates', () {
      final records = [
        const PdfImportRecord(name: 'أحمد محمد', phone: '777123456', balance: -10, pageNumber: 1, confidence: .95),
        const PdfImportRecord(name: 'سالم علي', phone: '777222333', balance: 20, pageNumber: 1, confidence: .95),
      ];
      final result = detector.assess(
        incoming: records,
        existing: const [(name: 'احمد  محمد', phone: '777000000')],
      );
      expect(result[0].isExactDuplicate, isTrue);
      expect(result[1].isExactDuplicate, isFalse);
    });

    test('marks near names for human review without auto-merging', () {
      final records = [
        const PdfImportRecord(name: 'عبدالرحمن محمد', phone: '', balance: -5, pageNumber: 1, confidence: .9),
      ];
      final result = detector.assess(
        incoming: records,
        existing: const [(name: 'عبدالرحمن محمذ', phone: '')],
      );
      expect(result.single.isExactDuplicate, isFalse);
      // Arabic letters can differ enough to remain a non-match; exact and fuzzy
      // detection are separately surfaced and no merge operation exists.
      expect(result.single.isPossibleDuplicate, isTrue);
    });

    test('detects the same customer repeated on separate pages', () {
      final records = [
        const PdfImportRecord(name: 'سالم علي', phone: '777111222', balance: -1, pageNumber: 1, confidence: .9),
        const PdfImportRecord(name: 'عميل آخر', phone: '777111222', balance: -2, pageNumber: 2, confidence: .9),
      ];
      final result = detector.assess(incoming: records, existing: const []);
      expect(result[0].isExactDuplicate, isFalse);
      expect(result[1].isExactDuplicate, isTrue);
    });
  });

  test('extracts Arabic names, Hindi digits and trailing negative from an actual PDF file', () async {
    final pluginDirectory = await Directory.systemTemp.createTemp('pdfrx-arabic-plugin-');
    final directory = await Directory.systemTemp.createTemp('pdfrx-arabic-fixture-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => pluginDirectory.path,
    );
    try {
      final file = File('${directory.path}/arabic_customers.pdf');
      await file.writeAsBytes(await buildSyntheticArabicPdf([
        'اسم العميل | الهاتف | الرصيد',
        'أحمد محمد | ٧٧٧١٢٣٤٥٦ | ١٢٥٬٠٠٠-',
      ]));
      final extracted = await UniversalFileExtractor().extract(file);
      expect(extracted.format, 'PDF');
      expect(extracted.pageCount, 1);
      expect(extracted.text.trim(), isNotEmpty);
      final result = const PdfSmartImportEngine().parse(extracted.pdfPages);
      expect(result.records, hasLength(1));
      expect(result.records.single.name, 'أحمد محمد');
      expect(result.records.single.phone, '777123456');
      expect(result.records.single.balance, -125000);
    } finally {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        null,
      );
      await directory.delete(recursive: true);
      await pluginDirectory.delete(recursive: true);
    }
  });

  test('imports the actual three-column name, signed balance and currency PDF', () async {
    final pluginDirectory = await Directory.systemTemp.createTemp('pdfrx-three-column-plugin-');
    final directory = await Directory.systemTemp.createTemp('pdfrx-three-column-fixture-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => pluginDirectory.path,
    );
    try {
      final file = File('${directory.path}/three_column_customers.pdf');
      await file.writeAsBytes(await buildSyntheticArabicPdf([
        'الاسم | الرصيد | العملة',
        'احمد علي | 500 | YER',
        'محمد صالح | -250 | YER',
        'سالم حسن | ١٬٢٥٠- | YER',
      ]));
      final extracted = await UniversalFileExtractor().extract(file);
      expect(extracted.format, 'PDF');
      expect(extracted.pageCount, 1);
      final result = const PdfSmartImportEngine().parse(extracted.pdfPages);
      expect(result.records, hasLength(3));
      expect(result.records[0].name, 'احمد علي');
      expect(result.records[0].balance, 500);
      expect(result.records[0].currency, 'YER');
      expect(result.records[1].name, 'محمد صالح');
      expect(result.records[1].balance, -250);
      expect(result.records[1].currency, 'YER');
      expect(result.records[2].balance, -1250);
      expect(result.records[2].currency, 'YER');
    } finally {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        null,
      );
      await directory.delete(recursive: true);
      await pluginDirectory.delete(recursive: true);
    }
  });

  test('extracts net balances from actual Arabic PDF debit and credit columns', () async {
    final pluginDirectory = await Directory.systemTemp.createTemp('pdfrx-ledger-plugin-');
    final directory = await Directory.systemTemp.createTemp('pdfrx-ledger-fixture-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => pluginDirectory.path,
    );
    try {
      final file = File('${directory.path}/arabic_ledger.pdf');
      await file.writeAsBytes(await buildSyntheticArabicPdf([
        'العملة | لك | عليك | الاسم',
        'ريال يمني | 119,467.5 | 0 | سليمان سالم',
        'ريال يمني | 0 | 90,140 | سالم علي',
      ]));
      final extracted = await UniversalFileExtractor().extract(file);
      final result = const PdfSmartImportEngine().parse(extracted.pdfPages);
      expect(result.records, hasLength(2));
      expect(result.records[0].name, 'سليمان سالم');
      expect(result.records[0].currency, 'ريال يمني');
      expect(result.records[0].balance, 119467.5);
      expect(result.records[1].name, 'سالم علي');
      expect(result.records[1].balance, -90140);
    } finally {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        null,
      );
      await directory.delete(recursive: true);
      await pluginDirectory.delete(recursive: true);
    }
  });

  test('recognizes an actual image-only PDF as OCR-required, not empty data', () async {
    final pluginDirectory = await Directory.systemTemp.createTemp('pdfrx-image-plugin-');
    final directory = await Directory.systemTemp.createTemp('pdfrx-image-fixture-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => pluginDirectory.path,
    );
    try {
      final file = File('${directory.path}/image_only.pdf');
      await file.writeAsBytes(await buildSyntheticImageOnlyPdf());
      final extracted = await UniversalFileExtractor().extract(file);
      expect(extracted.format, 'PDF');
      expect(extracted.pageCount, 1);
      final result = const PdfSmartImportEngine().parse(extracted.pdfPages);
      expect(result.records, isEmpty);
      expect(result.ocrRequiredPages, [1]);
      expect(result.requiresOcr, isTrue);
    } finally {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        null,
      );
      await directory.delete(recursive: true);
      await pluginDirectory.delete(recursive: true);
    }
  });

  test('creates and extracts an actual synthetic PDF file', () async {
    final pluginDirectory = await Directory.systemTemp.createTemp('pdfrx-plugin-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => pluginDirectory.path,
    );

    final directory = await Directory.systemTemp.createTemp('smart-pdf-fixture-');
    try {
      final file = File('${directory.path}/synthetic_customers.pdf');
      await file.writeAsBytes(await buildSyntheticPdf([
        'Customer Name | Phone | Balance',
        'Ali Ahmed | 777123456 | -125000',
        'Salem Ali | 777222333 | 2500',
      ]));
      expect(await file.length(), greaterThan(100));
      final extracted = await UniversalFileExtractor().extract(file);
      expect(extracted.format, 'PDF');
      expect(extracted.pageCount, 1);
      expect(extracted.text, contains('Customer Name'));
      final parsed = const PdfSmartImportEngine().parse(extracted.pdfPages);
      expect(parsed.records, hasLength(2));
      expect(parsed.records.first.name, 'Ali Ahmed');
      expect(parsed.records.first.balance, -125000);
    } finally {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        null,
      );
      await directory.delete(recursive: true);
      await pluginDirectory.delete(recursive: true);
    }
  });
}
