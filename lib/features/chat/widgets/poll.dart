import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/json.dart';
import '../../../core/auth/auth_state.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/ui/kit.dart';
import '../models.dart';

typedef PollDraft = ({String question, List<String> options, bool multiple, bool anonymous, int? closesInHours});

/// Poll composer. Returns the draft, or null when cancelled.
Future<PollDraft?> showCreatePoll(BuildContext context) => showModalBottomSheet<PollDraft>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      builder: (_) => const _CreatePoll(),
    );

class _CreatePoll extends StatefulWidget {
  const _CreatePoll();

  @override
  State<_CreatePoll> createState() => _CreatePollState();
}

class _CreatePollState extends State<_CreatePoll> {
  final _q = TextEditingController();
  final _opts = [TextEditingController(), TextEditingController()];
  bool _multiple = false;
  bool _anonymous = false;
  int? _closes;

  static const _closeChoices = <int?, String>{null: 'Never', 1: '1 hour', 24: '1 day', 72: '3 days', 168: '1 week'};

  List<String> get _filled => _opts.map((c) => c.text.trim()).where((t) => t.isNotEmpty).toList();
  bool get _valid => _q.text.trim().isNotEmpty && _filled.length >= 2 && _filled.toSet().length == _filled.length;

  @override
  void dispose() {
    _q.dispose();
    for (final c in _opts) {
      c.dispose();
    }
    super.dispose();
  }

  void _onOptionChanged(int i) {
    // A new empty row appears once the last one is used (max 10).
    if (i == _opts.length - 1 && _opts[i].text.isNotEmpty && _opts.length < 10) _opts.add(TextEditingController());
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final dupes = _filled.toSet().length != _filled.length;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 4, 16, 12), children: [
            Row(children: [
              Text('Create poll', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: c.text)),
              const Spacer(),
              FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(72, 40)),
                onPressed: _valid
                    ? () => Navigator.pop(context, (
                          question: _q.text.trim(),
                          options: _filled,
                          multiple: _multiple,
                          anonymous: _anonymous,
                          closesInHours: _closes,
                        ))
                    : null,
                child: const Text('Send'),
              ),
            ]),
            const SizedBox(height: 10),
            TextField(
              controller: _q,
              autofocus: true,
              maxLength: 500,
              minLines: 1,
              maxLines: 3,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Question', counterText: ''),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            Text('Options', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: c.text2)),
            const SizedBox(height: 4),
            for (var i = 0; i < _opts.length; i++)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: TextField(
                  controller: _opts[i],
                  maxLength: 200,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(
                    hintText: 'Option ${i + 1}',
                    counterText: '',
                    isDense: true,
                    suffixIcon: _opts.length > 2 && i < _opts.length - 1
                        ? IconButton(
                            icon: Icon(Icons.close_rounded, size: 18, color: c.text3),
                            onPressed: () => setState(() => _opts.removeAt(i).dispose()),
                          )
                        : null,
                  ),
                  onChanged: (_) => _onOptionChanged(i),
                ),
              ),
            if (dupes) Padding(padding: const EdgeInsets.only(top: 6), child: Text('Options must be different', style: TextStyle(color: c.danger, fontSize: 12.5))),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: const Text('Allow multiple answers'),
              value: _multiple,
              onChanged: (v) => setState(() => _multiple = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: const Text('Anonymous votes'),
              subtitle: const Text('Hide who voted for what'),
              value: _anonymous,
              onChanged: (v) => setState(() => _anonymous = v),
            ),
            Row(children: [
              Expanded(child: Text('Closes', style: TextStyle(fontSize: 14, color: c.text))),
              DropdownButton<int?>(
                value: _closes,
                underline: const SizedBox(),
                items: [for (final e in _closeChoices.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                onChanged: (v) => setState(() => _closes = v),
              ),
            ]),
          ]),
        ),
      ),
    );
  }
}

/// Poll inside a message: tap an option to vote; after voting (or once
/// closed) each option shows a result bar.
class PollCard extends ConsumerWidget {
  const PollCard({
    super.key,
    required this.poll,
    required this.fg,
    required this.meta,
    required this.accent,
    required this.onVote,
    this.onClose,
  });

  final Poll poll;
  final Color fg;
  final Color meta;
  final Color accent;
  final void Function(Set<int> optionIds) onVote;

  /// Shown to people allowed to close it (the creator); null hides it.
  final VoidCallback? onClose;

  void _tap(PollOption o) {
    if (poll.isClosed) return;
    final mine = poll.options.where((x) => x.mine).map((x) => x.id).toSet();
    if (poll.multiple) {
      mine.contains(o.id) ? mine.remove(o.id) : mine.add(o.id);
      onVote(mine);
    } else {
      // Tapping your own choice again takes the vote back.
      onVote(mine.contains(o.id) ? <int>{} : {o.id});
    }
  }

