import 'balance_change_model.dart';

/// Exact signed decimal normalization for Arabic and Western balance input.
class BalanceAmount {
  BalanceAmount._();

  static final RegExp _numberPattern = RegExp(r'^(?:\d+(?:\.\d*)?|\.\d+)$');

  static bool isValid(String input) {
    try {
      normalize(input);
      return true;
    } on BalanceValidationException {
      return false;
    }
  }

  static String normalize(String input) {
    if (input.length > 120) {
      throw const BalanceValidationException('أدخل رصيداً رقمياً صحيحاً');
    }
    var value = input.trim().replaceAll('−', '-');
    if (value.isEmpty) {
      throw const BalanceValidationException('أدخل رصيداً رقمياً صحيحاً');
    }
    var negative = false;
    if (value.startsWith('(') || value.endsWith(')')) {
      if (!value.startsWith('(') || !value.endsWith(')')) {
        throw const BalanceValidationException('صيغة الرصيد غير صحيحة');
      }
      negative = true;
      value = value.substring(1, value.length - 1);
    } else if (value.startsWith('-')) {
      negative = true;
      value = value.substring(1);
    } else if (value.startsWith('+')) {
      value = value.substring(1);
    } else if (value.endsWith('-')) {
      negative = true;
      value = value.substring(0, value.length - 1);
    }
    value = value
        .replaceAll('٬', '')
        .replaceAll(',', '')
        .replaceAll('٫', '.')
        .replaceAll(RegExp(r'\s+'), '');
    final digits = StringBuffer();
    for (final rune in value.runes) {
      if (rune >= 0x0660 && rune <= 0x0669) {
        digits.writeCharCode(0x30 + rune - 0x0660);
      } else if (rune >= 0x06F0 && rune <= 0x06F9) {
        digits.writeCharCode(0x30 + rune - 0x06F0);
      } else {
        digits.writeCharCode(rune);
      }
    }
    final normalized = digits.toString();
    if (!_numberPattern.hasMatch(normalized)) {
      throw const BalanceValidationException('أدخل رصيداً رقمياً صحيحاً');
    }
    final parts = normalized.split('.');
    final whole = parts[0].isEmpty ? '0' : parts[0];
    final fraction = parts.length == 2 ? parts[1] : '';
    var coefficient = BigInt.parse(whole + fraction);
    var scale = fraction.length;
    while (scale > 0 && coefficient % BigInt.from(10) == BigInt.zero) {
      coefficient ~/= BigInt.from(10);
      scale--;
    }
    if (coefficient == BigInt.zero) return '0';
    if (scale == 0) {
      return '${negative ? '-' : ''}${coefficient.toString()}';
    }
    final digitsText = coefficient.toString().padLeft(scale + 1, '0');
    final splitAt = digitsText.length - scale;
    final integerPart = digitsText.substring(0, splitAt);
    final fractionalPart = digitsText.substring(splitAt);
    return '${negative ? '-' : ''}$integerPart.$fractionalPart';
  }
}