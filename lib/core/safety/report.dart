import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../features/chat/models.dart';
import '../auth/auth_state.dart';
import '../theme/app_colors.dart';

/// The backend has no report endpoint, so a report is an email to the
/// administrators' support desk.
const kSupportEmail = 'support@nidustime.com';

enum ReportReason {
  spam('Spam'),
  harassment('Harassment'),
  inappropriate('Inappropriate content'),
  other('Other');

  const ReportReason(this.label);
  final String label;
}

/// Everything the support desk needs to find the content and the person.
class ReportDraft {
  const ReportDraft({
    required this.organization,
    required this.reporterName,
    required this.reporterId,
    required this.reportedName,
    required this.reportedId,
    required this.reason,
    this.reporterEmail = '',
    this.messageId,
    this.conversation = '',
    this.details = '',
  });

  final String organization;
  final String reporterName;
  final int reporterId;
  final String reporterEmail;
  final String reportedName;
  final int reportedId;

  /// Null when a person (not one message) is reported.
  final int? messageId;

  /// e.g. "channel:5" / "dm:12".
  final String conversation;
  final ReportReason reason;
  final String details;

  String get subject => messageId == null ? 'Report user: $reportedName' : 'Report message $messageId';

  String get body {
    final lines = <String>[
      'Organization: $organization',
      'Reporter: $reporterName (id $reporterId${reporterEmail.isEmpty ? '' : ', $reporterEmail'})',
      'Reported user: $reportedName (id $reportedId)',
      if (messageId != null) 'Message id: $messageId',
      if (conversation.isNotEmpty) 'Conversation: $conversation',
      'Reason: ${reason.label}',
      'Details: ${details.trim().isEmpty ? '-' : details.trim()}',
    ];
    return lines.join('\n');
  }

  /// `mailto:` link. Spaces are %20 (not "+"): mail apps show "+" literally.
  Uri get mailto => Uri.parse('mailto:$kSupportEmail?subject=${Uri.encodeComponent(subject)}&body=${Uri.encodeComponent(body)}');
}

typedef UrlOpener = Future<bool> Function(Uri uri);

Future<bool> _openExternally(Uri uri) => launchUrl(uri);

/// Opens the prefilled email. False when no mail app could open it.
Future<bool> sendReport(ReportDraft draft, {UrlOpener open = _openExternally}) async {
  try {
    return await open(draft.mailto);
  } catch (_) {
    return false;
  }
}

/// Asks for a reason, opens the email and, when no mail app is available,
/// shows the address. [message] set means that one message is reported.
Future<void> showReportFlow(
  BuildContext context,
  WidgetRef ref, {
  required ChatUser reported,
  ChatMessage? message,
  ConvRef? conv,
}) async {
  final picked = await showModalBottomSheet<(ReportReason, String)>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    builder: (_) => _ReportSheet(reportedName: reported.name, isMessage: message != null),
  );
  if (picked == null || !context.mounted) return;
  final s = ref.read(sessionProvider);
  final ok = await sendReport(ReportDraft(
    organization: s.tenant,
    reporterName: s.userName,
    reporterId: s.userId,
    reporterEmail: s.email,
    reportedName: reported.name,
    reportedId: reported.id,
    messageId: message?.id,
    conversation: (conv ?? message?.conv)?.key ?? '',
    reason: picked.$1,
    details: picked.$2,
  ));
  if (!context.mounted) return;
  if (ok) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Report ready to send. Send the email to finish.')));
    return;
  }
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Send your report by email'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('No mail app could be opened on this device. Email your report to:'),
        const SizedBox(height: 10),
        SelectableText(kSupportEmail, style: TextStyle(fontWeight: FontWeight.w700, color: ctx.c.primary)),
        const SizedBox(height: 10),
        const Text('Say who you are reporting and why, and include the message id if one message.'),
      ]),
      actions: [
        TextButton(
          onPressed: () async {
            await Clipboard.setData(const ClipboardData(text: kSupportEmail));
            if (ctx.mounted) Navigator.pop(ctx);
          },
          child: const Text('Copy address'),
        ),
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
      ],
    ),
  );
}

class _ReportSheet extends StatefulWidget {
  const _ReportSheet({required this.reportedName, required this.isMessage});
  final String reportedName;
  final bool isMessage;

  @override
  State<_ReportSheet> createState() => _ReportSheetState();
}

class _ReportSheetState extends State<_ReportSheet> {
  ReportReason? _reason;
  final _details = TextEditingController();

  @override
  void dispose() {
    _details.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(16, 4, 16, 12 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(widget.isMessage ? 'Report message' : 'Report ${widget.reportedName}', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: c.text)),
          const SizedBox(height: 2),
          Text('Why are you reporting ${widget.isMessage ? 'this message from ${widget.reportedName}' : 'this person'}?', style: TextStyle(fontSize: 13.5, color: c.text2)),
          const SizedBox(height: 6),
          RadioGroup<ReportReason>(
            groupValue: _reason,
            onChanged: (v) => setState(() => _reason = v),
            child: Column(children: [
              for (final r in ReportReason.values)
                RadioListTile<ReportReason>(dense: true, contentPadding: EdgeInsets.zero, value: r, title: Text(r.label)),
            ]),
          ),
          TextField(
            controller: _details,
            maxLines: 3,
            maxLength: 500,
            decoration: const InputDecoration(hintText: 'Details (optional)'),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _reason == null ? null : () => Navigator.pop(context, (_reason!, _details.text.trim())),
              child: const Text('Continue'),
            ),
          ),
        ]),
      ),
    );
  }
}
