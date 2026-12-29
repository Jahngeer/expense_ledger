import 'dart:convert';

import 'package:expense_ledger/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

/// In-memory [LedgerStorage] used to drive widget tests without plugins.
class FakeLedgerStorage implements LedgerStorage {
  FakeLedgerStorage([List<LedgerEntry> initial = const <LedgerEntry>[]])
    : entries = List<LedgerEntry>.of(initial);

  List<LedgerEntry> entries;
  Object? loadError;
  Object? saveError;
  int loadCount = 0;
  int saveCount = 0;
  final List<List<LedgerEntry>> savedSnapshots = <List<LedgerEntry>>[];

  @override
  Future<List<LedgerEntry>> load() async {
    loadCount++;
    final Object? error = loadError;
    if (error != null) {
      throw error;
    }
    return List<LedgerEntry>.of(entries);
  }

  @override
  Future<void> save(List<LedgerEntry> entries) async {
    saveCount++;
    final Object? error = saveError;
    if (error != null) {
      throw error;
    }
    this.entries = List<LedgerEntry>.of(entries);
    savedSnapshots.add(List<LedgerEntry>.of(entries));
  }
}

LedgerEntry makeEntry({
  required String id,
  required TransactionType type,
  required String title,
  required double amount,
  String note = '',
  DateTime? createdAt,
}) {
  return LedgerEntry(
    id: id,
    type: type,
    title: title,
    amount: amount,
    note: note,
    createdAt: createdAt ?? DateTime.utc(2026, 12, 1, 10),
  );
}

Future<void> pumpLedger(WidgetTester tester, {LedgerStorage? storage}) async {
  await tester.pumpWidget(ExpenseLedgerApp(storage: storage));
  await tester.pump(const Duration(seconds: 5));
  await tester.pumpAndSettle();
}

/// Pumps the production app and lets the five-second splash finish.
Future<void> pumpAppAfterSplash(WidgetTester tester) async {
  await tester.pumpWidget(const ExpenseLedgerApp());
  await tester.pump(const Duration(seconds: 5));
  await tester.pumpAndSettle();
}

String textOf(WidgetTester tester, Key key) {
  return tester.widget<Text>(find.byKey(key)).data!;
}

SegmentedButton<LedgerTab> ledgerTabs(WidgetTester tester) {
  return tester.widget<SegmentedButton<LedgerTab>>(
    find.byKey(const Key('ledger-tabs')),
  );
}

Future<void> openAddSheet(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('add-fab')));
  await tester.pumpAndSettle();
  expect(find.text('Add transaction'), findsOneWidget);
}

Finder get saveButtonFinder => find.byKey(const Key('save-transaction-button'));

Future<void> tapSave(WidgetTester tester) async {
  await tester.ensureVisible(saveButtonFinder);
  await tester.pumpAndSettle();
  await tester.tap(saveButtonFinder);
  await tester.pumpAndSettle();
}

/// Scrolls [finder] into view before tapping it. Useful on the 800x600 test
/// surface where lower cards start below the fold.
Future<void> tapWhenVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> fillAndSave(
  WidgetTester tester, {
  required String title,
  required String amount,
  String? note,
  String? typeOption,
}) async {
  if (typeOption != null) {
    final Finder option = find.text(typeOption);
    expect(option, findsOneWidget);
    await tester.tap(option);
    await tester.pump();
  }
  await tester.enterText(find.byKey(const Key('title-field')), title);
  await tester.enterText(find.byKey(const Key('amount-field')), amount);
  if (note != null) {
    await tester.enterText(find.byKey(const Key('note-field')), note);
  }
  await tapSave(tester);
}

