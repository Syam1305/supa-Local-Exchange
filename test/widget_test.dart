import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:local_exchange/app/app.dart';
import 'package:local_exchange/app/router/app_router.dart';

void main() {
  testWidgets(
    'App starts at Splash, transitions to Welcome, and opens Backend Diagnostics',
    (WidgetTester tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            splashDelayProvider.overrideWithValue(
              const Duration(milliseconds: 50),
            ),
          ],
          child: const LocalExchangeApp(),
        ),
      );

      expect(find.text('LocalExchange'), findsOneWidget);
      expect(find.text('Preparing application foundation...'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 60));
      await tester.pumpAndSettle();

      expect(
        find.text('Coordinate nearby cash & UPI swaps safely'),
        findsOneWidget,
      );
      expect(find.text('Sign In with Phone OTP'), findsOneWidget);

      final diagnosticsBtn = find.text('Backend Diagnostics (Dev)');
      await tester.ensureVisible(diagnosticsBtn);
      await tester.pumpAndSettle();
      await tester.tap(diagnosticsBtn);
      await tester.pumpAndSettle();
      expect(find.text('Backend Diagnostics (Dev)'), findsOneWidget);
    },
  );
}
