import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_exchange/app/theme/app_theme.dart';
import 'package:local_exchange/core/widgets/lex_button.dart';
import 'package:local_exchange/core/widgets/lex_state_views.dart';
import 'package:local_exchange/core/widgets/lex_text_field.dart';
import 'package:local_exchange/core/widgets/non_custodial_banner.dart';

void main() {
  Widget wrap(Widget child) {
    return MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(body: child),
    );
  }

  testWidgets('LexPrimaryButton enforces >=48dp target and disables on load', (
    tester,
  ) async {
    var tapped = 0;
    await tester.pumpWidget(
      wrap(LexPrimaryButton(label: 'Continue', onPressed: () => tapped++)),
    );

    final size = tester.getSize(find.byType(ElevatedButton));
    expect(size.height, greaterThanOrEqualTo(48));

    await tester.tap(find.byType(ElevatedButton));
    expect(tapped, 1);

    await tester.pumpWidget(
      wrap(
        LexPrimaryButton(
          label: 'Continue',
          isLoading: true,
          onPressed: () => tapped++,
        ),
      ),
    );
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.tap(find.byType(ElevatedButton));
    expect(tapped, 1);
  });

  testWidgets('LexTextField and state views render properly', (tester) async {
    var retried = false;
    await tester.pumpWidget(
      wrap(
        SingleChildScrollView(
          child: Column(
            children: [
              const NonCustodialBanner(),
              const LexTextField(label: 'City', hintText: 'Bengaluru'),
              const LexLoadingIndicator(message: 'Loading...'),
              const LexEmptyState(
                icon: Icons.inbox_outlined,
                title: 'Empty',
                description: 'Nothing here yet',
              ),
              LexErrorState(
                title: 'Error',
                message: 'Something went wrong',
                onRetry: () => retried = true,
              ),
            ],
          ),
        ),
      ),
    );

    expect(
      find.textContaining('Non-custodial coordination only'),
      findsOneWidget,
    );
    expect(find.text('City'), findsOneWidget);
    expect(find.text('Loading...'), findsOneWidget);
    expect(find.text('Empty'), findsOneWidget);
    expect(find.text('Error'), findsOneWidget);

    await tester.tap(find.text('Try Again'));
    expect(retried, isTrue);
  });
}
