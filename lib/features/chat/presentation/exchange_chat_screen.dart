import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/router/route_names.dart';
import '../../../app/theme/app_tokens.dart';
import '../../../core/money/paise_formatter.dart';
import '../../../core/widgets/lex_state_views.dart';
import '../../../core/widgets/non_custodial_banner.dart';
import '../../intents/presentation/widgets/intent_status_badge.dart';
import '../../matching/presentation/matches_provider.dart';
import '../../trust/presentation/trust_provider.dart';
import '../../trust/presentation/widgets/block_counterparty_dialog.dart';
import '../../trust/presentation/widgets/submit_report_sheet.dart';
import '../domain/chat_message.dart';
import '../domain/chat_state.dart';
import '../domain/exchange_conversation.dart';
import 'chat_provider.dart';

/// Exchange coordination chat screen supporting opening by [conversationId]
/// or by [matchRequestId] (ensuring an active conversation for its allocation).
class ExchangeChatScreen extends ConsumerStatefulWidget {
  const ExchangeChatScreen({
    super.key,
    this.conversationId,
    this.matchRequestId,
  }) : assert(
         conversationId != null || matchRequestId != null,
         'Provide conversationId or matchRequestId.',
       );

  final String? conversationId;
  final String? matchRequestId;

  @override
  ConsumerState<ExchangeChatScreen> createState() => _ExchangeChatScreenState();
}

class _ExchangeChatScreenState extends ConsumerState<ExchangeChatScreen> {
  final _messageController = TextEditingController();
  String? _resolvedAllocationError;

  @override
  void initState() {
    super.initState();
    Future<void>.microtask(_initializeThread);
  }

