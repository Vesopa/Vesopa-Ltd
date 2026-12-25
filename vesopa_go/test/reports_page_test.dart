// Reports (owner's layout, 2026-12-25): the list at the left and the chosen
// report beside it, over any period and till; the charts and tables; an older
// back office, no connection, a PIN; this device's own X report and End of
// day; and every page on every size Go runs on.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesopa_go/counter/data/journal.dart';
import 'package:vesopa_go/counter/ui/reports/report_charts.dart';
import 'package:vesopa_go/counter/ui/reports/report_data.dart';
import 'package:vesopa_go/counter/ui/reports/report_panes.dart';
import 'package:vesopa_go/counter/ui/reports/report_table.dart';
import 'package:vesopa_go/counter/ui/reports_page.dart';
import 'package:vesopa_go/data/api.dart';
import 'package:vesopa_go/data/models.dart';
import 'package:vesopa_go/data/session.dart';
import 'package:vesopa_go/ui/theme.dart';

const reportsVenue = Venue(name: 'The Vesopa Kitchen', office: 'kitchen@venue.test', mode: VenueMode.connected);
const reportsManager = Clerk(id: 7, name: 'Meirion', pin: '1234');

/// A clerk whose group has no X report key.
const _sian = Clerk(id: 9, name: 'Sian', pin: '9999', group: 'Clerk', permissions: '{}');

/// The back office's answers, with made-up trade.
class ReportsApi extends TapApi {
  ReportsApi({this.older = false, this.quiet = false, this.down = false, this.refuse = const {}});

  /// No overview yet: 404, as a back office from before 2026-12-25 answers.
  bool older;
  bool quiet;
  bool down;

  /// PINs the back office turns away.
  final Set<String> refuse;
  final asked = <Map<String, Object?>>[];
  final ran = <String>[];

  /// The next overviews wait for these, in the order they were asked.
  final waits = <Future<void>>[];

  /// Changes an answer before it is given.
  Map<String, dynamic> Function(Map<String, dynamic>)? turned;
  int todays = 0;
  int net = 184260;

  void _gate(String pin) {
    if (down) throw const TapApiError(0, 'No connection to Vesopa. Check the wifi or mobile data.');
    if (refuse.contains(pin)) throw const TapApiError(403, 'Reports are for managers at this venue.');
  }

  @override
  Future<Map<String, dynamic>> reportOverview({required String period, String? from, String? to, String? terminal, required int clerkId, required String pin}) async {
    if (waits.isNotEmpty) await waits.removeAt(0);
    final r = await _overview(period: period, from: from, to: to, terminal: terminal, clerkId: clerkId, pin: pin);
    return turned == null ? r : turned!(r);
  }

