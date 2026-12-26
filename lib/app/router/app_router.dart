import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/auth/domain/auth_state.dart';
import '../../features/auth/presentation/auth_provider.dart';
import '../../features/auth/presentation/otp_verification_screen.dart';
import '../../features/auth/presentation/phone_entry_screen.dart';
import '../../features/chat/presentation/conversations_screen.dart';
import '../../features/chat/presentation/exchange_chat_screen.dart';
import '../../features/diagnostics/presentation/backend_diagnostics_screen.dart';
import '../../features/discovery/presentation/discover_intents_screen.dart';
import '../../features/home/presentation/home_placeholder_screen.dart';
import '../../features/identity/domain/identity_state.dart';
import '../../features/identity/presentation/delete_account_screen.dart';
import '../../features/identity/presentation/identity_provider.dart';
import '../../features/identity/presentation/identity_setup_screen.dart';
import '../../features/identity/presentation/profile_form_screen.dart';
import '../../features/intents/presentation/create_intent_screen.dart';
import '../../features/intents/presentation/intent_detail_screen.dart';
import '../../features/intents/presentation/my_intents_screen.dart';
import '../../features/matching/presentation/match_request_detail_screen.dart';
import '../../features/matching/presentation/matches_hub_screen.dart';
import '../../features/moderation/presentation/admin_user_report_detail_screen.dart';
import '../../features/moderation/presentation/admin_user_reports_queue_screen.dart';
import '../../features/moderation/presentation/moderation_dashboard_screen.dart';
import '../../features/moderation/presentation/moderation_provider.dart';
import '../../features/moderation/presentation/moderation_queue_screen.dart';
import '../../features/moderation/presentation/moderator_dispute_detail_screen.dart';
import '../../features/onboarding/presentation/splash_screen.dart';
import '../../features/onboarding/presentation/welcome_screen.dart';
import '../../features/profile/presentation/profile_placeholder_screen.dart';
import '../../features/settings/presentation/settings_placeholder_screen.dart';
import '../../features/shell/presentation/main_shell_screen.dart';
import '../../features/trust/presentation/blocked_users_screen.dart';
import '../config/env_config.dart';
import 'route_names.dart';

final _rootNavigatorKey = GlobalKey<NavigatorState>(debugLabel: 'root');

/// Duration the splash screen waits during foundation initialization.
/// Overridden in widget tests for fast deterministic startup verification.
final splashDelayProvider = Provider<Duration>((ref) {
  return const Duration(milliseconds: 600);
});

