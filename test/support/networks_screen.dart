/// Steps on the Networks screen that many tests share.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:irc_client/app/app.dart';
import 'package:irc_client/features/connection/data/saved_connection.dart';
import 'package:material_ui/material_ui.dart';

String? _nick;

/// Sets your nickname, as Settings → You does, and the one [addNetwork]
/// types in the Add sheet.
Future<void> enterNick(WidgetTester tester, String nick) async {
  _nick = nick;
  await ProviderScope.containerOf(tester.element(find.byType(IrcApp)))
      .read(savedConnectionRepositoryProvider)
      .saveIdentity(nick: nick);
}

/// Opens the list of networks, from the welcome screen's Add a network
/// (unless it's open).
Future<void> openAddNetwork(WidgetTester tester) async {
  await tester.pumpAndSettle();
  if (find.text('Add by server address').evaluate().isNotEmpty) return;
  final open = find.widgetWithText(OutlinedButton, 'Add a network');
  await tester.ensureVisible(open);
  await tester.pumpAndSettle();
  await tester.tap(open);
  await tester.pumpAndSettle();
}

/// Opens the You tab, where Your networks are.
Future<void> showYou(WidgetTester tester) async {
  final rail = find.descendant(
    of: find.byType(NavigationRail),
    matching: find.text('You'),
  );
  await tester.tap(
    rail.evaluate().isNotEmpty
        ? rail
        : find.descendant(
            of: find.byType(NavigationBar),
            matching: find.text('You'),
          ),
  );
  await tester.pumpAndSettle();
}

/// Picks [item] in the menu of [name]'s row in Your networks.
Future<void> networkMenu(WidgetTester tester, String name, String item) async {
  await tester.ensureVisible(find.byTooltip('Options for $name'));
  await tester.pumpAndSettle();
  await tester.tap(find.byTooltip('Options for $name'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(item));
  await tester.pumpAndSettle();
}

/// Adds [name] from the list, Direct (only while the app is open), which
/// connects to it with the nickname set.
/// With [account] and [password], it logs in to a registered nickname.
Future<void> addNetwork(
  WidgetTester tester,
  String name, {
  String? account,
  String? password,
}) async {
  // A focused field would scroll itself back into view.
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  await openAddNetwork(tester);
  final row = find.descendant(
    of: find.ancestor(of: find.text(name), matching: find.byType(InkWell)),
    matching: find.byType(OutlinedButton),
  );
  await tester.ensureVisible(row.first);
  await tester.pumpAndSettle();
  await tester.tap(row.first);
  await tester.pumpAndSettle();
  if (_nick case final nick?) {
    await tester.enterText(find.widgetWithText(TextField, 'Nickname'), nick);
    await tester.pumpAndSettle();
  }
  final direct = find.text('Only while the app is open');
  if (direct.evaluate().isNotEmpty) {
    await tester.ensureVisible(direct);
    await tester.pumpAndSettle();
    await tester.tap(direct);
    await tester.pumpAndSettle();
  }
  if (password != null) {
    final registered = find.text('I have a registered nickname');
    await tester.ensureVisible(registered);
    await tester.pumpAndSettle();
    await tester.tap(registered);
    await tester.pumpAndSettle();
    if (account != null) {
      await tester.enterText(
        find.widgetWithText(TextField, 'Account (optional)'),
        account,
      );
    }
    await tester.enterText(
      find.widgetWithText(TextField, 'Password'),
      password,
    );
    await tester.pumpAndSettle();
  }
  final add = find.widgetWithText(FilledButton, 'Add $name');
  await tester.ensureVisible(add);
  await tester.pumpAndSettle();
  await tester.tap(add);
  await tester.pumpAndSettle();
}
