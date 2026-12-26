import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/access.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';

void main() {
  testWidgets('a managed profile replaces manual app selection', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: [
        androidVpnModeProvider.overrideWithValue(true),
        androidSplitProfileProvider.overrideWith(
          (ref) async => (
            id: 1,
            raw: <String, dynamic>{
              'tun': {
                'include-package': ['org.example'],
              },
            },
            needsPackages: false,
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: AccessView()),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text(currentAppLocalizations.profileAccessManaged),
      findsOneWidget,
    );
    expect(find.byType(FloatingFootBar), findsNothing);
  });
}