void main() {
  group('formatPkr', () {
    test('formats whole and fractional rupee amounts with separators', () {
      expect(formatPkr(0), 'Rs. 0');
      expect(formatPkr(999), 'Rs. 999');
      expect(formatPkr(1000), 'Rs. 1,000');
      expect(formatPkr(1500.5), 'Rs. 1,500.50');
      expect(formatPkr(1234567.891), 'Rs. 1,234,567.89');
      expect(formatPkr(0.05), 'Rs. 0.05');
      expect(formatPkr(1234567890), 'Rs. 1,234,567,890');
      expect(formatPkr(100000.999), 'Rs. 100,001');
      expect(formatPkr(-1500.5), '-Rs. 1,500.50');
      expect(formatPkr(double.infinity), 'Rs. 0');
    });
  });

  group('decodeLedgerEntries', () {
    test(
      'returns an empty list for null, blank, corrupt or non-array data',
      () {
        expect(decodeLedgerEntries(null), isEmpty);
        expect(decodeLedgerEntries('   '), isEmpty);
        expect(decodeLedgerEntries('{not json'), isEmpty);
        expect(decodeLedgerEntries('{"id": "x"}'), isEmpty);
        expect(decodeLedgerEntries('"text"'), isEmpty);
      },
    );

    test('trims valid records and skips malformed or duplicate entries', () {
      final String raw = jsonEncode(<Object?>[
        <String, Object?>{
          'id': 'a',
          'type': 'expense',
          'title': '  Groceries  ',
          'amount': 1200.5,
          'note': '  Weekly  ',
          'createdAt': '2026-12-01T10:00:00.000Z',
        },
        <String, Object?>{
          'id': 'a',
          'type': 'expense',
          'title': 'Duplicate id',
          'amount': 10,
          'note': '',
          'createdAt': '2026-12-01T10:00:00.000Z',
        },
        <String, Object?>{
          'id': 'b',
          'type': 'receivable',
          'title': 'Ahmed',
          'amount': 'not-a-number',
          'note': '',
          'createdAt': '2026-12-01T10:00:00.000Z',
        },
        <String, Object?>{
          'id': 'c',
          'type': 'expense',
          'title': 'Zero amount',
          'amount': 0,
          'note': '',
          'createdAt': '2026-12-01T10:00:00.000Z',
        },
        <String, Object?>{
          'id': 'd',
          'type': 'expense',
          'title': 'Bad date',
          'amount': 5,
          'note': '',
          'createdAt': 'yesterday',
        },
        <String, Object?>{
          'id': 'e',
          'type': 'unknown',
          'title': 'Bad type',
          'amount': 5,
          'note': '',
          'createdAt': '2026-12-01T10:00:00.000Z',
        },
        'not a map',
        <String, Object?>{
          'id': 'f',
          'type': 'payable',
          'title': 'Bank',
          'amount': 500,
          'note': null,
          'createdAt': '2026-12-02T10:00:00.000Z',
        },
      ]);

      final List<LedgerEntry> entries = decodeLedgerEntries(raw);
      expect(entries, hasLength(2));

      final LedgerEntry first = entries.first;
      expect(first.id, 'a');
      expect(first.type, TransactionType.expense);
      expect(first.title, 'Groceries');
      expect(first.amount, 1200.5);
      expect(first.note, 'Weekly');
      expect(first.createdAt.isUtc, isTrue);

      final LedgerEntry second = entries.last;
      expect(second.id, 'f');
      expect(second.type, TransactionType.payable);
      expect(second.title, 'Bank');
      expect(second.amount, 500);
      expect(second.note, '');
    });
  });

  group('LedgerEntry JSON', () {
    test('round-trips through toJson and fromJson', () {
      final LedgerEntry original = makeEntry(
        id: 'entry-1',
        type: TransactionType.receivable,
        title: 'Ahmed',
        amount: 2500.75,
        note: 'Concert tickets',
        createdAt: DateTime.utc(2026, 12, 29, 8, 30),
      );

      final LedgerEntry restored = LedgerEntry.fromJson(
        jsonDecode(jsonEncode(original.toJson())) as Map<String, dynamic>,
      );

      expect(restored.id, original.id);
      expect(restored.type, original.type);
      expect(restored.title, original.title);
      expect(restored.amount, original.amount);
      expect(restored.note, original.note);
      expect(restored.createdAt.toUtc(), original.createdAt);
    });
  });

  group('Splash screen', () {
    testWidgets('shows branding and loader for five seconds, then opens home', (
      WidgetTester tester,
    ) async {
      final FakeLedgerStorage storage = FakeLedgerStorage();
      await tester.pumpWidget(ExpenseLedgerApp(storage: storage));

      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).title,
        'Expense Ledger',
      );
      expect(find.byKey(const Key('splash-screen')), findsOneWidget);
      expect(find.byKey(const Key('splash-title')), findsOneWidget);
      expect(find.text('Expense Ledger'), findsOneWidget);
      expect(find.byKey(const Key('splash-badge')), findsOneWidget);
      expect(find.byIcon(Icons.account_balance_wallet_rounded), findsOneWidget);
      expect(find.byKey(const Key('splash-loader')), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byKey(const Key('summary-card')), findsNothing);
      expect(storage.loadCount, 0);

      // Still on the splash just before the five-second mark.
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(milliseconds: 999));
      expect(find.byKey(const Key('splash-screen')), findsOneWidget);
      expect(find.byKey(const Key('summary-card')), findsNothing);
      expect(storage.loadCount, 0);

      // At exactly five seconds the splash is replaced by the ledger.
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('splash-screen')), findsNothing);
      expect(find.byKey(const Key('summary-card')), findsOneWidget);
      expect(storage.loadCount, 1);
      expect(
        tester.state<NavigatorState>(find.byType(Navigator)).canPop(),
        isFalse,
      );
    });

    testWidgets('fits a short screen with large text without overflow', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(320, 480);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.4;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      await tester.pumpWidget(ExpenseLedgerApp(storage: FakeLedgerStorage()));
      await tester.pump(const Duration(milliseconds: 1200));
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('splash-title')), findsOneWidget);
      expect(find.byKey(const Key('splash-loader')), findsOneWidget);

      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
    });
  });

  group('Ledger home page', () {
    testWidgets('shows branding, dashboard, tabs and the empty state', (
      WidgetTester tester,
    ) async {
      final FakeLedgerStorage storage = FakeLedgerStorage();
      await pumpLedger(tester, storage: storage);

      expect(find.text('Expense Ledger'), findsOneWidget);
      expect(find.text('Total Expenses'), findsOneWidget);
      expect(find.text('Receivable'), findsOneWidget);
      expect(find.text('Payable'), findsOneWidget);
      expect(find.text('Money to receive'), findsOneWidget);
      expect(find.text('Money to pay'), findsOneWidget);
      expect(textOf(tester, const Key('total-expenses-value')), 'Rs. 0');
      expect(textOf(tester, const Key('receivable-value')), 'Rs. 0');
      expect(textOf(tester, const Key('payable-value')), 'Rs. 0');

      expect(find.text('Expenses'), findsOneWidget);
      expect(find.text('Debts'), findsOneWidget);
      expect(ledgerTabs(tester).selected, <LedgerTab>{LedgerTab.expenses});
      expect(find.text('No expenses yet'), findsOneWidget);
      expect(find.byKey(const Key('add-fab')), findsOneWidget);
      expect(storage.loadCount, 1);
    });

    testWidgets('validates the add form, then saves an expense', (
      WidgetTester tester,
    ) async {
      final FakeLedgerStorage storage = FakeLedgerStorage();
      await pumpLedger(tester, storage: storage);
      await openAddSheet(tester);

      // Submitting an empty form shows required-field errors.
      await tapSave(tester);
      expect(find.text('Please enter a title or name'), findsOneWidget);
      expect(find.text('Enter an amount'), findsOneWidget);
      expect(storage.saveCount, 0);
      expect(find.text('Add transaction'), findsOneWidget);

      // A zero amount is rejected.
      await tester.enterText(find.byKey(const Key('title-field')), 'Groceries');
      await tester.enterText(find.byKey(const Key('amount-field')), '0');
      await tapSave(tester);
      expect(find.text('Enter an amount greater than 0'), findsOneWidget);
      expect(find.text('Please enter a title or name'), findsNothing);
      expect(storage.saveCount, 0);

      // Valid input closes the sheet and updates the ledger.
      await tester.enterText(find.byKey(const Key('amount-field')), '1500.5');
      await tester.enterText(
        find.byKey(const Key('note-field')),
        'Weekly shopping',
      );
      await tapSave(tester);

      expect(find.text('Add transaction'), findsNothing);
      expect(storage.entries, hasLength(1));
      final LedgerEntry saved = storage.entries.single;
      expect(saved.type, TransactionType.expense);
      expect(saved.title, 'Groceries');
      expect(saved.amount, 1500.5);
      expect(saved.note, 'Weekly shopping');

      expect(find.text('Groceries'), findsOneWidget);
      expect(find.text('Weekly shopping'), findsOneWidget);
      expect(find.textContaining('· Expense'), findsOneWidget);
      expect(find.text('1 entry'), findsOneWidget);
      expect(textOf(tester, const Key('total-expenses-value')), 'Rs. 1,500.50');
      expect(textOf(tester, const Key('receivable-value')), 'Rs. 0');
      expect(textOf(tester, const Key('payable-value')), 'Rs. 0');

      // The card amount uses the error color for expenses.
      final Finder cardAmount = find.byKey(
        ValueKey<String>('amount-${saved.id}'),
      );
      expect(tester.widget<Text>(cardAmount).data, 'Rs. 1,500.50');
      final BuildContext cardContext = tester.element(cardAmount);
      expect(
        tester.widget<Text>(cardAmount).style?.color,
        Theme.of(cardContext).colorScheme.error,
      );
    });

    testWidgets('amount field only accepts valid currency input', (
      WidgetTester tester,
    ) async {
      await pumpLedger(tester, storage: FakeLedgerStorage());
      await openAddSheet(tester);

      final Finder amountField = find.byKey(const Key('amount-field'));
      await tester.enterText(amountField, '12.345');
      await tester.pump();
      expect(tester.widget<TextFormField>(amountField).controller?.text, '');

      await tester.enterText(amountField, '1234.56');
      await tester.pump();
      expect(
        tester.widget<TextFormField>(amountField).controller?.text,
        '1234.56',
      );

      await tester.enterText(amountField, '12a');
      await tester.pump();
      expect(
        tester.widget<TextFormField>(amountField).controller?.text,
        '1234.56',
      );
    });

    testWidgets('adds receivables and payables, filters tabs and switches tabs', (
      WidgetTester tester,
    ) async {
      final FakeLedgerStorage storage = FakeLedgerStorage();
      await pumpLedger(tester, storage: storage);

      await tester.tap(find.text('Debts'));
      await tester.pumpAndSettle();
      expect(ledgerTabs(tester).selected, <LedgerTab>{LedgerTab.debts});
      expect(find.text('No debts recorded'), findsOneWidget);

      // On the Debts tab the sheet defaults to a receivable.
      await openAddSheet(tester);
      await fillAndSave(
        tester,
        title: 'Ahmed',
        amount: '2000',
        note: 'Lunch loan',
      );
      expect(storage.entries.single.type, TransactionType.receivable);
      expect(find.text('Ahmed'), findsOneWidget);
      expect(find.text('Lunch loan'), findsOneWidget);
      expect(find.text('1 entry'), findsOneWidget);
      expect(textOf(tester, const Key('receivable-value')), 'Rs. 2,000');
      expect(textOf(tester, const Key('payable-value')), 'Rs. 0');
      expect(textOf(tester, const Key('total-expenses-value')), 'Rs. 0');

      final Finder receivableAmount = find.byKey(
        ValueKey<String>('amount-${storage.entries.single.id}'),
      );
      final BuildContext cardContext = tester.element(receivableAmount);
      expect(
        tester.widget<Text>(receivableAmount).style?.color,
        Theme.of(cardContext).colorScheme.brightness == Brightness.light
            ? const Color(0xFF0F7A4A)
            : const Color(0xFF7ADFA5),
      );

      // Add a payable from the Debts tab.
      await openAddSheet(tester);
      await fillAndSave(
        tester,
        title: 'Bank',
        amount: '5000.75',
        note: 'Car repair',
        typeOption: 'Borrowed',
      );
      expect(
        storage.entries.firstWhere((LedgerEntry e) => e.title == 'Bank').type,
        TransactionType.payable,
      );
      expect(find.text('Bank'), findsOneWidget);
      expect(find.text('Ahmed'), findsOneWidget);
      expect(find.text('2 entries'), findsOneWidget);
      expect(textOf(tester, const Key('receivable-value')), 'Rs. 2,000');
      expect(textOf(tester, const Key('payable-value')), 'Rs. 5,000.75');

      final Finder payableAmount = find.byKey(
        ValueKey<String>(
          'amount-${storage.entries.firstWhere((LedgerEntry e) => e.title == 'Bank').id}',
        ),
      );
      final BuildContext payableContext = tester.element(payableAmount);
      expect(
        tester.widget<Text>(payableAmount).style?.color,
        Theme.of(payableContext).colorScheme.error,
      );

      // Adding a payable while on Expenses switches to Debts.
      await tester.tap(find.text('Expenses'));
      await tester.pumpAndSettle();
      expect(find.text('No expenses yet'), findsOneWidget);
      await openAddSheet(tester);
      await fillAndSave(
        tester,
        title: 'Sara',
        amount: '350',
        typeOption: 'Borrowed',
      );
      expect(ledgerTabs(tester).selected, <LedgerTab>{LedgerTab.debts});
      expect(find.text('Sara'), findsOneWidget);
      expect(find.text('No expenses yet'), findsNothing);
      expect(textOf(tester, const Key('payable-value')), 'Rs. 5,350.75');
      expect(textOf(tester, const Key('receivable-value')), 'Rs. 2,000');

      // Adding an expense while on Debts switches to Expenses.
      await openAddSheet(tester);
      await fillAndSave(
        tester,
        title: 'Taxi',
        amount: '450',
        typeOption: 'Expense',
      );
      expect(ledgerTabs(tester).selected, <LedgerTab>{LedgerTab.expenses});
      expect(find.text('Taxi'), findsOneWidget);
      expect(find.text('Bank'), findsNothing);
      expect(textOf(tester, const Key('total-expenses-value')), 'Rs. 450');
      expect(storage.entries, hasLength(4));
    });

    testWidgets('debt checkmark settles an entry and Undo restores it', (
      WidgetTester tester,
    ) async {
      final FakeLedgerStorage storage = FakeLedgerStorage(<LedgerEntry>[
        makeEntry(
          id: 'rec-1',
          type: TransactionType.receivable,
          title: 'Ahmed',
          amount: 2000,
          note: 'Lunch loan',
          createdAt: DateTime.utc(2026, 12, 2, 9),
        ),
        makeEntry(
          id: 'pay-1',
          type: TransactionType.payable,
          title: 'Bank',
          amount: 5000,
          createdAt: DateTime.utc(2026, 12, 1, 9),
        ),
      ]);
      await pumpLedger(tester, storage: storage);
      await tester.tap(find.text('Debts'));
      await tester.pumpAndSettle();

      expect(find.text('Ahmed'), findsOneWidget);
      expect(find.text('Bank'), findsOneWidget);
      expect(find.byTooltip('Mark as received'), findsOneWidget);
      expect(find.byTooltip('Mark as paid'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey<String>('action-rec-1')));
      await tester.pumpAndSettle();

      expect(find.text('Ahmed'), findsNothing);
      expect(find.text('Bank'), findsOneWidget);
      expect(find.text('Receivable marked as received'), findsOneWidget);
      expect(find.text('Undo'), findsOneWidget);
      expect(textOf(tester, const Key('receivable-value')), 'Rs. 0');
      expect(textOf(tester, const Key('payable-value')), 'Rs. 5,000');
      expect(storage.entries.map((LedgerEntry e) => e.id), <String>['pay-1']);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();

      expect(find.text('Ahmed'), findsOneWidget);
      expect(textOf(tester, const Key('receivable-value')), 'Rs. 2,000');
      expect(storage.entries.map((LedgerEntry e) => e.id).toSet(), <String>{
        'rec-1',
        'pay-1',
      });

      await tapWhenVisible(
        tester,
        find.byKey(const ValueKey<String>('action-pay-1')),
      );

      expect(find.text('Bank'), findsNothing);
      expect(find.text('Payable marked as paid'), findsOneWidget);
      expect(textOf(tester, const Key('payable-value')), 'Rs. 0');
      expect(storage.entries.map((LedgerEntry e) => e.id), <String>['rec-1']);
    });

    testWidgets('action delete and swipe both remove expenses with Undo', (
      WidgetTester tester,
    ) async {
      final FakeLedgerStorage storage = FakeLedgerStorage(<LedgerEntry>[
        makeEntry(
          id: 'exp-1',
          type: TransactionType.expense,
          title: 'Groceries',
          amount: 1500.5,
          note: 'Weekly shopping',
          createdAt: DateTime.utc(2026, 12, 2, 9),
        ),
        makeEntry(
          id: 'exp-2',
          type: TransactionType.expense,
          title: 'Fuel',
          amount: 500,
          createdAt: DateTime.utc(2026, 12, 1, 9),
        ),
      ]);
      await pumpLedger(tester, storage: storage);

      expect(find.text('Groceries'), findsOneWidget);
      expect(find.text('Fuel'), findsOneWidget);
      expect(find.byTooltip('Delete expense'), findsNWidgets(2));
      expect(textOf(tester, const Key('total-expenses-value')), 'Rs. 2,000.50');
      expect(find.text('2 entries'), findsOneWidget);

      // Delete with the trailing delete button.
      await tapWhenVisible(
        tester,
        find.byKey(const ValueKey<String>('action-exp-2')),
      );
      expect(find.text('Fuel'), findsNothing);
      expect(find.text('Groceries'), findsOneWidget);
      expect(find.text('Expense removed'), findsOneWidget);
      expect(textOf(tester, const Key('total-expenses-value')), 'Rs. 1,500.50');
      expect(storage.entries.map((LedgerEntry e) => e.id), <String>['exp-1']);

      // Swipe the remaining card from end to start.
      final Finder groceriesCard = find.byKey(const ValueKey<String>('exp-1'));
      await tester.ensureVisible(groceriesCard);
      await tester.pumpAndSettle();
      await tester.drag(groceriesCard, const Offset(-600, 0));
      await tester.pumpAndSettle();
      expect(find.text('Groceries'), findsNothing);
      expect(find.text('No expenses yet'), findsOneWidget);
      expect(find.text('Expense removed'), findsOneWidget);
      expect(textOf(tester, const Key('total-expenses-value')), 'Rs. 0');
      expect(storage.entries, isEmpty);

      // Undo brings the swiped entry back.
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(find.text('Groceries'), findsOneWidget);
      expect(find.text('Fuel'), findsNothing);
      expect(textOf(tester, const Key('total-expenses-value')), 'Rs. 1,500.50');
      expect(storage.entries.single.id, 'exp-1');
    });

    testWidgets(
      'shows a retry state when loading fails and recovers on retry',
      (WidgetTester tester) async {
        final FakeLedgerStorage storage = FakeLedgerStorage(<LedgerEntry>[
          makeEntry(
            id: 'e-1',
            type: TransactionType.expense,
            title: 'Coffee',
            amount: 250,
          ),
        ])..loadError = Exception('disk unavailable');
        await pumpLedger(tester, storage: storage);

        expect(find.text("Couldn't load your ledger"), findsOneWidget);
        expect(find.byKey(const Key('add-fab')), findsNothing);
        expect(find.byKey(const Key('retry-load-button')), findsOneWidget);
        expect(storage.loadCount, 1);

        storage.loadError = null;
        await tester.tap(find.byKey(const Key('retry-load-button')));
        await tester.pumpAndSettle();

        expect(find.text("Couldn't load your ledger"), findsNothing);
        expect(find.text('Coffee'), findsOneWidget);
        expect(find.byKey(const Key('add-fab')), findsOneWidget);
        expect(textOf(tester, const Key('total-expenses-value')), 'Rs. 250');
        expect(storage.loadCount, 2);
      },
    );

    testWidgets('keeps a new entry visible and warns when saving fails', (
      WidgetTester tester,
    ) async {
      final FakeLedgerStorage storage = FakeLedgerStorage()
        ..saveError = Exception('disk full');
      await pumpLedger(tester, storage: storage);
      await openAddSheet(tester);

      await fillAndSave(tester, title: 'Books', amount: '1200');

      expect(find.text('Books'), findsOneWidget);
      expect(textOf(tester, const Key('total-expenses-value')), 'Rs. 1,200');
      expect(
        find.text("Couldn't save changes. Please try again."),
        findsOneWidget,
      );
      expect(storage.saveCount, 1);
      expect(storage.entries, isEmpty);
    });

    testWidgets('initial load failure leaves saved data untouched on retry', (
      WidgetTester tester,
    ) async {
      // First load fails, second load returns seeded entries in unsorted order.
      final FakeLedgerStorage storage = FakeLedgerStorage(<LedgerEntry>[
        makeEntry(
          id: 'older',
          type: TransactionType.expense,
          title: 'Older expense',
          amount: 100,
          createdAt: DateTime.utc(2026, 11, 1),
        ),
        makeEntry(
          id: 'newer',
          type: TransactionType.expense,
          title: 'Newer expense',
          amount: 200,
          createdAt: DateTime.utc(2026, 12, 1),
        ),
      ])..loadError = Exception('temporary failure');
      await pumpLedger(tester, storage: storage);
      expect(find.text("Couldn't load your ledger"), findsOneWidget);

      storage.loadError = null;
      await tester.tap(find.byKey(const Key('retry-load-button')));
      await tester.pumpAndSettle();

      expect(find.text('Newer expense'), findsOneWidget);
      expect(find.text('Older expense'), findsOneWidget);
      expect(textOf(tester, const Key('total-expenses-value')), 'Rs. 300');
      expect(storage.saveCount, 0);

      // Entries are sorted newest first on screen.
      final double newerY = tester.getTopLeft(find.text('Newer expense')).dy;
      final double olderY = tester.getTopLeft(find.text('Older expense')).dy;
      expect(newerY, lessThan(olderY));
    });

    testWidgets('renders in dark mode on a small screen with large text', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(320, 568));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      tester.platformDispatcher.textScaleFactorTestValue = 1.35;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      final FakeLedgerStorage storage = FakeLedgerStorage(<LedgerEntry>[
        makeEntry(
          id: 'e-1',
          type: TransactionType.expense,
          title: 'Groceries and household supplies',
          amount: 123456.78,
          note:
              'A somewhat long note that should wrap neatly inside the card '
              'without overflowing the available width.',
          createdAt: DateTime.utc(2026, 12, 3),
        ),
        makeEntry(
          id: 'e-2',
          type: TransactionType.receivable,
          title: 'Ahmed',
          amount: 987654.32,
          note: 'Lunch loan',
          createdAt: DateTime.utc(2026, 12, 2),
        ),
        makeEntry(
          id: 'e-3',
          type: TransactionType.payable,
          title: 'Bank',
          amount: 12500,
          createdAt: DateTime.utc(2026, 12, 1),
        ),
      ]);

      await pumpLedger(tester, storage: storage);
      expect(tester.takeException(), isNull);
      expect(find.text('Expense Ledger'), findsOneWidget);
      expect(
        textOf(tester, const Key('total-expenses-value')),
        'Rs. 123,456.78',
      );
      expect(textOf(tester, const Key('receivable-value')), 'Rs. 987,654.32');
      expect(textOf(tester, const Key('payable-value')), 'Rs. 12,500');

      final BuildContext context = tester.element(
        find.byKey(const Key('summary-card')),
      );
      expect(Theme.of(context).brightness, Brightness.dark);

      // Open the sheet at this size; the type selector stacks vertically.
      await openAddSheet(tester);
      expect(tester.takeException(), isNull);
      final RenderBox lentText = tester.renderObject(find.text('Lent'));
      final RenderBox expenseText = tester.renderObject(
        find.text('Expense').last,
      );
      expect(
        lentText.localToGlobal(Offset.zero).dx,
        closeTo(expenseText.localToGlobal(Offset.zero).dx, 0.5),
      );

      // Validation errors display without overflow, and saving still works.
      await tapSave(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('Please enter a title or name'), findsOneWidget);
      expect(find.text('Enter an amount'), findsOneWidget);

      await fillAndSave(tester, title: 'Chai', amount: '60');
      expect(tester.takeException(), isNull);
      expect(find.text('Chai'), findsOneWidget);
      expect(
        textOf(tester, const Key('total-expenses-value')),
        'Rs. 123,516.78',
      );

      // The debts tab renders on the small screen too.
      await tester.tap(find.text('Debts'));
      await tester.pumpAndSettle();
      expect(find.text('Ahmed'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Bank'), 150);
      await tester.pumpAndSettle();
      expect(find.text('Bank'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('add sheet remains usable with a keyboard inset', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(360, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);

      await pumpLedger(tester, storage: FakeLedgerStorage());
      await openAddSheet(tester);
      expect(tester.takeException(), isNull);

      // The sheet is pushed above the keyboard; the save button can be
      // scrolled into view and tapped.
      await fillAndSave(
        tester,
        title: 'Internet',
        amount: '3500',
        note: 'Monthly',
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Add transaction'), findsNothing);

      // Once the keyboard closes, the new entry is visible in the ledger.
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(find.text('Internet'), findsOneWidget);
      expect(textOf(tester, const Key('total-expenses-value')), 'Rs. 3,500');
    });
  });

  group('SharedPreferencesLedgerStorage persistence', () {
    setUp(() {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
    });

    testWidgets('persists an added entry across app restarts', (
      WidgetTester tester,
    ) async {
      await pumpAppAfterSplash(tester);
      await openAddSheet(tester);
      await fillAndSave(
        tester,
        title: 'Rent',
        amount: '25000',
        note: 'December',
      );

      final SharedPreferencesAsync prefs = SharedPreferencesAsync();
      final String raw = (await prefs.getString(
        SharedPreferencesLedgerStorage.storageKey,
      ))!;
      final List<dynamic> decoded = jsonDecode(raw) as List<dynamic>;
      expect(decoded, hasLength(1));
      final Map<String, dynamic> stored =
          decoded.single as Map<String, dynamic>;
      expect(stored['id'], isA<String>());
      expect(stored['type'], 'expense');
      expect(stored['title'], 'Rent');
      expect(stored['amount'], 25000);
      expect(stored['note'], 'December');
      expect(DateTime.tryParse(stored['createdAt'] as String), isNotNull);

      // Rebuild the whole app from scratch.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await pumpAppAfterSplash(tester);

      expect(find.text('Rent'), findsOneWidget);
      expect(find.text('December'), findsOneWidget);
      expect(textOf(tester, const Key('total-expenses-value')), 'Rs. 25,000');
    });

    testWidgets('recovers from corrupt saved JSON', (
      WidgetTester tester,
    ) async {
      final SharedPreferencesAsync prefs = SharedPreferencesAsync();
      await prefs.setString(
        SharedPreferencesLedgerStorage.storageKey,
        '{not valid json',
      );

      await pumpAppAfterSplash(tester);

      expect(find.text('No expenses yet'), findsOneWidget);
      expect(textOf(tester, const Key('total-expenses-value')), 'Rs. 0');
      expect(tester.takeException(), isNull);
    });

    testWidgets('skips invalid stored records and keeps valid ones', (
      WidgetTester tester,
    ) async {
      final SharedPreferencesAsync prefs = SharedPreferencesAsync();
      await prefs.setString(
        SharedPreferencesLedgerStorage.storageKey,
        jsonEncode(<Object?>[
          <String, Object?>{
            'id': 'ok-1',
            'type': 'receivable',
            'title': 'Ahmed',
            'amount': 1200.5,
            'note': 'Loan',
            'createdAt': '2026-12-01T10:00:00.000Z',
          },
          <String, Object?>{
            'id': 'bad-1',
            'type': 'unknown',
            'title': 'Bad type',
            'amount': 10,
            'note': '',
            'createdAt': '2026-12-01T10:00:00.000Z',
          },
          <String, Object?>{
            'id': 'bad-2',
            'type': 'expense',
            'title': 'Bad amount',
            'amount': -5,
            'note': '',
            'createdAt': '2026-12-01T10:00:00.000Z',
          },
          'not a map',
        ]),
      );

      await pumpAppAfterSplash(tester);

      expect(find.text('No expenses yet'), findsOneWidget);
      expect(textOf(tester, const Key('receivable-value')), 'Rs. 1,200.50');
      expect(textOf(tester, const Key('payable-value')), 'Rs. 0');
      expect(textOf(tester, const Key('total-expenses-value')), 'Rs. 0');

      await tester.tap(find.text('Debts'));
      await tester.pumpAndSettle();
      expect(find.text('Ahmed'), findsOneWidget);
      expect(find.text('Loan'), findsOneWidget);
      expect(find.text('Bad type'), findsNothing);
      expect(find.text('Bad amount'), findsNothing);
    });
  });
}
