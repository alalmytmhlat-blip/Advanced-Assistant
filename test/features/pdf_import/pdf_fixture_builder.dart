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


/// Builds a valid PDF containing a raster image and no text layer.
Future<List<int>> buildSyntheticImageOnlyPdf() async {
  final imageBytes = ZLibCodec().encode([255, 255, 255]);
  final imageStream = <int>[
    ...ascii.encode(
      '<< /Type /XObject /Subtype /Image /Width 1 /Height 1 '
      '/ColorSpace /DeviceRGB /BitsPerComponent 8 '
      '/Filter /FlateDecode /Length ${imageBytes.length} >>\\nstream\\n',
    ),
    ...imageBytes,
    ...ascii.encode('\\nendstream'),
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
    ascii.encode('<< /Length ${contentBytes.length} >>\\nstream\\n$contentStream\\nendstream'),
  ];

  final output = BytesBuilder();
  var outputLength = 0;
  void append(List<int> bytes) {
    output.add(bytes);
    outputLength += bytes.length;
  }
  append(ascii.encode('%PDF-1.4\\n'));
  final offsets = <int>[0];
  for (var i = 0; i < objects.length; i++) {
    offsets.add(outputLength);
    append(ascii.encode('${i + 1} 0 obj\\n'));
    append(objects[i]);
    append(ascii.encode('\\nendobj\\n'));
  }
  final xrefOffset = outputLength;
  final xref = StringBuffer('xref\\n0 ${objects.length + 1}\\n');
  xref.write('0000000000 65535 f \\n');
  for (final offset in offsets.skip(1)) {
    xref.write('${offset.toString().padLeft(10, '0')} 00000 n \\n');
  }
  xref.write('trailer\\n<< /Size ${objects.length + 1} /Root 1 0 R >>\\n');
  xref.write('startxref\\n$xrefOffset\\n%%EOF');
  append(ascii.encode(xref.toString()));
  return output.takeBytes();
}