  /// Voter names per option (`GET chat/polls/{id}`; hidden when anonymous).
  Future<void> _showVotes(BuildContext context, WidgetRef ref) async {
    List<Map<String, dynamic>> options = const [];
    String? error;
    try {
      options = asList(asMap(unwrap(await ref.read(apiProvider).get('chat/polls/${poll.id}')))['options']).map(asMap).toList();
    } catch (e) {
      error = 'Could not load votes';
    }
    if (!context.mounted) return;
    final c = context.c;
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 0, 20, 12), children: [
          Text(poll.question, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          if (error != null) Text(error, style: TextStyle(color: c.text2)),
          for (final o in options) ...[
            Padding(
              padding: const EdgeInsets.only(top: 10, bottom: 4),
              child: Row(children: [
                Expanded(child: Text(asStr(o['option_text']), style: TextStyle(fontWeight: FontWeight.w600, color: c.text))),
                Text('${asInt(o['vote_count'])}', style: TextStyle(color: c.text2, fontWeight: FontWeight.w600)),
              ]),
            ),
            if (asList(o['voters']).isEmpty)
              Text('No votes', style: TextStyle(fontSize: 13, color: c.text3))
            else
              for (final v in asList(o['voters']).map(asMap))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(children: [
                    Avatar(name: asStr(v['name']), size: 26),
                    const SizedBox(width: 10),
                    Text(asStr(v['name']), style: TextStyle(fontSize: 14, color: c.text)),
                  ]),
                ),
            Divider(color: c.divider),
          ],
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final total = poll.totalVotes;
    final showResults = poll.hasVoted || poll.isClosed;
    final top = poll.options.fold<int>(0, (a, o) => o.votes > a ? o.votes : a);

    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 230, maxWidth: 300),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.only(top: 2), child: Icon(Icons.poll_rounded, size: 18, color: accent)),
          const SizedBox(width: 6),
          Expanded(child: Text(poll.question, style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: fg, height: 1.3))),
        ]),
        const SizedBox(height: 2),
        Text(
          [
            poll.isClosed ? 'Poll closed' : (poll.multiple ? 'Select one or more' : 'Select one'),
            if (poll.anonymous) 'anonymous',
          ].join(' · '),
          style: TextStyle(fontSize: 12, color: meta),
        ),
        const SizedBox(height: 6),
        for (final o in poll.options)
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: poll.isClosed ? null : () => _tap(o),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(
                    poll.multiple
                        ? (o.mine ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded)
                        : (o.mine ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded),
                    size: 20,
                    color: o.mine ? accent : meta,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(
                        child: Text(o.text,
                            style: TextStyle(fontSize: 14.5, color: fg, fontWeight: showResults && o.votes == top && top > 0 ? FontWeight.w700 : FontWeight.w500)),
                      ),
                      if (showResults) Text('${o.votes}', style: TextStyle(fontSize: 13, color: meta, fontWeight: FontWeight.w600)),
                    ]),
                    const SizedBox(height: 5),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(end: showResults && total > 0 ? o.votes / total : 0),
                        duration: const Duration(milliseconds: 350),
                        curve: Curves.easeOutCubic,
                        builder: (_, v, _) => LinearProgressIndicator(
                          value: v,
                          minHeight: 6,
                          color: accent,
                          backgroundColor: meta.withValues(alpha: 0.2),
                        ),
                      ),
                    ),
                  ]),
                ),
              ]),
            ),
          ),
        const SizedBox(height: 4),
        Row(children: [
          Text('$total ${total == 1 ? 'vote' : 'votes'}', style: TextStyle(fontSize: 12, color: meta)),
          if (poll.closesAt != null && !poll.isClosed) ...[
            Text(' · closes ${_until(poll.closesAt!)}', style: TextStyle(fontSize: 12, color: meta)),
          ],
          const Spacer(),
          if (!poll.anonymous && total > 0 && poll.id > 0)
            TextButton(
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 6), foregroundColor: accent),
              onPressed: () => _showVotes(context, ref),
              child: const Text('View votes', style: TextStyle(fontSize: 12.5)),
            ),
          if (onClose != null && !poll.isClosed)
            TextButton(
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 6), foregroundColor: accent),
              onPressed: onClose,
              child: const Text('Close poll', style: TextStyle(fontSize: 12.5)),
            ),
        ]),
      ]),
    );
  }

  static String _until(DateTime t) {
    final d = t.difference(DateTime.now());
    if (d.inDays >= 1) return 'in ${d.inDays}d';
    if (d.inHours >= 1) return 'in ${d.inHours}h';
    return 'in ${d.inMinutes.clamp(1, 59)}m';
  }
}