  Future<Map<String, dynamic>> _overview({required String period, String? from, String? to, String? terminal, required int clerkId, required String pin}) async {
    if (older) throw const TapApiError(404, 'Vesopa answered 404.');
    _gate(pin);
    asked.add({'period': period, 'from': from, 'to': to, 'terminal': terminal, 'clerk': clerkId, 'pin': pin});
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day);
    if (quiet) {
      return {
        'from': day.toUtc().toIso8601String(), 'to': day.toUtc().toIso8601String(), 'label': 'Today', 'terminal_label': 'All terminals',
        'sales': 0, 'net_minor': 0, 'average_minor': 0, 'covers': 0, 'tips_minor': 0, 'discount_minor': 0, 'refunds_minor': 0, 'refund_count': 0,
        'previous': {'label': 'Yesterday', 'sales': 14, 'net_minor': 21000, 'average_minor': 1500, 'refunds_minor': 0},
        'series': {'unit': 'hour', 'points': [{'key': 'a', 'label': '09:00', 'total_minor': 0, 'count': 0, 'previous_minor': 21000}]},
        'payments': [], 'departments': [], 'products': [], 'staff': [], 'terminals': [],
      };
    }
    final hours = period == 'today' || period == 'yesterday';
    final n = hours ? 12 : (period == 'last_7_days' ? 7 : 31);
    const shape = [4, 9, 14, 22, 48, 61, 40, 18, 16, 35, 72, 55];
    const names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return {
      'from': (hours ? day : day.subtract(Duration(days: n - 1))).toUtc().toIso8601String(),
      'to': day.add(const Duration(hours: 23)).toUtc().toIso8601String(),
      'label': period,
      'terminal_label': 'All terminals',
      'sales': 128, 'net_minor': net, 'average_minor': 1440, 'covers': 96, 'tips_minor': 4250, 'discount_minor': 3180, 'refunds_minor': 1450, 'refund_count': 2,
      'previous': {'label': period == 'today' ? 'Yesterday to the same time' : (hours ? 'The day before' : 'The $n days before'), 'sales': 131, 'net_minor': 170600, 'average_minor': 1302, 'refunds_minor': 700},
      'series': {
        'unit': hours ? 'hour' : 'day',
        'points': [
          for (var i = 0; i < n; i++)
            {
              'key': '$i',
              'label': hours ? '${(i + 9).toString().padLeft(2, '0')}:00' : '${names[i % 7]} ${i + 1} Dec',
              'total_minor': shape[i % 12] * 467,
              'count': shape[i % 12] ~/ 3,
              'previous_minor': shape[(i + 1) % 12] * 430,
            },
        ],
      },
      'payments': [
        {'method': 'card', 'count': 81, 'total_minor': 121840},
        {'method': 'cash', 'count': 38, 'total_minor': 41220},
        {'method': 'dojo', 'count': 6, 'total_minor': 13200},
        {'method': 'gift_card', 'count': 2, 'total_minor': 5000},
        {'method': 'voucher', 'count': 1, 'total_minor': 3000},
      ],
      'departments': [
        for (final (name, minor, q) in [('Mains', 71240, 58), ('Draught beer', 42800, 91), ('Hot drinks', 28110, 83), ('Wine', 21600, 24), ('Desserts', 14390, 22), ('Soft drinks', 9300, 31)])
          {'name': name, 'total_minor': minor, 'quantity': q},
      ],
      'products': [
        for (final (name, q, minor) in [
          ('Cawl with bread and Caerphilly cheese', 21, 20790), ('Fish and chips', 18, 26100), ('Pint of Butty Bach', 44, 21120), ('Flat white', 37, 12210), ('Sunday roast beef', 9, 16200),
          ('Welsh cakes', 24, 7200), ('House red, large', 11, 8250), ('Sticky toffee pudding', 10, 6950),
        ])
          {'name': name, 'quantity': q, 'total_minor': minor},
      ],
      'staff': [
        for (final (name, c, minor) in [('Meirion', 52, 81200), ('Sian', 41, 60340), ('Gwen', 35, 42720)]) {'name': name, 'count': c, 'total_minor': minor},
      ],
      'terminals': [
        for (final (name, c, minor) in [('Main till', 71, 104300), ('Bar', 40, 52100), ('iPad 2', 17, 27860)]) {'name': name, 'count': c, 'total_minor': minor},
      ],
    };
  }

  @override
  Future<Map<String, dynamic>> today() async {
    if (down) throw const TapApiError(0, 'No connection to Vesopa. Check the wifi or mobile data.');
    todays++;
    return {
      'sales': 3, 'net_minor': 4200, 'average_minor': 1400, 'covers': 0, 'tips_minor': 0, 'discount_minor': 0,
      'hours': [{'hour': 9, 'total_minor': 1200}, {'hour': 11, 'total_minor': 3000}],
      'payments': [{'method': 'card', 'count': 3, 'total_minor': 4200}],
      'departments': [{'name': 'Mains', 'total_minor': 4200}],
      'products': [{'name': 'Cawl', 'quantity': 3, 'total_minor': 4200}],
      'staff': [{'name': 'Sian', 'count': 3, 'total_minor': 4200}],
    };
  }

  @override
  Future<Map<String, dynamic>> reportCatalogue() async {
    if (down) throw const TapApiError(0, 'No connection to Vesopa. Check the wifi or mobile data.');
    return {
      'groups': [
        for (final (k, l) in [('sales', 'Sales & Finance'), ('stock', 'Stock'), ('staff', 'Staff & Attendance'), ('customers', 'Customers')]) {'key': k, 'label': l},
      ],
      'reports': [
        for (final (k, l, g) in [
          ('financial_summary', 'Financial Summary', 'sales'), ('product_sales', 'Product Sales', 'sales'), ('discounts', 'Discount Report', 'sales'), ('voids_cancels', 'Voids & Cancels', 'sales'),
          ('product_sales_by_time', 'Product Sales by Time', 'sales'), ('tax_report', 'Tax Report', 'sales'), ('covers_report', 'Covers Report', 'sales'), ('refunds', 'Refunds', 'sales'),
          ('stock_movements', 'Stock Movements', 'stock'), ('wastage_report', 'Wastage Report', 'stock'), ('clerk_attendance', 'Clerk Attendance', 'staff'), ('gift_card_report', 'Gift Card Report', 'customers'),
        ])
          {'key': k, 'label': l, 'group': g, 'description': k == 'financial_summary' ? 'Sales by department and sub department, with discounts, payments and spend per head.' : ''},
      ],
      'ranges': [],
      'terminals': [{'value': 'T1', 'label': 'Main till'}, {'value': 'named:Bar', 'label': 'Bar'}],
    };
  }

  static const _cols = [
    ('name', 'Department', 'text'), ('sales_minor', 'Sales Total', 'money'), ('count', '# of Sales', 'number'), ('tax_minor', 'Tax £', 'money'),
    ('discount_minor', 'Discount Total', 'money'), ('net_minor', 'Net Total', 'money'),
  ];

  @override
  Future<Map<String, dynamic>> runReport({required String report, required String period, String? from, String? to, String? terminal, required int clerkId, required String pin}) async {
    _gate(pin);
    ran.add('$report $period ${terminal ?? 'all'}');
    String m(int v) => '£${(v / 100).toStringAsFixed(2)}';
    final time = report == 'product_sales_by_time';
    final rows = [
      for (final (n, s) in time
          ? [('09:00 - 10:00', 21000), ('10:00 - 11:00', 34000), ('11:00 - 12:00', 52000), ('12:00 - 13:00', 88000)]
          : [('Mains', 271240), ('Draught beer', 42800), ('Hot drinks', 28110), ('Wine', 21600), ('Desserts', 14390)])
        (n, s, s ~/ 900, s ~/ 6, s ~/ 60, s - s ~/ 6),
    ];
    Map<String, Object?> cells((String, int, int, int, int, int) r) => {
          'values': [r.$1, m(r.$2), '${r.$3}', m(r.$4), m(r.$5), m(r.$6)],
          if (!older) 'raw': [r.$1, r.$2, r.$3, r.$4, r.$5, r.$6],
        };
    int sum(int Function((String, int, int, int, int, int)) f) => rows.fold(0, (a, r) => a + f(r));
    return {
      'name': report,
      'from': DateTime.now().toUtc().toIso8601String(),
      'to': DateTime.now().toUtc().toIso8601String(),
      if (!time)
        'highlights': [
          for (final (l, v, h) in [('Takings', '£3,781.40', 'Everything banked in the window'), ('Bills', '128', 'Closed transactions'), ('Net sales', '£3,151.17', 'After tax and discounts')]) {'label': l, 'value': v, 'hint': h},
        ],
      'sections': [
        {
          'title': time ? 'Sales by Hour' : 'Department Sales',
          'columns': [for (final (k, l, t) in _cols) {'key': k, 'label': l, 'type': t}],
          'rows': [for (final r in rows) cells(r)],
          'total': cells(('Total', sum((r) => r.$2), sum((r) => r.$3), sum((r) => r.$4), sum((r) => r.$5), sum((r) => r.$6))),
        },
        if (!time)
          {
            'title': 'General',
            'columns': [{'key': 'name', 'label': 'Name', 'type': 'text'}, {'key': 'total_minor', 'label': 'Total £', 'type': 'money'}],
            'rows': [{'values': ['Gift cards sold', '£50.00'], if (!older) 'raw': ['Gift cards sold', 5000]}],
            'total': null,
          },
      ],
    };
  }
}

