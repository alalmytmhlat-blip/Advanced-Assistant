import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Writes a small, standards-compliant, text-based PDF fixture using PDF 1.4.
Future<List<int>> buildSyntheticPdf(List<String> lines) async {
  final commands = StringBuffer('BT /F1 11 Tf 40 760 Td\n');
  for (var i = 0; i < lines.length; i++) {
    if (i > 0) commands.write('0 -22 Td\n');
    commands.write('(${_escapePdfString(lines[i])}) Tj\n');
  }
  commands.write('ET');
  final stream = commands.toString();
  final streamBytes = ascii.encode(stream);
  final objects = <String>[
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
    '<< /Length ${streamBytes.length} >>\nstream\n$stream\nendstream',
  ];
  final output = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[0];
  for (var i = 0; i < objects.length; i++) {
    offsets.add(ascii.encode(output.toString()).length);
    output.write('${i + 1} 0 obj\n${objects[i]}\nendobj\n');
  }
  final xrefOffset = ascii.encode(output.toString()).length;
  output.write('xref\n0 ${objects.length + 1}\n');
  output.write('0000000000 65535 f \n');
  for (final offset in offsets.skip(1)) {
    output.write('${offset.toString().padLeft(10, '0')} 00000 n \n');
  }
  output.write('trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\n');
  output.write('startxref\n$xrefOffset\n%%EOF');
  return ascii.encode(output.toString());
}

String _escapePdfString(String value) => value
    .replaceAll('\\', '\\\\')
    .replaceAll('(', '\\(')
    .replaceAll(')', '\\)');


/// Builds a text-layer PDF with Arabic Unicode mappings and real PDF text operators.
/// The fixture uses an Identity-H Type0 font and a ToUnicode CMap so PDFium can
/// extract Arabic code points even when no host font is embedded.
Future<List<int>> buildSyntheticArabicPdf(List<String> lines) async {
  final codePoints = <int>{};
  for (final line in lines) {
    codePoints.addAll(line.runes);
  }
  final cmap = StringBuffer()
    ..write('/CIDInit /ProcSet findresource begin\n')
    ..write('12 dict begin\nbegincmap\n')
    ..write('/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def\n')
    ..write('/CMapName /Adobe-Identity-UCS def\n/CMapType 2 def\n')
    ..write('1 begincodespacerange\n<0000> <FFFF>\nendcodespacerange\n')
    ..write('${codePoints.length} beginbfchar\n');
  for (final cp in codePoints) {
    final hex = cp.toRadixString(16).padLeft(4, '0').toUpperCase();
    cmap.write('<$hex> <$hex>\n');
  }
  cmap.write('endbfchar\nendcmap\nCMapName currentdict /CMap defineresource pop\nend\nend');
  final cmapBytes = ascii.encode(cmap.toString());

  final content = StringBuffer('BT /F1 10 Tf 30 760 Td\n');
  for (var i = 0; i < lines.length; i++) {
    if (i > 0) content.write('0 -24 Td\n');
    final hex = lines[i].runes
        .map((cp) => cp.toRadixString(16).padLeft(4, '0').toUpperCase())
        .join();
    content.write('<$hex> Tj\n');
  }
  content.write('ET');
  final contentBytes = ascii.encode(content.toString());

  final objects = <List<int>>[
    ascii.encode('<< /Type /Catalog /Pages 2 0 R >>'),
    ascii.encode('<< /Type /Pages /Kids [3 0 R] /Count 1 >>'),
    ascii.encode(
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] '
      '/Resources << /Font << /F1 4 0 R >> >> /Contents 8 0 R >>',
    ),
    ascii.encode(
      '<< /Type /Font /Subtype /Type0 /BaseFont /Arial '
      '/Encoding /Identity-H /DescendantFonts [5 0 R] /ToUnicode 7 0 R >>',
    ),
    ascii.encode(
      '<< /Type /Font /Subtype /CIDFontType2 /BaseFont /Arial '
      '/CIDSystemInfo << /Registry (Adobe) /Ordering (Identity) /Supplement 0 >> '
      '/FontDescriptor 6 0 R /DW 1000 /CIDToGIDMap /Identity >>',
    ),
    ascii.encode(
      '<< /Type /FontDescriptor /FontName /Arial /Flags 4 '
      '/FontBBox [0 -200 1000 900] /ItalicAngle 0 /Ascent 800 '
      '/Descent -200 /CapHeight 700 /StemV 80 >>',
    ),
    ascii.encode('<< /Length ${cmapBytes.length} >>\nstream\n')
      ..addAll(cmapBytes)
      ..addAll(ascii.encode('\nendstream')),
    ascii.encode('<< /Length ${contentBytes.length} >>\nstream\n')
      ..addAll(contentBytes)
      ..addAll(ascii.encode('\nendstream')),
  ];

  final output = BytesBuilder();
  var length = 0;
  void append(List<int> bytes) {
    output.add(bytes);
    length += bytes.length;
  }
  append(ascii.encode('%PDF-1.4\n'));
  final offsets = <int>[0];
  for (var i = 0; i < objects.length; i++) {
    offsets.add(length);
    append(ascii.encode('${i + 1} 0 obj\n'));
    append(objects[i]);
    append(ascii.encode('\nendobj\n'));
  }
  final xrefOffset = length;
  final xref = StringBuffer('xref\n0 ${objects.length + 1}\n')
    ..write('0000000000 65535 f \n');
  for (final offset in offsets.skip(1)) {
    xref.write('${offset.toString().padLeft(10, '0')} 00000 n \n');
  }
  xref.write('trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\n');
  xref.write('startxref\n$xrefOffset\n%%EOF');
  append(ascii.encode(xref.toString()));
  return output.takeBytes();
}

