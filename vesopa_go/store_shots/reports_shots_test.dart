// ignore_for_file: invalid_use_of_visible_for_testing_member
// Reports as they look on the owner's iPad (dark), in the light, and on a
// phone, with made-up trade.
//
//   FLUTTER_ROOT=<sdk> flutter test store_shots/reports_shots_test.dart
//
// Writes store_shots/out/reports_*.png.
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/counter/data/journal.dart';
import 'package:vesopa_go/counter/ui/reports/report_panes.dart';

import '../test/reports_page_test.dart' show ReportsApi, pumpReports;
import 'shots.dart';

void main() {
  setUpAll(loadShotFonts);
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    Journal.persist = false;
  });

  Future<void> open(WidgetTester tester, String id) async {
    final entry = find.byKey(ValueKey('report-${id.replaceFirst('live-', '')}'));
    final list = find.descendant(of: find.byKey(const ValueKey('reports-list')), matching: find.byType(Scrollable)).first;
    tester.state<ScrollableState>(list).position.jumpTo(0);
    await tester.pump();
    await tester.scrollUntilVisible(entry, 200, scrollable: list);
    await tester.ensureVisible(entry);
    await tester.pump();
    await tester.tap(entry);
    await tester.pumpAndSettle();
  }

  final zs = [
    for (final (n, d, net) in [(5, 24, 121460), (4, 23, 98240), (3, 22, 143010)])
      ZSummary(number: n, from: DateTime(2026, 12, d, 9), to: DateTime(2026, 12, d, 23, 5), sales: 61, netMinor: net, cashMinor: 21000, cardMinor: net - 21000, refundsMinor: 0, by: 'Meirion'),
  ];

  for (final b in Brightness.values) {
    final day = b == Brightness.light ? '_day' : '';
    testWidgets('iPad $b', (tester) async {
      shotSize(tester, ipad);
      await pumpReports(tester, ReportsApi(), brightness: b, zs: zs);
      await shot(tester, 'reports_overview$day');
      await tester.drag(find.byType(ReportPage), const Offset(0, -560));
      await tester.pumpAndSettle();
      await shot(tester, 'reports_overview_more$day');
      await open(tester, 'financial_summary');
      await shot(tester, 'reports_engine$day');
      if (b == Brightness.light) return;
      await tester.drag(find.byType(ReportPage), const Offset(0, -560));
      await tester.pumpAndSettle();
      await shot(tester, 'reports_engine_more');
      await open(tester, 'live-time');
      await tester.tap(find.byKey(const ValueKey('period-this_month')));
      await tester.pumpAndSettle();
      await shot(tester, 'reports_days');
      for (final id in ['live-payments', 'live-products', 'live-staff', 'device-x', 'device-z']) {
        await open(tester, id);
        await shot(tester, 'reports_${id.split('-').last}');
      }
    });
  }

  testWidgets('iPad upright', (tester) async {
    shotSize(tester, ipadUp);
    await pumpReports(tester, ReportsApi(), zs: zs);
    await shot(tester, 'reports_up');
    await open(tester, 'financial_summary');
    await shot(tester, 'reports_up_engine');
  });

  testWidgets('nothing sold, and an older back office', (tester) async {
    shotSize(tester, ipad);
    await pumpReports(tester, ReportsApi(quiet: true));
    await shot(tester, 'reports_quiet');
    await tester.pumpWidget(const SizedBox());
    await pumpReports(tester, ReportsApi(older: true));
    await tester.tap(find.byKey(const ValueKey('period-this_month')).last);
    await tester.pumpAndSettle();
    await shot(tester, 'reports_older');
  });

  testWidgets('more given back than taken', (tester) async {
    shotSize(tester, ipad);
    await pumpReports(
      tester,
      ReportsApi()
        ..turned = (r) => {
              ...r,
              'series': {
                'unit': 'hour',
                'points': [
                  for (final (i, (a, b)) in [(12000, 9000), (24500, 16000), (-8200, 21000), (31000, null), (0, null), (18000, null)].indexed)
                    {'key': '$i', 'label': '${i + 11}:00', 'total_minor': a, 'count': 3, 'previous_minor': b},
                ],
              },
            },
    );
    await shot(tester, 'reports_refunds');
  });

  testWidgets('phone', (tester) async {
    shotSize(tester, phone);
    await pumpReports(tester, ReportsApi(), zs: zs);
    await shot(tester, 'reports_phone');
    await open(tester, 'live-overview');
    await shot(tester, 'reports_phone_overview');
    await tester.drag(find.byType(ReportPage), const Offset(0, -620));
    await tester.pumpAndSettle();
    await shot(tester, 'reports_phone_overview_more');
    await tester.pageBack();
    await tester.pumpAndSettle();
    await open(tester, 'live-time');
    await tester.tap(find.byKey(const ValueKey('period-this_month')).last);
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ReportPage), const Offset(0, -80));
    await tester.pumpAndSettle();
    await shot(tester, 'reports_phone_days');
    await tester.tap(find.byKey(const ValueKey('period-today')).last);
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await open(tester, 'financial_summary');
    await tester.drag(find.byType(ReportPage), const Offset(0, -700));
    await tester.pumpAndSettle();
    await shot(tester, 'reports_phone_engine');
  });
}
