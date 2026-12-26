/// Canonical GoRouter paths and route names for Stage 1 foundation.
class RouteNames {
  const RouteNames._();

  static const String splash = 'splash';
  static const String splashPath = '/splash';

  static const String welcome = 'welcome';
  static const String welcomePath = '/welcome';

  static const String phoneAuth = 'phoneAuth';
  static const String phoneAuthPath = '/auth/phone';

  static const String otpVerify = 'otpVerify';
  static const String otpVerifyPath = '/auth/otp';

  static const String home = 'home';
  static const String homePath = '/home';

  static const String intents = 'intents';
  static const String intentsPath = '/intents';

  static const String intentCreate = 'intentCreate';
  static const String intentCreatePath = '/intents/create';

  static const String intentDetail = 'intentDetail';
  static const String intentDetailPath = '/intents/:intentId';

  static String intentDetailPathFor(String intentId) => '/intents/$intentId';

  static const String discover = 'discover';
  static const String discoverPath = '/discover';

  static String discoverForIntentPath(String intentId) =>
      '/discover?intentId=${Uri.encodeQueryComponent(intentId)}';

  static const String matches = 'matches';
  static const String matchesPath = '/matches';

  static const String matchDetail = 'matchDetail';
  static const String matchDetailPath = '/matches/:requestId';

  static String matchDetailPathFor(String requestId) => '/matches/$requestId';

  static const String conversations = 'conversations';
  static const String conversationsPath = '/chats';

  static const String chatThread = 'chatThread';
  static const String chatThreadPath = '/chats/:conversationId';

  static String chatThreadPathFor(String conversationId) =>
      '/chats/${Uri.encodeComponent(conversationId)}';

  static const String exchangeChat = 'exchangeChat';
  static const String exchangeChatPath = '/matches/:requestId/chat';

  static String exchangeChatPathFor(String requestId) =>
      '/matches/${Uri.encodeComponent(requestId)}/chat';

  static const String identitySetup = 'identitySetup';
  static const String identitySetupPath = '/identity-setup';

  static const String profileSetup = 'profileSetup';
  static const String profileSetupPath = '/profile/setup';

  static const String profileEdit = 'profileEdit';
  static const String profileEditPath = '/profile/edit';

  static const String profile = 'profile';
  static const String profilePath = '/profile';

  static const String settings = 'settings';
  static const String settingsPath = '/settings';

  static const String blockedUsers = 'blockedUsers';
  static const String blockedUsersPath = '/settings/blocked-users';

  static const String deleteAccount = 'deleteAccount';
  static const String deleteAccountPath = '/settings/delete-account';

  static const String moderation = 'moderation';
  static const String moderationPath = '/moderation';

  static const String moderationQueue = 'moderationQueue';
  static const String moderationQueuePath = '/moderation/queue';

  static const String moderationDisputeDetail = 'moderationDisputeDetail';
  static const String moderationDisputeDetailPath =
      '/moderation/disputes/:disputeId';

  static String moderationDisputeDetailPathFor(String disputeId) =>
      '/moderation/disputes/${Uri.encodeComponent(disputeId)}';

  static const String adminUserReports = 'adminUserReports';
  static const String adminUserReportsPath = '/moderation/reports';

  static const String adminUserReportDetail = 'adminUserReportDetail';
  static const String adminUserReportDetailPath =
      '/moderation/reports/:reportId';

  static String adminUserReportDetailPathFor(String reportId) =>
      '/moderation/reports/${Uri.encodeComponent(reportId)}';

  static const String diagnostics = 'diagnostics';
  static const String diagnosticsPath = '/diagnostics';
}
