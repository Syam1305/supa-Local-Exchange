import 'package:flutter/material.dart';

/// Semantic and surface color tokens for LocalExchange.
///
/// Designed for high contrast and calm clarity in a trust-sensitive
/// non-custodial financial coordination product.
class AppColors {
  const AppColors._();

  // Brand Palette Accents (Stage 4.8 Exchange Coordination)
  static const Color turmericYellow = Color(0xFFECA400);
  static const Color deepPlum = Color(0xFF4A192C);
  static const Color dustyCyan = Color(0xFF7A9E9F);
  static const Color chalk = Color(0xFFF4F1EA);
  static const Color aubergine = Color(0xFF1C0F13);

  // Brand & Primary
  static const Color primaryLight = Color(0xFF0F5E59);
  static const Color onPrimaryLight = Color(0xFFFFFFFF);
  static const Color primaryContainerLight = Color(0xFFCCEBE7);
  static const Color onPrimaryContainerLight = Color(0xFF062E2B);

  static const Color primaryDark = Color(0xFF6CD6CE);
  static const Color onPrimaryDark = Color(0xFF003733);
  static const Color primaryContainerDark = Color(0xFF0B4A45);
  static const Color onPrimaryContainerDark = Color(0xFFC5F2EE);

  // Secondary (Slate Blue-Gray)
  static const Color secondaryLight = Color(0xFF2F4858);
  static const Color onSecondaryLight = Color(0xFFFFFFFF);
  static const Color secondaryContainerLight = Color(0xFFD9E6EE);
  static const Color onSecondaryContainerLight = Color(0xFF15242E);

  static const Color secondaryDark = Color(0xFF9EC2D6);
  static const Color onSecondaryDark = Color(0xFF102836);
  static const Color secondaryContainerDark = Color(0xFF243B49);
  static const Color onSecondaryContainerDark = Color(0xFFD4E6F0);

  // Semantic Status
  static const Color successLight = Color(0xFF146C43);
  static const Color successDark = Color(0xFF5AD197);
  static const Color warningLight = Color(0xFF9A5B00);
  static const Color warningContainerLight = Color(0xFFFFF3DC);
  static const Color warningDark = Color(0xFFF6B94E);
  static const Color warningContainerDark = Color(0xFF3E2908);
  static const Color errorLight = Color(0xFFB3261E);
  static const Color errorDark = Color(0xFFF2B8B5);

  // Surfaces & Outlines
  static const Color surfaceLight = Color(0xFFF8FAFB);
  static const Color surfaceCardLight = Color(0xFFFFFFFF);
  static const Color surfaceVariantLight = Color(0xFFE9EFF2);
  static const Color textPrimaryLight = Color(0xFF11181C);
  static const Color textSecondaryLight = Color(0xFF4B5A63);
  static const Color outlineLight = Color(0xFFCFD8DD);

  static const Color surfaceDark = Color(0xFF0E1417);
  static const Color surfaceCardDark = Color(0xFF161F24);
  static const Color surfaceVariantDark = Color(0xFF222E35);
  static const Color textPrimaryDark = Color(0xFFF0F4F6);
  static const Color textSecondaryDark = Color(0xFFA9B7C0);
  static const Color outlineDark = Color(0xFF35444D);
}

/// Consistent spacing scale (4dp base unit).
class AppSpacing {
  const AppSpacing._();

  static const double xxs = 4;
  static const double xs = 8;
  static const double sm = 12;
  static const double md = 16;
  static const double lg = 24;
  static const double xl = 32;
  static const double xxl = 48;

  static const double minTouchTarget = 48;
  static const EdgeInsets screenPadding = EdgeInsets.symmetric(
    horizontal: md,
    vertical: md,
  );
}

/// Consistent border radius tokens.
class AppRadius {
  const AppRadius._();

  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double pill = 999;
}

/// Subtle elevation levels suitable for accessible flat-first Material 3 UI.
class AppElevation {
  const AppElevation._();

  static const double none = 0;
  static const double low = 1;
  static const double medium = 3;
}
