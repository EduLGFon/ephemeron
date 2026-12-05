import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _localizeApp(Locale locale) => MaterialApp(
  locale: locale,
  localizationsDelegates: const [
    AppLocalizations.delegate,
    ...GlobalMaterialLocalizations.delegates,
  ],
  supportedLocales: AppLocalizations.supportedLocales,
  home: const Scaffold(body: SizedBox.expand()),
);

Future<AppLocalizations> _pumpL10n(WidgetTester tester, Locale locale) async {
  await tester.pumpWidget(_localizeApp(locale));
  await tester.pump();
  return AppLocalizations.of(tester.element(find.byType(Scaffold)));
}

void main() {
  testWidgets('en resolves fab quick add getters', (tester) async {
    final l10n = await _pumpL10n(tester, const Locale('en'));
    expect(l10n.fabTypeTask, 'Task');
    expect(l10n.fabCreateTask, 'Create Task');
    expect(l10n.fabTitleHint, 'Add a title');
    expect(l10n.fabToday, 'Today');
    expect(l10n.fabNoDate, 'No date');
    expect(l10n.fabNow, 'Now');
    expect(l10n.fabRemoveToken('x'), 'Remove x');
  });

  testWidgets('pt resolves fab quick add getters', (tester) async {
    final l10n = await _pumpL10n(tester, const Locale('pt'));
    expect(l10n.fabTypeTask, 'Tarefa');
    expect(l10n.fabCreateTask, 'Criar Tarefa');
    expect(l10n.fabTitleHint, 'Adicionar um título');
    expect(l10n.fabToday, 'Hoje');
    expect(l10n.fabNoDate, 'Sem data');
    expect(l10n.fabNow, 'Agora');
    expect(l10n.fabRemoveToken('x'), 'Remover x');
  });
}
