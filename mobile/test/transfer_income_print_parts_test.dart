import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stemik/data/models.dart';
import 'package:stemik/demo/demo_api.dart';
import 'package:stemik/ui/schedule/lesson_screen.dart';
import 'package:stemik/ui/students/student_card_screen.dart';
import 'package:stemik/util/dates.dart';
import 'package:stemik/util/domain.dart';

import 'desktop_test.dart' show closeMacApp, mac, pumpMacApp;

DbRowT _sub(String id, String studentId, {num price = 1600, int left = 2, String? method = 'cash'}) => {
  'id': id,
  'student_id': studentId,
  'course': courseOptions.first,
  'total_lessons': 4,
  'remaining_lessons': left,
  'status': 'active',
  'total_price': price,
  'purchased_at': '2026-11-20T00:00:00Z',
  'payment_method': method,
};

typedef DbRowT = Map<String, dynamic>;

void main() {
  test('a transfer carries the lessons left at the same value, the extra paid is money received', () async {
    final api = DemoApi(role: 'superadmin');
    final student = api.students.first['id'] as String;
    api.subscriptions.add(_sub('old', student));
    final created = await api.transferSubscription(
      id: 'old',
      course: courseOptions[1],
      surcharge: 300,
      surchargeMethod: 'card',
      date: '2026-12-05',
    );
    final old = api.subscriptions.firstWhere((s) => s['id'] == 'old');
    expect(old['status'], 'transferred');
    expect(old['remaining_lessons'], 0);
    final s = Subscription(created);
    expect(s.course, courseOptions[1]);
    expect(s.totalLessons, 2);
    expect(s.remainingLessons, 2);
    expect(s.totalPrice, 2 * 400 + 300, reason: 'two lessons at 400 plus the extra payment');
    expect(s.transferredFrom, 'old');
    expect(s.purchaseDate, '2026-12-05');

    final income = await api.fetchReportView(
      'report_paid',
      from: '2026-11-01',
      to: '2026-12-31',
      orderBy: 'lesson_date',
    );
    final mine = income.where((r) => r['id'] == 'old' || r['id'] == created['id']).toList();
    expect(mine.map((r) => (r['kind'], r['amount'], r['payment_method'])), [
      ('subscription', 1600, 'cash'),
      ('surcharge', 300, 'card'),
    ], reason: 'the transferred lessons are not new money, only the extra payment is');

    // Only an active subscription with lessons left moves; the extra
    // payment needs a method.
    expect(() => api.transferSubscription(id: 'old', course: courseOptions[2], date: '2026-12-06'), throwsA(anything));
    expect(
      () => api.transferSubscription(
        id: created['id'] as String,
        course: courseOptions[2],
        surcharge: 10,
        date: '2026-12-06',
      ),
      throwsA(anything),
    );
  });

  test('the summary counts money when it is received, by cash and card', () async {
    final api = DemoApi(role: 'superadmin');
    final student = api.students.first['id'] as String;
    final today = todayStr();
    api.subscriptions
      ..clear()
      ..add({..._sub('a', student, price: 2400, method: 'cash'), 'purchased_at': '${today}T00:00:00Z'})
      ..add({..._sub('b', student, price: 800, method: null), 'purchased_at': '${today}T00:00:00Z'});
    final s = (await api.fetchReportSummary(today, today))!;
    expect(s['income_subscriptions'], 3200);
    expect(s['income_cash'], greaterThanOrEqualTo(2400));
    expect(s['income_unknown'], 800);
    expect(s['paid_total'], (s['income_cash'] as num) + (s['income_card'] as num) + (s['income_unknown'] as num));
  });

  test('print data in parts: the summary is derived and each part counts towards its printer', () {
    final patch = printPartsPatch([
      {
        'printer_id': 'p1',
        'minutes': 120,
        'filaments': [
          {'filament_id': 'f1', 'weight_g': 40.0},
          {'filament_id': 'f2', 'weight_g': 10.5},
        ],
      },
      {
        'printer_id': 'p2',
        'minutes': 30,
        'filaments': [
          {'filament_id': 'f2', 'weight_g': 20.0},
        ],
      },
    ]);
    expect(patch['weight_g'], 70.5);
    expect(patch['print_minutes'], 150);
    expect(patch['printer_id'], 'p1');
    expect(patch['filament_id'], 'f1');
    final work = Work({'id': 'w', 'owner_id': 'o', 'lesson_id': 'l', 'student_id': 's', ...patch});
    expect(work.parts, hasLength(2));
    expect(work.partCount, 2);
    expect(work.parts.last.filaments.single.weightG, 20);

    // Old data (one printer, one filament) reads as a single part.
    final legacy = Work({'weight_g': 12, 'print_minutes': 30, 'printer_id': 'p1', 'filament_id': 'f1'});
    expect(legacy.parts.single.filaments.single.filamentId, 'f1');

    final cost = PrintCost({
      'work_id': 'w',
      'total_cost': 100,
      'cost_items': [
        {
          'printer_id': 'p1',
          'electricity_cost': 5,
          'depreciation_cost': 15,
          'material_cost': 50,
          'filaments': [
            {'filament_id': 'f1', 'material_cost': 40},
            {'filament_id': 'f2', 'material_cost': 10},
          ],
        },
        {
          'printer_id': 'p2',
          'electricity_cost': 2,
          'depreciation_cost': 8,
          'material_cost': 20,
          'filaments': [
            {'filament_id': 'f2', 'material_cost': 20},
          ],
        },
      ],
    });
    final byPrinter = groupShares([cost], (r) => [for (final it in r.costItems) (it.printerId!, it.cost)]);
    expect(byPrinter.map((g) => (g.key, g.total, g.count)), [('p1', 70.0, 1), ('p2', 30.0, 1)]);
    final byFilament = groupShares(
      [cost],
      (r) => [
        for (final it in r.costItems)
          for (final f in it.filaments) (f.filamentId!, f.materialCost),
      ],
    );
    expect(byFilament.map((g) => (g.key, g.total, g.count)), [
      ('f1', 40.0, 1),
      ('f2', 30.0, 1),
    ], reason: 'a filament used on two printers counts the model once');
  });

  testWidgets('moving to a dearer course asks: with or without the extra payment', (tester) async {
    final store = await pumpMacApp(tester, role: 'superadmin');
    final api = store.api as DemoApi;
    final student = api.students.first['id'] as String;
    api.subscriptions.add(_sub('old', student));
    // 4 lessons for 3600 on the new course: 900 a lesson, 400 now.
    final card = api.rateCards.firstWhere(
      (r) => r['course'] == courseOptions[1],
      orElse: () {
        final r = <String, dynamic>{'course': courseOptions[1]};
        api.rateCards.add(r);
        return r;
      },
    );
    card['price_sub_group'] = 3600;
    // Not awaited: in a widget test the sync only finishes while pumping.
    unawaited(store.sync());
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();

    final sub = Subscription(api.subscriptions.firstWhere((s) => s['id'] == 'old'));
    final context = tester.element(find.byType(Scaffold).first);
    final done = showTransferSubscriptionDialog(context, sub);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Оберіть курс…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(courseOptions[1]).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Група (очно)'));
    await tester.pumpAndSettle();
    expect(find.text('Ціна відрізняється'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Доплата'), findsOneWidget);
    expect(find.textContaining(formatMoney(1000)), findsWidgets, reason: '(900 − 400) × 2 lessons');

    await tester.tap(find.text('Перезарахувати з доплатою'));
    await tester.pump();
    expect(find.text('Вкажіть, як внесено доплату'), findsOneWidget);
    await tester.tap(find.text('Готівка').last);
    await tester.pump();
    await tester.tap(find.text('Перезарахувати з доплатою'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    expect(await done, isTrue);

    final created = api.subscriptions.firstWhere((s) => s['transferred_from'] == 'old');
    expect(created['surcharge_amount'], 1000);
    expect(created['surcharge_method'], 'cash');
    expect(created['total_price'], 1800);
    await closeMacApp(tester, store);
  }, variant: mac);

  testWidgets('on a lesson of another course, the subscription can be moved there and pays for it', (tester) async {
    final store = await pumpMacApp(tester, role: 'superadmin');
    final api = store.api as DemoApi;
    final lesson = api.lessons.firstWhere((l) => (l['student_ids'] as List).isNotEmpty);
    final student = (lesson['student_ids'] as List).first as String;
    final otherCourse = courseOptions.firstWhere((c) => c != lesson['course']);
    api.attendance.removeWhere((a) => a['student_id'] == student);
    api.subscriptions.removeWhere((x) => x['student_id'] == student);
    api.subscriptions.add({..._sub('away', student), 'course': otherCourse});
    unawaited(store.sync());
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();

    tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .push(MaterialPageRoute<void>(builder: (_) => LessonScreen(lessonId: lesson['id'] as String)));
    await tester.pumpAndSettle();
    final name = api.students.firstWhere((x) => x['id'] == student)['name'] as String;
    final controls = find.ancestor(of: find.text(name).first, matching: find.byType(Card)).first;
    await tester.tap(find.descendant(of: find.byType(LessonScreen), matching: find.text('П')).first);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(controls, findsOneWidget);

    final link = find.textContaining('Перенести абонемент з «$otherCourse»');
    await tester.scrollUntilVisible(link, 200, scrollable: find.byType(Scrollable).last);
    await tester.tap(link);
    await tester.pumpAndSettle();
    expect(find.text('Перенести абонемент'), findsOneWidget);
    final plain = find.text('Перенести');
    await tester.tap(plain.evaluate().isNotEmpty ? plain.last : find.text('Перезарахувати без доплати'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();

    expect(api.subscriptions.firstWhere((x) => x['id'] == 'away')['status'], 'transferred');
    final moved = api.subscriptions.firstWhere((x) => x['transferred_from'] == 'away');
    expect(moved['course'], lesson['course']);
    expect(moved['purchased_at'], startsWith(lesson['date'] as String));
    final att = api.attendance.firstWhere((a) => a['lesson_id'] == lesson['id'] && a['student_id'] == student);
    expect(att['payment_method'], 'subscription', reason: 'the lesson is paid from the moved subscription');
    await closeMacApp(tester, store);
  }, variant: mac);
}
