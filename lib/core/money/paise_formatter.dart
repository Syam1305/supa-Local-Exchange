/// Integer-only currency formatting and parsing for Indian Rupees (paise).
///
/// All monetary values in LocalExchange MUST be represented as integer paise
/// (`1 INR = 100 paise`). Floating-point types (`double`) are strictly avoided.
class PaiseFormatter {
  const PaiseFormatter._();

  static const int paisePerRupee = 100;

  /// Formats integer [paise] into Indian-grouped rupee display (e.g., `₹5,000`,
  /// `₹1,00,000`, `₹500.50`).
  static String formatInr(int paise) {
    final isNegative = paise < 0;
    final absPaise = paise.abs();
    final rupees = absPaise ~/ paisePerRupee;
    final remainderPaise = absPaise % paisePerRupee;

    final groupedRupees = _formatIndianGrouping(rupees.toString());
    final prefix = isNegative ? '-₹' : '₹';

    if (remainderPaise == 0) {
      return '$prefix$groupedRupees';
    }
    final paiseDigits = remainderPaise.toString().padLeft(2, '0');
    return '$prefix$groupedRupees.$paiseDigits';
  }

  /// Screen-reader-friendly currency label (e.g., `"5,000 rupees"`).
  static String semanticLabelInr(int paise) {
    final absPaise = paise.abs();
    final rupees = absPaise ~/ paisePerRupee;
    final remainderPaise = absPaise % paisePerRupee;
    final sign = paise < 0 ? 'minus ' : '';
    final groupedRupees = _formatIndianGrouping(rupees.toString());

    if (remainderPaise == 0) {
      final unit = rupees == 1 ? 'rupee' : 'rupees';
      return '$sign$groupedRupees $unit';
    }
    return '$sign$groupedRupees rupees and $remainderPaise paise';
  }

  /// Parses a rupee string (e.g., `"5000"`, `"5,000"`, `"500.25"`) strictly
  /// into integer paise without using floating-point arithmetic.
  ///
  /// Returns `null` if [input] is empty, negative, or malformed.
  static int? tryParseInrToPaise(String input) {
    final cleaned = input.replaceAll(',', '').replaceAll('₹', '').trim();
    if (cleaned.isEmpty || cleaned.startsWith('-')) {
      return null;
    }

    final parts = cleaned.split('.');
    if (parts.length > 2) {
      return null;
    }

    final rupeePart = parts[0];
    if (rupeePart.isEmpty || !RegExp(r'^\d+$').hasMatch(rupeePart)) {
      return null;
    }

    final rupees = int.tryParse(rupeePart);
    if (rupees == null) {
      return null;
    }

    var paiseFraction = 0;
    if (parts.length == 2) {
      final frac = parts[1];
      if (frac.isEmpty || frac.length > 2 || !RegExp(r'^\d+$').hasMatch(frac)) {
        return null;
      }
      paiseFraction = int.parse(frac.padRight(2, '0'));
    }

    return rupees * paisePerRupee + paiseFraction;
  }

  static String _formatIndianGrouping(String digits) {
    if (digits.length <= 3) {
      return digits;
    }
    final lastThree = digits.substring(digits.length - 3);
    final remaining = digits.substring(0, digits.length - 3);
    final buffer = StringBuffer();
    for (var i = 0; i < remaining.length; i++) {
      final posFromRight = remaining.length - i;
      buffer.write(remaining[i]);
      if (posFromRight > 1 && posFromRight % 2 == 1) {
        buffer.write(',');
      }
    }
    return '${buffer.toString()},$lastThree';
  }
}
