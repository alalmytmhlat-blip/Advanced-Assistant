import 'package:flutter_test/flutter_test.dart';
import 'package:advanced_assistant/features/customers/data/balance_amount.dart';
import 'package:advanced_assistant/features/customers/data/balance_change_model.dart';

void main() {
  group('BalanceAmount', () {
    test('normalizes the supported signed formats exactly', () {
      expect(BalanceAmount.normalize('-125000'), '-125000');
      expect(BalanceAmount.normalize('125000-'), '-125000');
      expect(BalanceAmount.normalize('(125000)'), '-125000');
      expect(BalanceAmount.normalize('١٢٥٠٠٠-'), '-125000');
      expect(BalanceAmount.normalize('-١٢٥٬٠٠٠'), '-125000');
      expect(BalanceAmount.normalize('125,000.00'), '125000');
      expect(BalanceAmount.normalize('+300.2500'), '300.25');
      expect(BalanceAmount.normalize('−١٢٥٫٥٠'), '-125.5');
    });

    test('does not turn invalid numbers into balances', () {
      for (final value in ['', '1e3', '--5', '5--', '(5', '5)', '1.2.3', 'abc']) {
        expect(() => BalanceAmount.normalize(value), throwsA(isA<BalanceValidationException>()));
      }
    });

    test('normalizes signed zero to zero', () {
      expect(BalanceAmount.normalize('-0.000'), '0');
      expect(BalanceAmount.normalize('(٠)'), '0');
    });
  });
}