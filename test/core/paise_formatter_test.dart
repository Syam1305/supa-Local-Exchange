import 'package:flutter_test/flutter_test.dart';
import 'package:local_exchange/core/money/paise_formatter.dart';

void main() {
  group('PaiseFormatter', () {
    test('formats integer paise with Indian rupee grouping', () {
      expect(PaiseFormatter.formatInr(0), '₹0');
      expect(PaiseFormatter.formatInr(100), '₹1');
      expect(PaiseFormatter.formatInr(10000), '₹100');
      expect(PaiseFormatter.formatInr(500000), '₹5,000');
      expect(PaiseFormatter.formatInr(10000000), '₹1,00,000');
      expect(PaiseFormatter.formatInr(50050), '₹500.50');
      expect(PaiseFormatter.formatInr(50005), '₹500.05');
    });

    test('produces accessible semantic labels', () {
      expect(PaiseFormatter.semanticLabelInr(100), '1 rupee');
      expect(PaiseFormatter.semanticLabelInr(500000), '5,000 rupees');
      expect(PaiseFormatter.semanticLabelInr(50025), '500 rupees and 25 paise');
    });

    test('parses valid rupee strings strictly into integer paise', () {
      expect(PaiseFormatter.tryParseInrToPaise('5000'), 500000);
      expect(PaiseFormatter.tryParseInrToPaise('₹5,000'), 500000);
      expect(PaiseFormatter.tryParseInrToPaise('500.25'), 50025);
      expect(PaiseFormatter.tryParseInrToPaise('500.5'), 50050);
    });

    test('rejects invalid or negative monetary strings', () {
      expect(PaiseFormatter.tryParseInrToPaise(''), isNull);
      expect(PaiseFormatter.tryParseInrToPaise('-500'), isNull);
      expect(PaiseFormatter.tryParseInrToPaise('500.123'), isNull);
      expect(PaiseFormatter.tryParseInrToPaise('500.'), isNull);
      expect(PaiseFormatter.tryParseInrToPaise('abc'), isNull);
    });
  });
}
