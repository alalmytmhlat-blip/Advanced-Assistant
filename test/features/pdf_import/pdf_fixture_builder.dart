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


/// Builds a genuine text-layer Arabic PDF using a compact Type3 font and ToUnicode map.
/// Glyphs are simple vector blocks: visual typography is irrelevant to the extraction test.
Future<List<int>> buildSyntheticArabicPdf(List<String> lines) async {
  final codePoints = <int>{};
  for (final line in lines) {
    codePoints.addAll(line.runes);
  }
  final orderedCodePoints = codePoints.toList()..sort();
  if (orderedCodePoints.length > 255) {
    throw ArgumentError('Synthetic Type3 fixture supports at most 255 distinct characters');
  }
  final codeFor = <int, int>{
    for (var i = 0; i < orderedCodePoints.length; i++) orderedCodePoints[i]: i,
  };

  final cmap = StringBuffer()
    ..write('/CIDInit /ProcSet findresource begin\n')
    ..write('12 dict begin\nbegincmap\n')
    ..write('/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def\n')
    ..write('/CMapName /Adobe-Identity-UCS def\n/CMapType 2 def\n')
    ..write('1 begincodespacerange\n<00> <FF>\nendcodespacerange\n')
    ..write('${orderedCodePoints.length} beginbfchar\n');
  for (var i = 0; i < orderedCodePoints.length; i++) {
    final source = i.toRadixString(16).padLeft(2, '0').toUpperCase();
    final target = orderedCodePoints[i].toRadixString(16).padLeft(4, '0').toUpperCase();
    cmap.write('<$source> <$target>\n');
  }
  cmap.write('endbfchar\nendcmap\nCMapName currentdict /CMap defineresource pop\nend\nend');
  final cmapBytes = ascii.encode(cmap.toString());

  final content = StringBuffer();
  for (var i = 0; i < lines.length; i++) {
    final y = 760 - i * 28;
    final hex = lines[i].runes.map((cp) {
      return codeFor[cp]!.toRadixString(16).padLeft(2, '0').toUpperCase();
    }).join();
    content.write('BT /F1 10 Tf 30 $y Td <$hex> Tj ET\n');
  }
  final contentBytes = ascii.encode(content.toString());

  final glyphNames = List.generate(orderedCodePoints.length, (i) => '/g$i');
  final charProcs = StringBuffer('<< ');
  for (var i = 0; i < glyphNames.length; i++) {
    charProcs.write('${glyphNames[i]} ${7 + i} 0 R ');
  }
  charProcs.write('>>');
  final differences = '0 ${glyphNames.join(' ')}';
  final widths = List.filled(orderedCodePoints.length, '600').join(' ');
  final font = ascii.encode(
    '<< /Type /Font /Subtype /Type3 /Name /F1 '
    '/FontBBox [0 0 600 700] /FontMatrix [0.001 0 0 0.001 0 0] '
    '/CharProcs $charProcs /Encoding << /Type /Encoding /Differences [$differences] >> '
    '/FirstChar 0 /LastChar ${orderedCodePoints.length - 1} '
    '/Widths [$widths] /Resources << >> /ToUnicode 5 0 R >>',
  );

  final glyphStreams = List.generate(orderedCodePoints.length, (i) {
    final glyph = ascii.encode(i == codeFor[0x20]
        ? '600 0 d0'
        : '600 0 d0 0 0 600 700 re f');
    return <int>[
      ...ascii.encode('<< /Length ${glyph.length} >>\nstream\n'),
      ...glyph,
      ...ascii.encode('\nendstream'),
    ];
  });
  final objects = <List<int>>[
    ascii.encode('<< /Type /Catalog /Pages 2 0 R >>'),
    ascii.encode('<< /Type /Pages /Kids [3 0 R] /Count 1 >>'),
    ascii.encode(
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] '
      '/Resources << /Font << /F1 4 0 R >> >> /Contents 6 0 R >>',
    ),
    font,
    [
      ...ascii.encode('<< /Length ${cmapBytes.length} >>\nstream\n'),
      ...cmapBytes,
      ...ascii.encode('\nendstream'),
    ],
    [
      ...ascii.encode('<< /Length ${contentBytes.length} >>\nstream\n'),
      ...contentBytes,
      ...ascii.encode('\nendstream'),
    ],
    ...glyphStreams,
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
