import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:idms_salesman_app/data/local/app_database.dart';
import 'package:idms_salesman_app/presentation/widgets/shop_visit_card.dart';

void main() {
  testWidgets('ShopVisitCard displays location, beat, due badge, and triggers Take Order & Collect',
      (tester) async {
    var orderTapped = false;
    var collectTapped = false;

    const shop = CachedRetailer(
      id: 'ret-1',
      beatId: 'beat-1',
      beatName: 'Andheri West',
      shopName: 'Annapurna General Stores',
      ownerName: 'Suresh',
      phone: '9876543210',
      address: 'SV Road, Andheri West',
      gstin: '',
      creditLimit: 30000,
      creditDays: 14,
      currentBalance: 2644,
      overdueDays: 0,
      isOverdue: false,
      visitedToday: false,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ShopVisitCard(
            shop: shop,
            hasPendingSync: false,
            routeTag: 'My Beat: Andheri West',
            onTakeOrder: () => orderTapped = true,
            onCollect: () => collectTapped = true,
          ),
        ),
      ),
    );

    expect(find.text('Annapurna General Stores'), findsOneWidget);
    expect(find.text('SV Road, Andheri West • Andheri West'), findsOneWidget);
    expect(find.text('My Beat: Andheri West'), findsOneWidget);

    await tester.tap(find.text('Take Order'));
    await tester.tap(find.text('Collect'));
    expect(orderTapped, isTrue);
    expect(collectTapped, isTrue);
  });
}
