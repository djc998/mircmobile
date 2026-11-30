/// Steps on the Networks screen that many tests share.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Sets the nickname, under Advanced options.
Future<void> enterNick(WidgetTester tester, String nick) async {
  final field = find.widgetWithText(TextField, 'Nickname');
  if (field.evaluate().isEmpty) {
    await tester.ensureVisible(find.text('Advanced options'));
    await tester.tap(find.text('Advanced options'));
    await tester.pumpAndSettle();
  }
  await tester.ensureVisible(field);
  await tester.enterText(field, nick);
}

/// Adds [name] from the list, Direct (only while the app is open), which
/// connects to it with the nickname set.
Future<void> addNetwork(WidgetTester tester, String name) async {
  // A focused field would scroll itself back into view.
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  final row = find.descendant(
    of: find.ancestor(of: find.text(name), matching: find.byType(InkWell)),
    matching: find.byType(OutlinedButton),
  );
  await tester.ensureVisible(row.first);
  await tester.pumpAndSettle();
  await tester.tap(row.first);
  await tester.pumpAndSettle();
  final direct = find.text('Only while the app is open');
  if (direct.evaluate().isNotEmpty) {
    await tester.ensureVisible(direct);
    await tester.pumpAndSettle();
    await tester.tap(direct);
    await tester.pumpAndSettle();
  }
  final add = find.widgetWithText(FilledButton, 'Add $name');
  await tester.ensureVisible(add);
  await tester.pumpAndSettle();
  await tester.tap(add);
  await tester.pumpAndSettle();
}