/// Builds a valid PDF containing a raster image and no text layer.
Future<List<int>> buildSyntheticImageOnlyPdf() async {
  final imageBytes = ZLibCodec().encode([255, 255, 255]);
  final imageStream = <int>[
    ...ascii.encode(
      '<< /Type /XObject /Subtype /Image /Width 1 /Height 1 '
      '/ColorSpace /DeviceRGB /BitsPerComponent 8 '
      '/Filter /FlateDecode /Length ${imageBytes.length} >>\nstream\n',
    ),
    ...imageBytes,
    ...ascii.encode('\nendstream'),
  ];
  final contentStream = 'q 100 0 0 100 50 600 cm /Im1 Do Q';
  final contentBytes = ascii.encode(contentStream);
  final objects = <List<int>>[
    ascii.encode('<< /Type /Catalog /Pages 2 0 R >>'),
    ascii.encode('<< /Type /Pages /Kids [3 0 R] /Count 1 >>'),
    ascii.encode(
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] '
      '/Resources << /XObject << /Im1 4 0 R >> >> /Contents 5 0 R >>',
    ),
    imageStream,
    ascii.encode('<< /Length ${contentBytes.length} >>\nstream\n$contentStream\nendstream'),
  ];

  final output = BytesBuilder();
  var outputLength = 0;
  void append(List<int> bytes) {
    output.add(bytes);
    outputLength += bytes.length;
  }
  append(ascii.encode('%PDF-1.4\n'));
  final offsets = <int>[0];
  for (var i = 0; i < objects.length; i++) {
    offsets.add(outputLength);
    append(ascii.encode('${i + 1} 0 obj\n'));
    append(objects[i]);
    append(ascii.encode('\nendobj\n'));
  }
  final xrefOffset = outputLength;
  final xref = StringBuffer('xref\n0 ${objects.length + 1}\n');
  xref.write('0000000000 65535 f \n');
  for (final offset in offsets.skip(1)) {
    xref.write('${offset.toString().padLeft(10, '0')} 00000 n \n');
  }
  xref.write('trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\n');
  xref.write('startxref\n$xrefOffset\n%%EOF');
  append(ascii.encode(xref.toString()));
  return output.takeBytes();
}
