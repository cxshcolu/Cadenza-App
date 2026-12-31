import 'package:flutter_test/flutter_test.dart';
import 'package:cadenza_mobile/services/jam_service.dart';
import 'package:cadenza_mobile/screens/wrapped_screen.dart';

void main() {
  test('JamService normalizes plain codes, prefixed codes, and invite URLs', () {
    expect(JamService.normalizeCode('k7p9q2'), 'K7P9Q2');
    expect(JamService.normalizeCode(' JAM-a1b2c3 '), 'A1B2C3');
    expect(
      JamService.normalizeCode('https://cxshcolu.me/cadenza?jam=JAM-X9Y8Z7'),
      'X9Y8Z7',
    );
  });

  test('Monthly Wrapped unlocks only in the last 3 days of the month', () {
    expect(isMonthlyWrappedUnlocked(DateTime(2027, 1, 10)), isFalse);
    expect(isMonthlyWrappedUnlocked(DateTime(2027, 1, 27)), isFalse);
    expect(isMonthlyWrappedUnlocked(DateTime(2027, 1, 28)), isTrue);
    expect(isMonthlyWrappedUnlocked(DateTime(2027, 1, 31)), isTrue);
  });
}