  @override
  void didUpdateWidget(covariant ExchangeChatScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.conversationId != widget.conversationId ||
        oldWidget.matchRequestId != widget.matchRequestId) {
      Future<void>.microtask(_initializeThread);
    }
  }

  @override
  void dispose() {
    _messageController.dispose();
    super.dispose();
  }

  Future<void> _initializeThread() async {
    if (!mounted) return;
    setState(() => _resolvedAllocationError = null);

    if (widget.conversationId != null &&
        widget.conversationId!.trim().isNotEmpty) {
      await ref
          .read(chatThreadProvider.notifier)
          .openByConversationId(widget.conversationId!);
      return;
    }

    final reqId = widget.matchRequestId?.trim() ?? '';
    if (reqId.isEmpty) {
      setState(() {
        _resolvedAllocationError = 'Match request reference is missing.';
      });
      return;
    }

    var record = ref.read(matchesProvider).findById(reqId);
    if (record == null) {
      await ref.read(matchesProvider.notifier).refresh();
      if (!mounted) return;
      record = ref.read(matchesProvider).findById(reqId);
    }

    final alloc = record?.allocation;
    if (alloc == null) {
      setState(() {
        _resolvedAllocationError =
            'Chat opens once a match request has been accepted.';
      });
      return;
    }

    final existingConvId = alloc.conversation?.id;
    if (existingConvId != null && existingConvId.isNotEmpty) {
      await ref
          .read(chatThreadProvider.notifier)
          .openByConversationId(existingConvId);
    } else {
      await ref.read(chatThreadProvider.notifier).openByAllocationId(alloc.id);
    }
  }

  Future<void> _sendCurrentText() async {
    final text = _messageController.text;
    final sent = await ref.read(chatThreadProvider.notifier).sendMessage(text);
    if (sent && mounted) {
      _messageController.clear();
    }
  }

  Future<void> _confirmDeleteMessage(ChatMessage msg) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('Delete Message?'),
        content: const Text(
          'This removes the message text from both participants views.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await ref.read(chatThreadProvider.notifier).deleteMessage(msg.id);
    }
  }

  Future<void> _handleBlockToggle(ExchangeConversationSummary conv) async {
    if (conv.isCounterpartyBlockedByMe) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogCtx) => AlertDialog(
          title: const Text('Unblock User?'),
          content: Text(
            'Unblock ${conv.counterpartyDisplayName} (${conv.counterpartyPublicId}) to allow matching and messaging again?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogCtx).pop(true),
              child: const Text('Unblock'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      final res = await ref
          .read(blockedUsersProvider.notifier)
          .unblockCounterparty(counterpartyPublicId: conv.counterpartyPublicId);
      if (!mounted) return;
      final msg = res != null
          ? 'Unblocked ${conv.counterpartyPublicId}.'
          : (ref.read(blockedUsersProvider).actionErrorMessage ??
                'Could not unblock user right now.');
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      return;
    }

    final blocked = await showBlockCounterpartyDialog(
      context: context,
      counterpartyPublicId: conv.counterpartyPublicId,
      counterpartyDisplayName: conv.counterpartyDisplayName,
    );
    if (blocked != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Blocked ${blocked.blockedPublicId}.')),
      );
    }
  }

  Future<void> _openReportSheet(ExchangeConversationSummary conv) async {
    await showSubmitReportSheet(
      context: context,
      reportedPublicId: conv.counterpartyPublicId,
      counterpartyDisplayName: conv.counterpartyDisplayName,
      allocationId: conv.allocationId,
      conversationId: conv.id,
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(chatThreadProvider);
    final conv = state.conversation;

    final titleText = conv != null
        ? '${conv.counterpartyDisplayName} (${conv.counterpartyPublicId})'
        : 'Exchange Chat';

    return Scaffold(
      appBar: AppBar(
        title: Text(titleText),
        actions: [
          if (conv != null && conv.matchRequestId.isNotEmpty)
            IconButton(
              tooltip: 'View Match Details',
              onPressed: () => context.push(
                RouteNames.matchDetailPathFor(conv.matchRequestId),
              ),
              icon: const Icon(Icons.handshake_outlined),
            ),
          IconButton(
            tooltip: 'Refresh Chat',
            onPressed: state.isLoading
                ? null
                : () => ref.read(chatThreadProvider.notifier).refresh(),
            icon: const Icon(Icons.refresh_rounded),
          ),
          if (conv != null)
            PopupMenuButton<String>(
              tooltip: 'Safety Options',
              onSelected: (value) {
                if (value == 'toggle_block') {
                  _handleBlockToggle(conv);
                } else if (value == 'report') {
                  _openReportSheet(conv);
                }
              },
              itemBuilder: (ctx) => [
                PopupMenuItem<String>(
                  value: 'toggle_block',
                  child: Row(
                    children: [
                      Icon(
                        conv.isCounterpartyBlockedByMe
                            ? Icons.lock_open_rounded
                            : Icons.block_outlined,
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Text(
                        conv.isCounterpartyBlockedByMe
                            ? 'Unblock User'
                            : 'Block User',
                      ),
                    ],
                  ),
                ),
                const PopupMenuItem<String>(
                  value: 'report',
                  child: Row(
                    children: [
                      Icon(Icons.flag_outlined),
                      SizedBox(width: AppSpacing.sm),
                      Text('Report User'),
                    ],
                  ),
                ),
              ],
            ),
        ],
      ),
      body: SafeArea(child: _buildBody(context, state, conv)),
    );
  }

  Widget _buildBody(
    BuildContext context,
    ChatThreadState state,
    ExchangeConversationSummary? conv,
  ) {
    if (_resolvedAllocationError != null) {
      return LexEmptyState(
        icon: Icons.chat_bubble_outline_rounded,
        title: 'Chat Not Ready',
        description: _resolvedAllocationError!,
        actionLabel: 'Back',
        onAction: () {
          if (context.canPop()) context.pop();
        },
      );
    }

    if (state.isLoading && !state.hasLoaded) {
      return const LexLoadingIndicator(message: 'Loading exchange chat...');
    }

    if (state.errorMessage != null && !state.hasLoaded) {
      return LexErrorState(
        title: 'Unable to Load Chat',
        message: state.errorMessage!,
        onRetry: _initializeThread,
      );
    }

    if (state.errorMessage != null && conv == null) {
      return LexErrorState(
        title: 'Unable to Load Chat',
        message: state.errorMessage!,
        onRetry: _initializeThread,
      );
    }

    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            AppSpacing.sm,
            AppSpacing.md,
            0,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const NonCustodialBanner(compact: true),
              if (conv != null) ...[
                const SizedBox(height: AppSpacing.xs),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.md,
                      vertical: AppSpacing.sm,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${PaiseFormatter.formatInr(conv.allocatedAmountPaise)} • ${conv.swapRoleLabel}',
                            style: textTheme.labelLarge?.copyWith(
                              color: colorScheme.primary,
                            ),
                          ),
                        ),
                        Text(
                          conv.isActive ? 'Active' : 'Read-only',
                          style: textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: conv.isActive
                                ? colorScheme.primary
                                : colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        Expanded(
          child: state.messages.isEmpty
              ? const LexEmptyState(
                  icon: Icons.forum_outlined,
                  title: 'Start Coordinating',
                  description:
                      'Send a short message to align on your public meeting point and timing.',
                )
              : ListView.builder(
                  padding: AppSpacing.screenPadding,
                  itemCount: state.messages.length + (state.hasMore ? 1 : 0),
                  itemBuilder: (context, index) {
                    if (state.hasMore && index == 0) {
                      return Padding(
                        padding: const EdgeInsets.only(bottom: AppSpacing.md),
                        child: Center(
                          child: TextButton.icon(
                            onPressed: state.isLoadingMore
                                ? null
                                : () => ref
                                      .read(chatThreadProvider.notifier)
                                      .loadOlderMessages(),
                            icon: const Icon(Icons.history_rounded),
                            label: Text(
                              state.isLoadingMore
                                  ? 'Loading earlier messages...'
                                  : 'Load Earlier Messages',
                            ),
                          ),
                        ),
                      );
                    }
                    final msgIndex = state.hasMore ? index - 1 : index;
                    final msg = state.messages[msgIndex];
                    return _MessageBubble(
                      message: msg,
                      canDelete:
                          (conv?.isActive ?? false) &&
                          msg.isMine &&
                          !msg.isDeleted &&
                          !msg.hasFailed,
                      onRetry: msg.hasFailed && msg.bodyText != null
                          ? () => ref
                                .read(chatThreadProvider.notifier)
                                .sendMessage(
                                  msg.bodyText!,
                                  retryClientMessageId: msg.clientMessageId,
                                )
                          : null,
                      onDelete: () => _confirmDeleteMessage(msg),
                    );
                  },
                ),
        ),
        if (state.composerErrorMessage != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                state.composerErrorMessage!,
                style: textTheme.bodySmall?.copyWith(color: colorScheme.error),
              ),
            ),
          ),
        if (conv != null && conv.isCounterpartyBlockedByMe)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.all(AppSpacing.md),
            padding: const EdgeInsets.all(AppSpacing.md),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'You blocked this user. Messaging is paused while this block is active. Unblock from the menu or Settings → Blocked Users to resume coordination.',
                  style: textTheme.bodyMedium,
                ),
                const SizedBox(height: AppSpacing.xs),
                TextButton(
                  onPressed: () => _handleBlockToggle(conv),
                  child: const Text('Unblock User'),
                ),
              ],
            ),
          )
        else if (conv != null && conv.isReadOnly)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.all(AppSpacing.md),
            padding: const EdgeInsets.all(AppSpacing.md),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
            child: Text(
              'This conversation is read-only because the exchange is completed, cancelled, expired, or under dispute review.',
              style: textTheme.bodyMedium,
            ),
          )
        else
          _MessageComposer(
            controller: _messageController,
            isSending: state.isSending,
            enabled: state.canSendMessages,
            onChanged: (_) =>
                ref.read(chatThreadProvider.notifier).clearComposerError(),
            onSend: _sendCurrentText,
          ),
      ],
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({
    required this.message,
    required this.canDelete,
    this.onRetry,
    required this.onDelete,
  });

  final ChatMessage message;
  final bool canDelete;
  final VoidCallback? onRetry;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final isMine = message.isMine;

    final bubbleColor = message.hasFailed
        ? colorScheme.errorContainer
        : isMine
        ? colorScheme.primaryContainer
        : colorScheme.surfaceContainerHighest;

    final textColor = message.hasFailed
        ? colorScheme.onErrorContainer
        : isMine
        ? colorScheme.onPrimaryContainer
        : colorScheme.onSurface;

    return Align(
      alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320),
        child: Container(
          margin: const EdgeInsets.only(bottom: AppSpacing.sm),
          padding: const EdgeInsets.all(AppSpacing.sm),
          decoration: BoxDecoration(
            color: bubbleColor,
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    isMine ? 'You' : message.senderPublicId,
                    style: textTheme.labelSmall?.copyWith(
                      color: textColor,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (canDelete) ...[
                    const SizedBox(width: AppSpacing.xs),
                    InkWell(
                      onTap: onDelete,
                      child: Tooltip(
                        message: 'Delete message',
                        child: Icon(
                          Icons.delete_outline_rounded,
                          size: 16,
                          color: textColor,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: AppSpacing.xxs),
              Text(
                message.isDeleted
                    ? 'Message deleted'
                    : (message.bodyText ?? ''),
                style: textTheme.bodyMedium?.copyWith(
                  color: textColor,
                  fontStyle: message.isDeleted
                      ? FontStyle.italic
                      : FontStyle.normal,
                ),
              ),
              const SizedBox(height: AppSpacing.xxs),
              Text(
                formatShortDateTime(message.createdAt),
                style: textTheme.labelSmall?.copyWith(
                  color: textColor.withValues(alpha: 0.78),
                ),
              ),
              if (message.hasFailed && onRetry != null) ...[
                const SizedBox(height: AppSpacing.xxs),
                TextButton.icon(
                  onPressed: onRetry,
                  style: TextButton.styleFrom(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(48, 32),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  icon: Icon(Icons.refresh_rounded, size: 16, color: textColor),
                  label: Text(
                    'Failed — Tap to Retry',
                    style: textTheme.labelSmall?.copyWith(
                      color: textColor,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _MessageComposer extends StatelessWidget {
  const _MessageComposer({
    required this.controller,
    required this.isSending,
    required this.enabled,
    required this.onChanged,
    required this.onSend,
  });

  final TextEditingController controller;
  final bool isSending;
  final bool enabled;
  final ValueChanged<String> onChanged;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.xs,
        AppSpacing.md,
        AppSpacing.md,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: TextField(
              controller: controller,
              enabled: enabled && !isSending,
              minLines: 1,
              maxLines: 4,
              maxLength: MessageValidator.maxBodyLength,
              textInputAction: TextInputAction.newline,
              onChanged: onChanged,
              decoration: const InputDecoration(
                hintText: 'Message your match peer...',
                counterText: '',
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.xs),
          SizedBox(
            height: AppSpacing.minTouchTarget,
            width: AppSpacing.minTouchTarget,
            child: FilledButton(
              onPressed: (enabled && !isSending) ? onSend : null,
              style: FilledButton.styleFrom(padding: EdgeInsets.zero),
              child: isSending
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(
                      Icons.send_rounded,
                      semanticLabel: 'Send Message',
                    ),
            ),
          ),
        ],
      ),
    );
  }
}
