import 'package:intl/intl.dart';

final _inrWholeFormat = NumberFormat.currency(
  locale: 'en_IN',
  symbol: '₹',
  decimalDigits: 0,
);

final _inrDecimalFormat = NumberFormat.currency(
  locale: 'en_IN',
  symbol: '₹',
  decimalDigits: 2,
);

String formatINR(num amount, {bool decimals = false}) {
  return decimals ? _inrDecimalFormat.format(amount) : _inrWholeFormat.format(amount);
}

String formatTimeShort(DateTime? dt) {
  if (dt == null) return 'Never synced';
  return 'Synced ${DateFormat('h:mm a').format(dt.toLocal())}';
}

String formatDateShort(String? iso) {
  if (iso == null || iso.isEmpty) return '—';
  final parsed = DateTime.tryParse(iso);
  if (parsed == null) return iso;
  return DateFormat('dd MMM yyyy').format(parsed);
}
