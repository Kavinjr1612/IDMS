import 'package:flutter_test/flutter_test.dart';
import 'package:idms_salesman_app/core/utils/formatters.dart';

void main() {
  test('formatINR formats Indian Rupee values correctly', () {
    expect(formatINR(12500), '₹12,500');
    expect(formatINR(142500), '₹1,42,500');
  });
}