final appRouterProvider = Provider<GoRouter>((ref) {
  final refreshListenable = ref.watch(moderationRouterListenableProvider);
  final diagnosticsEnabled = ref.watch(
    envConfigProvider.select((c) => c.isDiagnosticsEnabled),
  );

  return GoRouter(
    navigatorKey: _rootNavigatorKey,
    initialLocation: RouteNames.splashPath,
    refreshListenable: refreshListenable,
    redirect: (context, state) {
      final authStatus = ref.read(authProvider).status;
      final location = state.matchedLocation;

      const publicAuthRoutes = {
        RouteNames.splashPath,
        RouteNames.welcomePath,
        RouteNames.phoneAuthPath,
        RouteNames.otpVerifyPath,
      };
      final isPublicAuthRoute = publicAuthRoutes.contains(location);
      final isDiagnostics = location == RouteNames.diagnosticsPath;

      if (isDiagnostics && !diagnosticsEnabled) {
        if (authStatus == AppAuthStatus.loading) {
          return RouteNames.splashPath;
        }
        return authStatus == AppAuthStatus.authenticated
            ? RouteNames.homePath
            : RouteNames.welcomePath;
      }

      if (authStatus == AppAuthStatus.loading) {
        if (location == RouteNames.splashPath ||
            (diagnosticsEnabled && isDiagnostics)) {
          return null;
        }
        return RouteNames.splashPath;
      }

      if (authStatus == AppAuthStatus.unauthenticated) {
        if (!isPublicAuthRoute && !(diagnosticsEnabled && isDiagnostics)) {
          return RouteNames.welcomePath;
        }
        return null;
      }

      if (authStatus == AppAuthStatus.authenticated) {
        if (diagnosticsEnabled && isDiagnostics) {
          return null;
        }

        final identityState = ref.read(identityProvider);
        if (identityState.status != IdentityProvisioningStatus.ready) {
          if (location == RouteNames.deleteAccountPath &&
              identityState.errorCode == 'account_pending_deletion') {
            return null;
          }
          return location == RouteNames.identitySetupPath
              ? null
              : RouteNames.identitySetupPath;
        }

        final profileCompleted =
            identityState.identity?.profileCompleted ?? false;
        if (!profileCompleted) {
          return location == RouteNames.profileSetupPath
              ? null
              : RouteNames.profileSetupPath;
        }

        if (isPublicAuthRoute ||
            location == RouteNames.identitySetupPath ||
            location == RouteNames.profileSetupPath) {
          return RouteNames.homePath;
        }

        final isModerationRoute =
            location == RouteNames.moderationPath ||
            location.startsWith('${RouteNames.moderationPath}/');
        if (isModerationRoute) {
          final modCap = ref.read(moderationCapabilityProvider);
          if (modCap.isLoading) {
            return location == RouteNames.moderationPath
                ? null
                : RouteNames.moderationPath;
          }
          if (modCap.requiresMfaStepUp) {
            return location == RouteNames.moderationPath
                ? null
                : RouteNames.moderationPath;
          }
          if (!modCap.canAccessModeration) {
            return RouteNames.homePath;
          }
          final isAdminReportsRoute =
              location == RouteNames.adminUserReportsPath ||
              location.startsWith('${RouteNames.adminUserReportsPath}/');
          if (isAdminReportsRoute && !modCap.capabilities.isAdmin) {
            return RouteNames.moderationPath;
          }
          return null;
        }
      }

      return null;
    },
    errorBuilder: (context, state) => const WelcomeScreen(),
    routes: [
      GoRoute(
        name: RouteNames.splash,
        path: RouteNames.splashPath,
        builder: (context, state) => const SplashScreen(),
      ),
      GoRoute(
        name: RouteNames.welcome,
        path: RouteNames.welcomePath,
        builder: (context, state) => const WelcomeScreen(),
      ),
      GoRoute(
        name: RouteNames.phoneAuth,
        path: RouteNames.phoneAuthPath,
        builder: (context, state) => const PhoneEntryScreen(),
      ),
      GoRoute(
        name: RouteNames.otpVerify,
        path: RouteNames.otpVerifyPath,
        builder: (context, state) => const OtpVerificationScreen(),
      ),
      if (diagnosticsEnabled)
        GoRoute(
          name: RouteNames.diagnostics,
          path: RouteNames.diagnosticsPath,
          builder: (context, state) => const BackendDiagnosticsScreen(),
        ),
      GoRoute(
        name: RouteNames.identitySetup,
        path: RouteNames.identitySetupPath,
        builder: (context, state) => const IdentitySetupScreen(),
      ),
      GoRoute(
        name: RouteNames.profileSetup,
        path: RouteNames.profileSetupPath,
        builder: (context, state) =>
            const ProfileFormScreen(isOnboarding: true),
      ),
      GoRoute(
        name: RouteNames.profileEdit,
        path: RouteNames.profileEditPath,
        builder: (context, state) =>
            const ProfileFormScreen(isOnboarding: false),
      ),
      GoRoute(
        name: RouteNames.intentCreate,
        path: RouteNames.intentCreatePath,
        builder: (context, state) => const CreateIntentScreen(),
      ),
      GoRoute(
        name: RouteNames.intentDetail,
        path: RouteNames.intentDetailPath,
        builder: (context, state) {
          final intentId = state.pathParameters['intentId'] ?? '';
          return IntentDetailScreen(intentId: intentId);
        },
      ),
      GoRoute(
        name: RouteNames.discover,
        path: RouteNames.discoverPath,
        builder: (context, state) {
          final intentId = state.uri.queryParameters['intentId'];
          return DiscoverIntentsScreen(initialIntentId: intentId);
        },
      ),
      GoRoute(
        name: RouteNames.matchDetail,
        path: RouteNames.matchDetailPath,
        builder: (context, state) {
          final requestId = state.pathParameters['requestId'] ?? '';
          return MatchRequestDetailScreen(requestId: requestId);
        },
      ),
      GoRoute(
        name: RouteNames.conversations,
        path: RouteNames.conversationsPath,
        builder: (context, state) => const ConversationsScreen(),
      ),
      GoRoute(
        name: RouteNames.chatThread,
        path: RouteNames.chatThreadPath,
        builder: (context, state) {
          final conversationId = state.pathParameters['conversationId'] ?? '';
          return ExchangeChatScreen(conversationId: conversationId);
        },
      ),
      GoRoute(
        name: RouteNames.exchangeChat,
        path: RouteNames.exchangeChatPath,
        builder: (context, state) {
          final requestId = state.pathParameters['requestId'] ?? '';
          return ExchangeChatScreen(matchRequestId: requestId);
        },
      ),
      GoRoute(
        name: RouteNames.blockedUsers,
        path: RouteNames.blockedUsersPath,
        builder: (context, state) => const BlockedUsersScreen(),
      ),
      GoRoute(
        name: RouteNames.deleteAccount,
        path: RouteNames.deleteAccountPath,
        builder: (context, state) => const DeleteAccountScreen(),
      ),
      GoRoute(
        name: RouteNames.moderation,
        path: RouteNames.moderationPath,
        builder: (context, state) => const ModerationDashboardScreen(),
      ),
      GoRoute(
        name: RouteNames.moderationQueue,
        path: RouteNames.moderationQueuePath,
        builder: (context, state) => const ModerationQueueScreen(),
      ),
      GoRoute(
        name: RouteNames.moderationDisputeDetail,
        path: RouteNames.moderationDisputeDetailPath,
        builder: (context, state) {
          final disputeId = state.pathParameters['disputeId'] ?? '';
          return ModeratorDisputeDetailScreen(disputeId: disputeId);
        },
      ),
      GoRoute(
        name: RouteNames.adminUserReports,
        path: RouteNames.adminUserReportsPath,
        builder: (context, state) => const AdminUserReportsQueueScreen(),
      ),
      GoRoute(
        name: RouteNames.adminUserReportDetail,
        path: RouteNames.adminUserReportDetailPath,
        builder: (context, state) {
          final reportId = state.pathParameters['reportId'] ?? '';
          return AdminUserReportDetailScreen(reportId: reportId);
        },
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) {
          return MainShellScreen(navigationShell: navigationShell);
        },
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                name: RouteNames.home,
                path: RouteNames.homePath,
                builder: (context, state) => const HomePlaceholderScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                name: RouteNames.intents,
                path: RouteNames.intentsPath,
                builder: (context, state) => const MyIntentsScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                name: RouteNames.matches,
                path: RouteNames.matchesPath,
                builder: (context, state) => const MatchesHubScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                name: RouteNames.profile,
                path: RouteNames.profilePath,
                builder: (context, state) => const ProfilePlaceholderScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                name: RouteNames.settings,
                path: RouteNames.settingsPath,
                builder: (context, state) => const SettingsPlaceholderScreen(),
              ),
            ],
          ),
        ],
      ),
    ],
  );
});
