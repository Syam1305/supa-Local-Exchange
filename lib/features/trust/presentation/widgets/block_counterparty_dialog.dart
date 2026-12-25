import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/app_tokens.dart';
import '../../domain/blocked_user.dart';
import '../trust_provider.dart';

/// Opens a confirmation dialog to block a counterparty using their public
/// `LEX-XXXXXX` ID without exposing internal UUIDs or notifying the peer.
Future<BlockCounterpartyResult?> showBlockCounterpartyDialog({
  required BuildContext context,
  required String counterpartyPublicId,
  required String counterpartyDisplayName,
}) {
  return showDialog<BlockCounterpartyResult>(
    context: context,
    barrierDismissible: false,
    builder: (dialogCtx) => _BlockCounterpartyDialog(
      counterpartyPublicId: counterpartyPublicId,
      counterpartyDisplayName: counterpartyDisplayName,
    ),
  );
}

class _BlockCounterpartyDialog extends ConsumerStatefulWidget {
  const _BlockCounterpartyDialog({
    required this.counterpartyPublicId,
    required this.counterpartyDisplayName,
  });

  final String counterpartyPublicId;
  final String counterpartyDisplayName;

  @override
  ConsumerState<_BlockCounterpartyDialog> createState() =>
      _BlockCounterpartyDialogState();
}

class _BlockCounterpartyDialogState
    extends ConsumerState<_BlockCounterpartyDialog> {
  final _formKey = GlobalKey<FormState>();
  final _reasonController = TextEditingController();
  String? _localError;

  @override
  void dispose() {
    _reasonController.dispose();
    super.dispose();
  }

  Future<void> _confirmBlock() async {
    if (ref.read(blockedUsersProvider).isSubmitting) return;
    setState(() => _localError = null);
    if (!(_formKey.currentState?.validate() ?? false)) return;

    final result = await ref
        .read(blockedUsersProvider.notifier)
        .blockCounterparty(
          counterpartyPublicId: widget.counterpartyPublicId,
          reason: _reasonController.text,
        );

    if (!mounted) return;
    if (result != null) {
      Navigator.of(context).pop(result);
    } else {
      setState(() {
        _localError =
            ref.read(blockedUsersProvider).actionErrorMessage ??
            'Could not block this user right now.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isSubmitting = ref.watch(
      blockedUsersProvider.select((s) => s.isSubmitting),
    );
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;

    return AlertDialog(
      title: const Text('Block User?'),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Block ${widget.counterpartyDisplayName} (${widget.counterpartyPublicId})?',
                style: textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                'Blocking hides them from your discovery results and disables new match acceptances, meeting proposals, completion confirmations, and new messages. Existing chat history, cancellation, and dispute options remain available. The other user is not notified.',
                style: textTheme.bodySmall,
              ),
              const SizedBox(height: AppSpacing.md),
              TextFormField(
                controller: _reasonController,
                enabled: !isSubmitting,
                maxLength: TrustValidator.maxReasonLength,
                maxLines: 2,
                validator: TrustValidator.validateReason,
                decoration: const InputDecoration(
                  labelText: 'Private note / reason (optional)',
                  hintText: 'Only visible in your Blocked Users list.',
                ),
              ),
              if (_localError != null) ...[
                const SizedBox(height: AppSpacing.xs),
                Text(
                  _localError!,
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.error,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: isSubmitting ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: isSubmitting ? null : _confirmBlock,
          child: isSubmitting
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Block User'),
        ),
      ],
    );
  }
}