SaleRecord _sale(int number, int minor, {String kind = 'cash', String clerk = 'Meirion'}) => SaleRecord(
      id: 'mine-$number',
      number: number,
      at: DateTime.now().subtract(Duration(minutes: 5 * number)),
      clerk: clerk,
      lines: [SoldLine(name: 'Pint of Butty Bach', category: 'Draught beer', quantity: 2, totalMinor: minor, parts: 1)],
      subtotalMinor: minor,
      discountMinor: 0,
      totalMinor: minor,
      payments: [Paid(kind: kind, amountMinor: minor)],
    );

/// The page as the counter's menu opens it.
Future<ProviderContainer> pumpReports(
  WidgetTester tester,
  ReportsApi api, {
  Brightness brightness = Brightness.dark,
  double letters = 1,
  Clerk clerk = reportsManager,
  bool demo = false,
  bool title = false,
  Map<String, Object?> go = const {},
  List<SaleRecord>? sales,
  List<ZSummary> zs = const [],
}) async {
  final box = ProviderContainer(overrides: [apiProvider.overrideWithValue(api)]);
  addTearDown(box.dispose);
  final n = box.read(tapProvider.notifier);
  if (demo) {
    n.startDemo();
  } else {
    n.debugLoad({
      'config': {'go': go},
    }, venue: reportsVenue, clerk: clerk);
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    n.state = n.state.copyWith(staff: const [reportsManager, _sian]);
  }
  // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
  box.read(journalProvider.notifier).state = JournalState(sales: sales ?? [_sale(3, 1180, kind: 'tap', clerk: 'Sian'), _sale(2, 960), _sale(1, 2460)], zs: zs, loaded: true);
  await tester.pumpWidget(UncontrolledProviderScope(
    container: box,
    child: RepaintBoundary(
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: Tp.theme(brightness),
        builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(letters)), child: child!),
        home: Scaffold(appBar: AppBar(title: title ? const Text('Reports') : null), body: const ReportsPage()),
      ),
    ),
  ));
  await tester.pump();
  await tester.pumpAndSettle();
  return box;
}

void _size(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
}

Future<void> _open(WidgetTester tester, String id) async {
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

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    Journal.persist = false;
  });

  group('The figures', () {
    test('the overview, card on one line, gaps as nothing', () async {
      final o = Overview.fromServer(await ReportsApi().reportOverview(period: 'today', clerkId: 7, pin: '1234'));
      expect((o.sales, o.netMinor, o.refundsMinor, o.refundCount), (128, 184260, 1450, 2));
      expect([for (final p in o.payments) (p.name, p.minor, p.count)].first, ('Card', 121840 + 13200, 87));
      expect(o.unit, 'hour');
      expect(o.points.length, 12);
      expect(o.before!.label, 'Yesterday to the same time');
    });

    test("an older back office's today fills the hours between", () async {
      final o = Overview.fromToday(await ReportsApi().today());
      expect([for (final p in o.points) (p.label, p.minor)], [('09:00', 1200), ('10:00', 0), ('11:00', 3000)]);
      expect(o.refundsMinor, isNull, reason: 'it does not say, so nothing is claimed');
    });

    test('the change in words', () {
      expect(ReportFigures.change(108, 100, today: true), ('8% more than yesterday', true));
      expect(ReportFigures.change(50, 100, today: false), ('50% less than before', false));
      expect(ReportFigures.change(5, 0, today: true).$1, 'None by now yesterday');
      expect(ReportFigures.change(0, 2100, today: true), ('£21.00 by now yesterday', null));
      expect(ReportFigures.change(5, 5, today: true).$1, 'Same as yesterday');
      expect(ReportFigures.change(1001, 1000, today: false).$1, 'About the same as before');
    });

    test('round amounts on the axis', () {
      expect(moneyTicks(33624), [0, 10000, 20000, 30000, 40000]);
      expect(moneyTicks(0), [0, 1000]);
      expect(moneyTicks(4), [0, 10]);
      expect(moneyTicks(100000), [0, 25000, 50000, 75000, 100000]);
      expect(moneyTicks(95), [0, 25, 50, 75, 100]);
      expect(axisMoney(20000), '£200');
      expect(axisMoney(250), '£2.50');
      expect(axisMoney(1250000), '£12.5k');
    });

    test('a table read from the words when the back office is older', () {
      Map<String, dynamic> section(List<List<String>> rows, {String type = 'money', String title = 'Department Sales'}) => {
            'title': title,
            'columns': [{'key': 'name', 'label': 'Name', 'type': 'text'}, {'key': 'net_minor', 'label': 'Net', 'type': type}],
            'rows': [for (final r in rows) {'values': r}],
          };
      final s = ReportSection.fromServer(section([['Food', '£1234.50'], ['Drink', '£20.00']]));
      expect(s.values, [[null, 123450], [null, 2000]]);
      expect(s.rows.first, ['Food', '£1,234.50']);
      final c = SectionChart.of(s)!;
      expect((c.overTime, c.rows.first.name), (false, 'Food'));
      expect(SectionChart.of(ReportSection.fromServer(section([['09:00', '£5.00'], ['10:00', '£9.00']])))!.overTime, isTrue);
      expect(SectionChart.of(ReportSection.fromServer(section([['01/12/2026', '£5.00'], ['02/12/2026', '£9.00']])))!.overTime, isTrue);
      expect(SectionChart.of(ReportSection.fromServer(section([['Food', '£5.00'], ['Food', '£9.00']]))), isNull, reason: 'a list of happenings');
      expect(SectionChart.of(ReportSection.fromServer(section([['01/12/2026 14:05', '£5.00'], ['01/12/2026 14:09', '£9.00']]))), isNull);
      expect(SectionChart.of(ReportSection.fromServer(section([['Food', '£5.00'], ['Drink', '-£9.00']]))), isNull);
      expect(SectionChart.of(ReportSection.fromServer(section([['Gross', '£5.00'], ['Net', '£9.00']], title: 'Summary'))), isNull);
      expect(SectionChart.of(ReportSection.fromServer(section([['Food', '12'], ['Drink', '9']], type: 'number')))!.money, isFalse);
    });
  });

  group('Broken on purpose', () {
    Future<void> chart(WidgetTester tester, List<SeriesPoint> points, {double width = 360}) async {
      await tester.pumpWidget(MaterialApp(
        theme: Tp.theme(Brightness.dark),
        home: Scaffold(body: Center(child: SizedBox(width: width, child: ColumnChart(points: points, title: 'Sales by the hour', beforeLabel: 'Yesterday')))),
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('a chart of one hour, of nothing, and of money given back', (tester) async {
      final handle = tester.ensureSemantics();
      for (final points in const [
        [SeriesPoint('09:00', 1200, count: 1, before: 0)],
        [SeriesPoint('09:00', 0), SeriesPoint('10:00', 0)],
        [SeriesPoint('09:00', -500, count: 1)],
        [SeriesPoint('09:00', -500), SeriesPoint('10:00', -900, before: -300)],
        [SeriesPoint('09:00', 4000), SeriesPoint('10:00', -900)],
      ]) {
        await chart(tester, points);
        expect(tester.takeException(), isNull, reason: '${points.map((p) => p.minor)}');
      }
      await chart(tester, const [SeriesPoint('09:00', -500, count: 1)]);
      expect(find.textContaining('Busiest', findRichText: true), findsNothing, reason: 'nothing was taken');
      expect(find.textContaining('09:00  -£5.00', findRichText: true), findsOneWidget);
      handle.dispose();
    });

    test('the axis goes below nothing, and counts in whole ones', () {
      expect(moneyTicks(4000, low: -900), [-2000, 0, 2000, 4000]);
      expect(moneyTicks(0, low: -500), [-600, -400, -200, 0]);
      expect(axisMoney(-2000), '-£20');
      expect([for (final v in moneyTicks(300, least: 100)) SectionChart.plain(v)], ['0', '1', '2', '3']);
      expect([SectionChart.plain(750), SectionChart.plain(725), SectionChart.plain(1200)], ['7.5', '7.25', '12']);
    });

    test('a number with a part is charted as it is, not rounded', () {
      final s = ReportSection.fromServer({
        'title': 'Hours',
        'columns': [{'key': 'name', 'label': 'Name', 'type': 'text'}, {'key': 'hours', 'label': 'Hours', 'type': 'number'}],
        'rows': [
          for (final (n, h) in [('Meirion', 7.5), ('Sian', 4)]) {'values': [n, '$h'], 'raw': [n, h]},
        ],
      });
      final c = SectionChart.of(s)!;
      expect([for (final r in c.rows) c.say(r.minor)], ['7.5', '4']);
    });

    test('half a kilo is half a kilo', () {
      final o = Overview.fromServer({
        'products': [{'name': 'Welsh Cheddar', 'quantity': 0.5, 'total_minor': 700}, {'name': 'Cawl', 'quantity': 3, 'total_minor': 2100}],
      });
      expect([for (final p in o.products) p.many], ['3', '0.5']);
      expect(countWords(0.1 + 0.2), '0.3');
    });

    test('the names under a month of columns never touch, on any width', () {
      for (final width in [240.0, 281.0, 310.0, 340.0, 620.0]) {
        for (final (n, wide) in [(31, 62.0), (30, 58.0), (12, 34.0), (24, 34.0), (62, 60.0), (1, 40.0)]) {
          for (final at in [null, 0, n ~/ 2, n - 1]) {
            const gutter = 44.0;
            final out = placeNames(List.filled(n, wide), gutter: gutter, slot: (width - gutter) / (n < 6 ? 6 : n), width: width, at: at);
            for (var i = 1; i < out.length; i++) {
              expect(out[i].$2 - out[i - 1].$2, greaterThanOrEqualTo(wide + 7.9), reason: '$n names of $wide in $width, reading $at');
            }
            if (at != null) expect(out.map((x) => x.$1), contains(at));
            expect(out, isNotEmpty);
          }
        }
      }
    });

    testWidgets('an answer to an older choice never lands on the newer one', (tester) async {
      _size(tester, const Size(1080, 810));
      final slow = Completer<void>();
      final api = ReportsApi()..waits.add(slow.future);
      api.turned = (r) => {...r, 'net_minor': r['label'] == 'today' ? 111 : 222};
      final box = ProviderContainer(overrides: [apiProvider.overrideWithValue(api)]);
      addTearDown(box.dispose);
      final desk = ReportsDesk(box, reader: reportsManager);
      final first = desk.loadOverview();
      desk.choosePeriod('last_7_days');
      await desk.loadOverview();
      expect(desk.overview.value!.netMinor, 222);
      slow.complete();
      await first;
      expect(desk.overview.value!.netMinor, 222);
      expect(desk.overview.busy, isFalse);
    });

    testWidgets("a phone's list keeps the place of the figure it waits for", (tester) async {
      // Wide enough for the test's square letters to stay on one line.
      _size(tester, const Size(600, 844));
      final slow = Completer<void>();
      final api = ReportsApi()..waits.add(slow.future);
      await pumpReports(tester, api);
      final before = tester.getTopLeft(find.byKey(const ValueKey('report-overview')));
      slow.complete();
      await tester.pumpAndSettle();
      expect(find.text('8% more than yesterday'), findsOneWidget);
      expect((tester.getTopLeft(find.byKey(const ValueKey('report-overview'))) - before).distance, lessThan(3));
    });

    testWidgets('no timer is left when the page goes', (tester) async {
      _size(tester, const Size(1080, 810));
      final api = ReportsApi();
      await pumpReports(tester, api);
      await tester.pumpWidget(const SizedBox());
      final n = api.asked.length;
      await tester.pump(const Duration(minutes: 3));
      expect(api.asked.length, n);
    });

    testWidgets("an older back office's today needs no PIN, whatever a report asked for", (tester) async {
      _size(tester, const Size(1080, 810));
      final api = ReportsApi(older: true, refuse: {'9999'});
      await pumpReports(tester, api, clerk: _sian, go: {'reports_clerks': true});
      expect(find.text('Sales by the hour'), findsOneWidget);
      await _open(tester, 'tax_report');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Reports are for managers'), findsOneWidget);
      await _open(tester, 'live-overview');
      expect(find.text('Reports are for managers'), findsNothing);
      expect(find.text('Sales by the hour'), findsOneWidget);
      final n = api.todays;
      await tester.pump(const Duration(seconds: 31));
      await tester.pumpAndSettle();
      expect(api.todays, greaterThan(n), reason: 'and it keeps moving');
    });

    testWidgets('hours the period before has not reached are blank, not nothing sold', (tester) async {
      _size(tester, const Size(1080, 810));
      final api = ReportsApi()
        ..turned = (r) => {
              ...r,
              'series': {
                'unit': 'hour',
                'points': [
                  {'key': 'a', 'label': '09:00', 'total_minor': 1000, 'count': 1, 'previous_minor': 700},
                  {'key': 'b', 'label': '10:00', 'total_minor': 1300, 'count': 1, 'previous_minor': null},
                ],
              },
            };
      await pumpReports(tester, api);
      await _open(tester, 'live-time');
      expect(find.text('£13.00'), findsOneWidget);
      expect(find.text('£0.00'), findsNothing);
    });

    test('what is said of a period before with nothing in it, by the same time', () {
      // The figures of "yesterday" stop at this time of day: the whole day may
      // well have had sales.
      expect(ReportFigures.change(500, 0, today: true), ('None by now yesterday', null));
      expect(ReportFigures.change(500, 0, today: false), ('None before', null));
      expect(ReportFigures.change(0, 2100, today: true), ('£21.00 by now yesterday', null));
      expect(ReportFigures.change(500, -200, today: false), ('-£2.00 before', null));
      // 5p against a full day is not "3999900% more".
      expect(ReportFigures.change(200000, 5, today: false), ('£0.05 before', true));
    });

    testWidgets('with the hours switched off nothing leads to them', (tester) async {
      _size(tester, const Size(1080, 810));
      await pumpReports(tester, ReportsApi(), go: {'reports_hourly': false});
      await tester.tap(find.byKey(const ValueKey('period-last_7_days')));
      await tester.pumpAndSettle();
      final card = find.widgetWithText(ReportCard, 'Sales by the day');
      expect(card, findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('See all')), findsNothing);
    });

    testWidgets('the best twenty-five are not called the total', (tester) async {
      _size(tester, const Size(1080, 2400));
      final api = ReportsApi()
        ..turned = (r) => {
              ...r,
              'products': [for (var i = 0; i < 25; i++) {'name': 'Product $i', 'quantity': 2, 'total_minor': 1000 - i}],
            };
      await pumpReports(tester, api);
      await _open(tester, 'live-products');
      expect(find.text('These 25 products'), findsOneWidget);
      expect(find.text('Total'), findsNothing);
      expect(find.textContaining('Before discounts', findRichText: true), findsOneWidget, reason: 'or they do not add up to the net sales');
    });

    testWidgets('connected again: the list of reports comes by itself', (tester) async {
      _size(tester, const Size(1080, 810));
      final api = ReportsApi(down: true);
      await pumpReports(tester, api);
      expect(find.text("The back office's reports could not be listed."), findsOneWidget);
      api.down = false;
      await tester.pump(const Duration(seconds: 16));
      await tester.pumpAndSettle();
      expect(find.text("The back office's reports could not be listed."), findsNothing);
      expect(find.byKey(const ValueKey('reports-till')), findsOneWidget);
    });

    testWidgets('a rolling figure is read as one', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(const MaterialApp(home: Center(child: RollingText('£1,842.60'))));
      expect(find.bySemanticsLabel('£1,842.60'), findsOneWidget);
      handle.dispose();
    });
  });

  testWidgets('the list beside the report: a period, a till, at once', (tester) async {
    _size(tester, const Size(1080, 810));
    final api = ReportsApi();
    await pumpReports(tester, api);
    expect(find.text('Overview'), findsWidgets);
    expect(find.text('8% more than yesterday'), findsOneWidget);
    expect(find.text('Sales by the hour'), findsOneWidget);
    expect(find.textContaining('Live ·'), findsOneWidget);
    expect(api.asked.single, {'period': 'today', 'from': null, 'to': null, 'terminal': null, 'clerk': 7, 'pin': '1234'});

    // The figures come again every 15 seconds while it is today.
    api.net = 190000;
    await tester.pump(const Duration(seconds: 15));
    await tester.pumpAndSettle();
    expect(api.asked.length, 2);

    await tester.tap(find.byKey(const ValueKey('period-last_7_days')));
    await tester.pumpAndSettle();
    expect(api.asked.last['period'], 'last_7_days');
    expect(find.text('Sales by the day'), findsOneWidget);
    expect(find.text('By the day'), findsOneWidget, reason: 'the list says what a column is');
    expect(find.textContaining('Live ·'), findsNothing);
    final n = api.asked.length;
    await tester.pump(const Duration(seconds: 40));
    expect(api.asked.length, n, reason: 'last week does not move');

    await tester.tap(find.byKey(const ValueKey('period-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('period-last_month')));
    await tester.pumpAndSettle();
    expect(api.asked.last['period'], 'last_month');
    expect(find.text('Last month'), findsWidgets, reason: 'the pill, and the legend');

    await tester.tap(find.byKey(const ValueKey('reports-till')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('till-named:Bar')));
    await tester.pumpAndSettle();
    expect(api.asked.last['terminal'], 'named:Bar');

    // From one to another asks nothing again.
    final before = api.asked.length;
    for (final r in LiveReport.values) {
      await _open(tester, r.id);
      expect(tester.takeException(), isNull);
    }
    expect(api.asked.length, before);
    expect(find.text('iPad 2'), findsWidgets);

    // A report of the back office's own, over the same period and till.
    await _open(tester, 'financial_summary');
    expect(api.ran, ['financial_summary last_month named:Bar']);
    expect(find.text('Takings'), findsOneWidget);
    expect(find.text('£2,712.40'), findsWidgets);
    expect(find.byType(RankedBars), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('period-yesterday')));
    await tester.pumpAndSettle();
    expect(api.ran.last, 'financial_summary yesterday named:Bar');
    await _open(tester, 'product_sales_by_time');
    expect(find.byType(ColumnChart), findsOneWidget);
  });

  testWidgets('a column read by touch, and what it says aloud', (tester) async {
    _size(tester, const Size(1080, 810));
    final handle = tester.ensureSemantics();
    await pumpReports(tester, ReportsApi());
    expect(find.textContaining('Busiest 19:00', findRichText: true), findsOneWidget);
    final chart = find.byWidgetPredicate((w) => w is CustomPaint && w.size.height > 180);
    await tester.ensureVisible(chart);
    await tester.pumpAndSettle();
    final r = tester.getRect(chart);
    await tester.tapAt(Offset(r.left + r.width * 0.95, r.center.dy));
    await tester.pumpAndSettle();
    expect(find.textContaining('20:00  £256.85', findRichText: true), findsOneWidget);
    expect(find.text('18 sales · £17.20 before'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'^Sales by the hour\. Busiest 19:00, £336\.24')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'^Payments\. Card £1,350\.40')), findsOneWidget);
    handle.dispose();
  });

  testWidgets('finding a report by its name', (tester) async {
    _size(tester, const Size(1080, 810));
    await pumpReports(tester, ReportsApi());
    await tester.enterText(find.byKey(const ValueKey('reports-search')), 'gift');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('report-gift_card_report')), findsOneWidget);
    expect(find.byKey(const ValueKey('report-overview')), findsNothing);
    await tester.enterText(find.byKey(const ValueKey('reports-search')), 'nobody');
    await tester.pumpAndSettle();
    expect(find.text('No report like that'), findsOneWidget);
  });

  testWidgets('nothing sold: said once, with yesterday a touch away', (tester) async {
    _size(tester, const Size(1080, 810));
    final api = ReportsApi(quiet: true);
    await pumpReports(tester, api);
    expect(find.text('No sales in this period'), findsOneWidget);
    expect(find.text('£0.00'), findsNothing, reason: 'the figures roll, a character at a time');
    await tester.tap(find.byKey(const ValueKey('see-yesterday')));
    await tester.pumpAndSettle();
    expect(api.asked.last['period'], 'yesterday');
    expect(find.byKey(const ValueKey('see-yesterday')), findsNothing);
  });

  testWidgets('an older back office: today still works, the rest says so', (tester) async {
    _size(tester, const Size(1080, 810));
    final api = ReportsApi(older: true);
    await pumpReports(tester, api);
    expect(api.todays, 1);
    expect(find.text('Sales by the hour'), findsOneWidget);
    expect(find.byKey(const ValueKey('report-tills')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('period-this_month')));
    await tester.pumpAndSettle();
    expect(find.text('This period needs the newest back office'), findsOneWidget);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Financial Summary'));
    await tester.pumpAndSettle();
    expect(api.ran, ['financial_summary this_month all']);
    expect(find.byType(RankedBars), findsOneWidget, reason: 'its numbers read from the words');
  });

  testWidgets('no connection: this device is still there', (tester) async {
    _size(tester, const Size(1080, 810));
    final api = ReportsApi(down: true);
    await pumpReports(tester, api);
    expect(find.textContaining('No connection to Vesopa'), findsOneWidget);
    await tester.tap(find.widgetWithText(OutlinedButton, 'This device'));
    await tester.pumpAndSettle();
    expect(find.text('Cash in the drawer'), findsOneWidget);
    expect(find.text('£34.20'), findsWidgets);
  });

  testWidgets('a test card on this device is said apart, and is in no figure', (tester) async {
    _size(tester, const Size(1080, 810));
    SaleRecord test(int number, int minor) => SaleRecord.fromJson({
          ..._sale(number, minor).toJson(),
          'pay': [Paid(kind: 'machine', amountMinor: minor, reference: 'test:pi_1', test: true).toJson()],
        });
    await pumpReports(tester, ReportsApi(down: true), sales: [test(3, 1180), _sale(2, 960), _sale(1, 2460)]);
    await tester.tap(find.widgetWithText(OutlinedButton, 'This device'));
    await tester.pumpAndSettle();
    expect(find.text('Test payments (not counted)'), findsOneWidget);
    expect(find.text('£11.80'), findsOneWidget);
    expect(find.text('£34.20'), findsWidgets);
    expect(find.text('£46.00'), findsNothing);
  });

  testWidgets("a clerk the back office turns away: a manager's PIN, kept for the visit", (tester) async {
    _size(tester, const Size(1080, 810));
    final api = ReportsApi(refuse: {'9999'});
    await pumpReports(tester, api, clerk: _sian, go: {'reports_clerks': true});
    // Asked for by itself, once.
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('reports-pin')), findsNothing);
    expect(find.text('Reports are for managers at this venue.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('reports-unlock')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('reports-pin')), '1234');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(api.asked.single['clerk'], 7);
    await _open(tester, 'tax_report');
    expect(api.ran, ['tax_report today all'], reason: 'not asked again');
  });

  testWidgets('the venue decides: managers only, opened with a PIN', (tester) async {
    _size(tester, const Size(1080, 810));
    final api = ReportsApi();
    await pumpReports(tester, api, clerk: _sian);
    expect(find.text('Reports are for managers'), findsOneWidget);
    await tester.tap(find.text("Manager's PIN"));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('reports-pin')), '1234');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(api.asked.single['pin'], '1234');
    expect(find.text('Sales by the hour'), findsOneWidget);
  });

  testWidgets("the venue's options take a report away", (tester) async {
    _size(tester, const Size(1080, 810));
    await pumpReports(tester, ReportsApi(), go: {'reports_staff': false, 'reports_hourly': false, 'reports_products': false, 'reports_z': false});
    for (final r in ['time', 'products', 'staff', 'device-z']) {
      expect(find.byKey(ValueKey('report-$r')), findsNothing, reason: r);
    }
    expect(find.text('Sales by the hour'), findsNothing);
    expect(find.text('Top products'), findsNothing);
  });

  for (final (name, size) in [('phone', const Size(390, 844)), ('iPad', const Size(1080, 810))]) {
    testWidgets('the demo on a $name: this device, and End of day', (tester) async {
      _size(tester, size);
      final box = await pumpReports(tester, ReportsApi(down: true), demo: true);
      final n = box.read(tapProvider.notifier);
      n.signOn(box.read(tapProvider).staff.first);
      await tester.pumpAndSettle();
      if (name == 'phone') {
        await tester.tap(find.byKey(const ValueKey('reports-headline')));
        await tester.pumpAndSettle();
      }
      expect(find.text('Draught beer'), findsOneWidget);
      if (name == 'phone') {
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
      await _open(tester, 'device-z');
      expect(find.text('£34.20'), findsWidgets);
      await tester.tap(find.byKey(const ValueKey('end-of-day')));
      await tester.pumpAndSettle();
      if (find.byType(TextField).evaluate().isNotEmpty) {
        await tester.enterText(find.byType(TextField).last, box.read(tapProvider).staff.first.pin);
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
      }
      expect(find.textContaining('Count £34.20 in the drawer'), findsOneWidget);
      await tester.tap(find.text('End the day'));
      await tester.pumpAndSettle();
      expect(find.text('Z 1'), findsOneWidget);
      expect(box.read(journalProvider).sales, isEmpty);
    });
  }

  for (final (name, size, letters) in [
    ('an iPad on its side', const Size(1080, 810), 1.0),
    ('an iPad upright', const Size(810, 1080), 1.0),
    ('a phone', const Size(390, 844), 1.0),
    ('a small phone, large letters', const Size(320, 640), 2.0),
    ('an iPad, large letters', const Size(810, 1080), 2.0),
    ('a phone on its side', const Size(844, 390), 1.0),
  ]) {
    testWidgets('every report on $name', (tester) async {
      _size(tester, size);
      final zs = [ZSummary(number: 4, from: DateTime(2026, 12, 23, 9), to: DateTime(2026, 12, 23, 23, 5), sales: 61, netMinor: 98240, cashMinor: 21000, cardMinor: 77240, refundsMinor: 0, by: 'Meirion')];
      await pumpReports(tester, ReportsApi(), letters: letters, zs: zs);
      expect(tester.takeException(), isNull);
      for (final id in [for (final r in LiveReport.values) r.id, 'financial_summary', 'product_sales_by_time', 'device-x', 'device-z']) {
        await _open(tester, id);
        expect(tester.takeException(), isNull, reason: id);
        // All the way down it, as a hand would.
        final page = find.byType(ReportPage);
        for (var i = 0; i < 8; i++) {
          await tester.drag(page, const Offset(0, -500), warnIfMissed: false);
          await tester.pump(const Duration(milliseconds: 300));
          expect(tester.takeException(), isNull, reason: id);
        }
        await tester.pumpAndSettle();
        if (find.byType(BackButton).evaluate().isNotEmpty) {
          await tester.pageBack();
          await tester.pumpAndSettle();
        }
      }
    });
  }
}
