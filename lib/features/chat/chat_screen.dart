import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../calls/call_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/json.dart';
import '../../core/auth/auth_state.dart';
import '../../core/realtime/reverb_client.dart';
import '../../core/safety/ai_consent.dart';
import '../../core/safety/block_actions.dart';
import '../../core/safety/blocked_users.dart';
import '../../core/safety/report.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/chat_theme.dart';
import '../../core/ui/kit.dart';
import '../../core/ui/timu_mascot.dart';
import '../inbox/inbox_controller.dart';
import 'chat_controller.dart';
import 'models.dart';
import 'presence.dart';
import '../../core/api/api_client.dart';
import 'widgets/forward_picker.dart';
import 'widgets/input_bar.dart';
import 'widgets/pinned.dart';
import 'widgets/media.dart';
import 'widgets/message_actions.dart';
import 'widgets/message_bubble.dart';
import 'widgets/poll.dart';
import 'conv_info_screen.dart';
import '../nexa/assistant_commands.dart';
import '../nexa/nexa_extras.dart';
import '../nexa/nexa_history_screen.dart';
import '../search/search_screen.dart';

class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({super.key, required this.conv, this.unreadAtOpen = 0, this.prefill, this.embedded = false, this.thread, this.jumpTo, this.openThread});
  final ConvRef conv;

  /// Root message: show this channel thread instead of the main list.
  final ChatMessage? thread;

  /// Message to scroll to once loaded (starred, search, notification).
  final int? jumpTo;

  /// Channel thread root to open once loaded (notification deep link).
  final int? openThread;

  /// Unread count when opened, for the "Unread messages" divider.
  final int unreadAtOpen;

  /// Text to put in the composer (e.g. a question from search for Nexa).
  final String? prefill;

  /// Shown inside a tab (no back button).
  final bool embedded;

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  final _scroll = ScrollController();
  final _input = GlobalKey<InputBarState>();
  ChatMessage? _replyTo;
  ChatMessage? _editing;

  bool get _inThread => widget.thread != null;

  AutoDisposeStateNotifierProvider<ChatController, ChatState> get _prov =>
      _inThread ? threadProvider((widget.conv, widget.thread!.id)) : chatProvider(widget.conv);

  void _openThread(ChatMessage root) => Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(
        builder: (_) => ChatScreen(conv: widget.conv, thread: root),
      ));

  void _openInfo() => Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(
        builder: (_) => ConvInfoScreen(conv: widget.conv, onOpenPinned: _openPinned),
      ));
  bool _showJump = false;
  int _newWhileUp = 0;
  int _lastCount = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_inThread) ref.read(activeConvProvider.notifier).state = widget.conv;
      if (widget.prefill != null) _input.currentState?.setText(widget.prefill!);
      _openTarget();
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  void deactivate() {
    // Leaving the chat: new messages count as unread again. Providers must
    // not change while the tree is being torn down, so defer it.
    final active = ref.read(activeConvProvider.notifier);
    final conv = widget.conv;
    if (!_inThread) {
      Future.microtask(() {
        if (active.mounted && active.state == conv) active.state = null;
      });
    }
    super.deactivate();
  }

  void _onScroll() {
    // reverse: true, so offset 0 is the newest message.
    final up = _scroll.offset > 400;
    if (up != _showJump) setState(() => _showJump = up);
    if (!up && _newWhileUp != 0) setState(() => _newWhileUp = 0);
    if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 600) {
      ref.read(_prov.notifier).loadOlder();
    }
  }

  void _jumpToBottom() {
    _scroll.animateTo(0, duration: const Duration(milliseconds: 280), curve: Curves.easeOutCubic);
    setState(() => _newWhileUp = 0);
  }

  Future<void> _onLongPress(ChatMessage m) async {
    final ctl = ref.read(_prov.notifier);
    final mine = m.user.id == ref.read(sessionProvider).userId;
    final info = ref.read(_prov).info;
    final (action, emoji) = await showMessageActions(
      context,
      m,
      mine: mine,
      canPin: info?.canPin == true && !m.isLocal,
      canForward: !m.isLocal && info?.isNexa != true,
      canMessagePrivately: widget.conv.kind == ConvKind.channel || info?.isGroup == true,
      canSelect: !_inThread,
      canReport: true,
    );
    if (!mounted) return;
    if (emoji != null) {
      ctl.react(m, emoji);
      return;
    }
    switch (action) {
      case MessageAction.reply when widget.conv.kind == ConvKind.channel:
        if (_inThread) {
          _input.currentState?.focus.requestFocus();
        } else {
          _openThread(m);
        }
      case MessageAction.reply:
        setState(() {
          _editing = null;
          _replyTo = m;
        });
      case MessageAction.copy:
        await Clipboard.setData(ClipboardData(text: m.content));
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Copied')));
      case MessageAction.forward:
        await _forward(m);
      case MessageAction.pin:
        final err = await ctl.togglePin(m);
        if (err != null) _toast(err);
      case MessageAction.star:
        ctl.toggleStar(m);
      case MessageAction.edit:
        setState(() {
          _replyTo = null;
          _editing = m;
        });
      case MessageAction.info:
        _showInfo(m);
      case MessageAction.messagePrivately:
        await _messagePrivately(m.user);
      case MessageAction.select:
        setState(() => _selected.add(m.id));
      case MessageAction.report:
        await showReportFlow(context, ref, reported: m.user, message: m, conv: widget.conv);
      case MessageAction.block:
        await confirmBlock(context, ref, m.user);
      case MessageAction.deleteForMe:
        ctl.deleteForMe(m);
      case MessageAction.deleteForEveryone:
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Delete for everyone?'),
            content: const Text('This message will be removed for everyone in this chat.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text('Delete', style: TextStyle(color: context.c.danger))),
            ],
          ),
        );
        if (ok == true) ctl.deleteForEveryone(m);
      case null:
        break;
    }
  }

  Future<void> _showInfo(ChatMessage m) async {
    final api = ref.read(apiProvider);
    final path = widget.conv.kind == ConvKind.dm ? 'chat/direct/messages/${m.id}/read-by' : 'chat/messages/${m.id}/read-by';
    List<dynamic> rows = const [];
    try {
      rows = asList(unwrap(await api.get(path)));
    } catch (_) {}
    if (!mounted) return;
    final c = context.c;
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text('Message info', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          ),
          if (rows.isEmpty) Padding(padding: const EdgeInsets.all(20), child: Text('No one else here yet', style: TextStyle(color: c.text2))),
          for (final r in rows.map(asMap))
            ListTile(
              leading: Avatar(name: asStr(r['name']), size: 38),
              title: Text(asStr(r['name'])),
              subtitle: Text(
                r['read_at'] != null
                    ? 'Read ${bubbleTime(DateTime.parse(asStr(r['read_at'])).toLocal())}'
                    : r['delivered_at'] != null
                        ? 'Delivered ${bubbleTime(DateTime.parse(asStr(r['delivered_at'])).toLocal())}'
                        : 'Sent',
              ),
              trailing: Icon(r['read_at'] != null ? Icons.done_all_rounded : Icons.done_rounded, color: r['read_at'] != null ? c.tick : c.text3),
            ),
          const SizedBox(height: 8),
        ]),
      ),
    );
  }

  /// Nothing reaches the assistant before the user allows it. False when the
  /// person said "Not now" or the chat could not be identified.
  Future<bool> _clearToSend(String text) async {
    final target = await _ctl.targetsAssistant(text, replyTo: _replyTo);
    if (!mounted) return false;
    if (target == null) {
      _toast('Could not check this chat. Try again in a moment.');
      return false;
    }
    return !target || await ensureAiConsent(context, ref);
  }

  Future<void> _send(String text) async {
    final ctl = ref.read(_prov.notifier);
    if (_editing != null) {
      ctl.edit(_editing!, text.trim());
    } else {
      if (!await _clearToSend(text)) {
        _input.currentState?.restoreText(text);
        return;
      }
      ctl.send(text, replyTo: _replyTo);
    }
    setState(() {
      _replyTo = null;
      _editing = null;
    });
    if (_scroll.hasClients && _scroll.offset > 0) _jumpToBottom();
  }

  /// Directory lookup behind Timo's "@" picker (same endpoint as the web).
  Future<List<AssistantPerson>> _searchPeople(String q) async {
    final res = unwrap(await ref.read(apiProvider).post('employees/search', body: {'query': q, 'tenant_id': ref.read(sessionProvider).tenantId}));
    return [
      for (final e in asList(res))
        if (asStr(asMap(asMap(e)['user'])['name']).isNotEmpty || asStr(asMap(e)['name']).isNotEmpty)
          AssistantPerson(
            asStr(asMap(asMap(e)['user'])['name']).isNotEmpty ? asStr(asMap(asMap(e)['user'])['name']) : asStr(asMap(e)['name']),
            [asStr(asMap(e)['employee_code']), asStr(asMap(asMap(e)['user'])['email'])].where((s) => s.isNotEmpty).join(' · '),
          ),
    ];
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg), duration: const Duration(seconds: 2)));
  }

  ChatController get _ctl => ref.read(_prov.notifier);

  /// Opens (or creates) my 1:1 chat with someone from a channel or group.
  Future<void> _messagePrivately(ChatUser u) async {
    try {
      final data = asMap(unwrap(await ref.read(apiProvider).post('chat/direct', body: {'participant_ids': [u.id]})));
      if (mounted) context.push('/chat/dm/${asInt(data['id'])}');
    } on ApiException catch (e) {
      _toast(e.message);
    }
  }

  // ------------------------------------------------------------ select mode

  /// Messages picked for a bulk action; non-empty = select mode.
  final _selected = <int>{};

  void _toggleSelect(ChatMessage m) => setState(() => _selected.contains(m.id) ? _selected.remove(m.id) : _selected.add(m.id));

  Future<void> _deleteSelected() async {
    final me = ref.read(sessionProvider).userId;
    final picked = ref.read(_prov).messages.where((m) => _selected.contains(m.id)).toList();
    if (picked.isEmpty) return;
    final allMine = picked.every((m) => m.user.id == me && !m.isBot && !m.isDeleted);
    final n = picked.length;
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(n == 1 ? 'Delete message?' : 'Delete $n messages?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, 'me'), child: Text('Delete for me', style: TextStyle(color: context.c.danger))),
          if (allMine) TextButton(onPressed: () => Navigator.pop(ctx, 'all'), child: Text('Delete for everyone', style: TextStyle(color: context.c.danger))),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    for (final m in picked) {
      choice == 'all' ? _ctl.deleteForEveryone(m) : _ctl.deleteForMe(m);
    }
    setState(_selected.clear);
  }

  void _starSelected() {
    for (final m in ref.read(_prov).messages.where((m) => _selected.contains(m.id))) {
      _ctl.toggleStar(m);
    }
    setState(_selected.clear);
  }

  /// Who reacted, per emoji.
  Future<void> _showReactors(ChatMessage m) async {
    final s = ref.read(sessionProvider);
    final members = {for (final u in ref.read(_prov).info?.members ?? const <ChatUser>[]) u.id: u.name};
    String nameOf(Reaction r, int id) => id == s.userId ? 'You' : (r.names[id] ?? members[id] ?? 'Someone');
    final c = context.c;
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.6),
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.only(bottom: 8), children: [
          const Padding(padding: EdgeInsets.fromLTRB(20, 0, 20, 6), child: Text('Reactions', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
          for (final r in m.reactions)
            for (final id in r.userIds)
              ListTile(
                dense: true,
                leading: Avatar(name: nameOf(r, id), size: 34),
                title: Text(nameOf(r, id), style: TextStyle(color: c.text, fontWeight: FontWeight.w500)),
                subtitle: id == s.userId ? Text('Tap to remove', style: TextStyle(color: c.text3, fontSize: 12)) : null,
                trailing: Text(r.emoji, style: const TextStyle(fontSize: 22)),
                onTap: id == s.userId
                    ? () {
                        Navigator.pop(ctx);
                        _ctl.react(m, r.emoji);
                      }
                    : null,
              ),
        ]),
      ),
    );
  }

  Future<void> _forward(ChatMessage m) async {
    final targets = await showForwardPicker(context, kind: widget.conv.kind);
    if (targets == null || targets.isEmpty) return;
    try {
      final n = await _ctl.forward(m, targets.map((t) => t.ref.id).toList());
      if (n == 0) {
        _toast('Could not forward: you cannot post in the selected chats');
      } else if (n < targets.length) {
        _toast('Forwarded to $n of ${targets.length} chats');
      } else {
        _toast(n == 1 ? 'Forwarded to ${targets.first.title}' : 'Forwarded to $n chats');
      }
    } on ApiException catch (e) {
      _toast(e.message);
    }
  }

  /// message id -> key of its row, to scroll to it once built.
  final _rowKeys = <int, GlobalKey>{};
  int? _highlight;

  /// Scrolls to [id], loading older pages first when needed, and flashes it.
  Future<void> _jumpTo(int id) async {
    if (!await _ctl.ensureLoaded(id)) {
      _toast('That message is no longer available');
      return;
    }
    if (!mounted || !_scroll.hasClients) return;
    await WidgetsBinding.instance.endOfFrame;
    // The list is lazy and reversed: start at the newest and walk up until
    // the row has been built, then centre it.
    var ctx = _rowKeys[id]?.currentContext;
    if (ctx == null) {
      _scroll.jumpTo(0);
      for (var i = 0; i < 60 && mounted; i++) {
        await WidgetsBinding.instance.endOfFrame;
        ctx = _rowKeys[id]?.currentContext;
        if (ctx != null) break;
        final pos = _scroll.position;
        final next = (pos.pixels + pos.viewportDimension * 0.8).clamp(0.0, pos.maxScrollExtent);
        if (next == pos.pixels) break;
        _scroll.jumpTo(next);
      }
    }
    if (ctx == null || !ctx.mounted) return;
    await Scrollable.ensureVisible(ctx, alignment: 0.5, duration: const Duration(milliseconds: 300), curve: Curves.easeOutCubic);
    if (!mounted) return;
    setState(() => _highlight = id);
    Future.delayed(const Duration(milliseconds: 1600), () {
      if (mounted && _highlight == id) setState(() => _highlight = null);
    });
  }

  /// The thread root as the channel view has it now (reactions, edits),
  /// falling back to the copy we were opened with.
  ChatMessage _liveRoot() {
    final id = widget.thread!.id;
    return ref.watch(chatProvider(widget.conv)).messages.where((m) => m.id == id).firstOrNull ?? widget.thread!;
  }

  Future<void> _newTopic() async {
    final err = await _ctl.newNexaTopic();
    if (err != null) {
      _toast(err);
    } else {
      _toast('New conversation: Timo starts fresh');
      if (_scroll.hasClients && _scroll.offset > 0) _jumpToBottom();
    }
  }

  bool _peerBlocked(ConvInfo? i) =>
      i != null && !i.isGroup && !i.isChannel && !i.isNexa && widget.conv.kind == ConvKind.dm && ref.read(blockedProvider).has(i.otherUserId);

  Future<void> _decide(NexaDraft d, bool confirm) async {
    if (confirm && !await ensureAiConsent(context, ref)) return;
    _toast(await _ctl.decideDraft(d, confirm: confirm));
  }

  Future<void> _searchHere() async {
    final id = await Navigator.of(context, rootNavigator: true).push<int>(MaterialPageRoute(
      builder: (_) => SearchScreen(within: widget.conv, withinTitle: ref.read(_prov).info?.title),
    ));
    if (id != null) _jumpTo(id);
  }

  /// Waits for the first load, then jumps to [ChatScreen.jumpTo] or opens
  /// the thread [ChatScreen.openThread].
  Future<void> _openTarget() async {
    final target = widget.openThread ?? widget.jumpTo;
    if (target == null || _inThread) return;
    for (var i = 0; i < 100 && mounted && ref.read(_prov).loading; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    if (!mounted) return;
    if (widget.openThread != null) {
      if (!await _ctl.ensureLoaded(target) || !mounted) return _toast('That thread is no longer available');
      final root = ref.read(_prov).messages.firstWhere((m) => m.id == target);
      _openThread(root);
    } else {
      await _jumpTo(target);
    }
  }

  Future<void> _openPinned() async {
    final s = ref.read(_prov);
    final m = await showPinnedList(
      context,
      pinned: s.pinned,
      baseUrl: ref.read(sessionProvider).server.baseUrl,
      onUnpin: s.info?.canPin == true ? _ctl.togglePin : null,
    );
    if (m != null) _jumpTo(m.id);
  }

  void _afterSend() {
    setState(() {
      _replyTo = null;
      _editing = null;
    });
    if (_scroll.hasClients && _scroll.offset > 0) _jumpToBottom();
  }

  Future<void> _attach(Color accent, {AttachChoice? direct}) async {
    final isNexa = ref.read(_prov).info?.isNexa == true;
    final choice = direct ?? await showAttachSheet(context, allowPoll: !isNexa && !_inThread);
    if (choice == null || !mounted) return;
    if (choice == AttachChoice.poll) return _createPoll();
    final files = await pickMedia(choice, onError: _toast);
    if (files.isEmpty || !mounted) return;
    var caption = await showMediaPreview(context, files, accent: accent);
    // Refused (Not now): the files stay, the preview opens again.
    while (caption != null && !await _clearToSend(caption)) {
      if (!mounted) return;
      caption = await showMediaPreview(context, files, accent: accent);
    }
    if (caption == null || !mounted) return;
    _ctl.sendMedia(files, caption: caption, replyTo: _replyTo);
    _afterSend();
  }

  Future<void> _createPoll() async {
    final d = await showCreatePoll(context);
    if (d == null) return;
    final err = await _ctl.createPoll(
      question: d.question,
      options: d.options,
      multiple: d.multiple,
      anonymous: d.anonymous,
      closesInHours: d.closesInHours,
    );
    if (err != null) {
      _toast(err);
    } else {
      _afterSend();
    }
  }

  Future<void> _closePoll(ChatMessage m) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Close poll?'),
        content: const Text('No one will be able to vote after it is closed.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Close poll')),
        ],
      ),
    );
    if (ok != true) return;
    final err = await _ctl.closePoll(m);
    if (err != null) _toast(err);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final session = ref.watch(sessionProvider);
    final state = ref.watch(_prov);
    final info = state.info;
    final isChannel = widget.conv.kind == ConvKind.channel;
    final nexaCaps = ref.watch(nexaCapabilitiesProvider).valueOrNull;
    final brightness = Theme.of(context).brightness;
    final appearance = ref.watch(chatThemeProvider).forChat(widget.conv.key);
    final theme = resolveChatTheme(appearance, brightness);
    final connected = ref.watch(connectionProvider).valueOrNull ?? true;
    ref.watch(blockedProvider);

    // Count arrivals while scrolled up, for the jump button badge.
    if (state.messages.length > _lastCount && _lastCount != 0 && _showJump) {
      final added = state.messages.length - _lastCount;
      WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? setState(() => _newWhileUp += added) : null);
    }
    _lastCount = state.messages.length;

    final body = Column(children: [
      ConnectionBanner(visible: !connected),
      if (state.pinned.isNotEmpty && !_inThread) PinnedBar(pinned: state.pinned, onJump: (m) => _jumpTo(m.id), onOpenList: _openPinned),
      Expanded(
        child: Stack(children: [
          if (state.loading && state.messages.isEmpty && !_inThread)
            const Center(child: CircularProgressIndicator(strokeWidth: 2))
          else if (state.messages.isEmpty && !_inThread)
            _EmptyChat(info: info, onSuggestion: (q) => _send(q))
          else
            _MessageList(
              controller: _scroll,
              state: state,
              theme: theme,
              isChannel: isChannel,
              isGroup: info?.isGroup ?? false,
              myId: session.userId,
              baseUrl: session.server.baseUrl,
              unreadAtOpen: _inThread ? 0 : widget.unreadAtOpen,
              onLongPress: _onLongPress,
              onOpenThread: _inThread ? null : _openThread,
              header: _inThread ? _ThreadHeader(root: _liveRoot(), count: state.messages.length, loading: state.loading, myId: session.userId, baseUrl: session.server.baseUrl) : null,
              onReply: (m) => setState(() {
                _editing = null;
                _replyTo = m;
              }),
              onRetry: (m) => ref.read(_prov.notifier).retry(m),
              onReact: (m, e) => ref.read(_prov.notifier).react(m, e),
              onVote: (m, ids) => _ctl.vote(m, ids),
              onClosePoll: _closePoll,
              onShowReactors: _showReactors,
              selected: _selected,
              onToggleSelect: _toggleSelect,
              rowKeys: _rowKeys,
              highlightId: _highlight,
            ),
          if (_showJump)
            Positioned(
              right: 12,
              bottom: 10,
              child: GestureDetector(
                onTap: _jumpToBottom,
                child: Stack(clipBehavior: Clip.none, children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(color: c.surface, shape: BoxShape.circle, boxShadow: [BoxShadow(color: c.shadow, blurRadius: 8)]),
                    child: Icon(Icons.keyboard_double_arrow_down_rounded, color: c.text2),
                  ),
                  if (_newWhileUp > 0) Positioned(top: -6, right: -4, child: CountBadge(_newWhileUp)),
                ]),
              ),
            ),
        ]),
      ),
      if (state.typing.isNotEmpty || state.nexaStatus != null)
        _TypingRow(
          label: state.nexaStatus != null ? 'Timo is looking that up…' : (info?.isGroup == true || isChannel ? '${state.typing.values.first} is typing' : 'typing'),
          nexa: state.nexaStatus != null,
        ),
      if (state.drafts.isNotEmpty && !_inThread) _DraftsCard(drafts: state.drafts, onDecide: _decide),
      if (_peerBlocked(info))
        _BlockedComposer(
          name: info!.title,
          onUnblock: () => confirmUnblock(context, ref, info.otherUserId!, info.title),
        )
      else if (info != null && !info.canPost)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          color: c.surface,
          child: SafeArea(
            top: false,
            child: Text(
              info.readOnly ? 'Only admins can send messages in this channel' : 'You can no longer send messages here',
              textAlign: TextAlign.center,
              style: TextStyle(color: c.text2),
            ),
          ),
        )
      else
        InputBar(
          key: _input,
          onSend: _send,
          onTyping: () => ref.read(_prov.notifier).typing(),
          // Nexa answers text only.
          onAttach: info?.isNexa == true ? null : () => _attach(isChannel ? c.primary : theme.outBubble),
          onCamera: info?.isNexa == true ? null : () => _attach(isChannel ? c.primary : theme.outBubble, direct: AttachChoice.camera),
          onVoice: info?.isNexa == true
              ? null
              : (note) {
                  _ctl.sendMedia([note], replyTo: _replyTo);
                  _afterSend();
                },
          onError: _toast,
          replyTo: _replyTo,
          editing: _editing,
          onCancelContext: () => setState(() {
            _replyTo = null;
            _editing = null;
          }),
          hint: _inThread
              ? 'Reply in thread…'
              : info?.isNexa == true
                  ? 'Ask Timo anything…'
                  : (isChannel ? 'Message #${info?.title ?? ''}' : 'Message'),
          accent: isChannel ? c.primary : theme.outBubble,
          mentionables: info?.members ?? const [],
          // Nexa answers @nexa in groups and channels; its own chat needs no mention.
          mentionNexa: info != null && !info.isNexa && (info.isGroup || info.isChannel),
          // Timo's own chat: "/" commands + "@" employee picker, shaped by what the backend lets this person do.
          commands: info?.isNexa == true && nexaCaps != null
              ? (q) => commandsFor(tools: nexaCaps.tools, scope: nexaCaps.scope, query: q)
              : null,
          persona: personaFor(nexaCaps?.scope),
          searchPeople: info?.isNexa == true && nexaCaps != null && canMention(nexaCaps.tools) ? _searchPeople : null,
        ),
    ]);

    final selecting = _selected.isNotEmpty;
    return PopScope(
      canPop: !selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && selecting) setState(_selected.clear);
      },
      child: Scaffold(
      backgroundColor: isChannel ? c.bg : null,
      appBar: selecting
          ? AppBar(
              leading: IconButton(tooltip: 'Cancel', icon: const Icon(Icons.close_rounded), onPressed: () => setState(_selected.clear)),
              title: Text('${_selected.length} selected'),
              actions: [
                IconButton(tooltip: 'Star', icon: const Icon(Icons.star_outline_rounded), onPressed: _starSelected),
                IconButton(tooltip: 'Delete', icon: Icon(Icons.delete_outline_rounded, color: c.danger), onPressed: _deleteSelected),
              ],
            )
          : _inThread
          ? AppBar(
              titleSpacing: 0,
              title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Thread', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700)),
                if (info != null) Text('# ${info.title}', style: TextStyle(fontSize: 12.5, color: c.text2)),
              ]),
            )
          : _ChatAppBar(
              conv: widget.conv,
              embedded: widget.embedded,
              info: info,
              typing: state.typing,
              nexaBusy: state.nexaStatus != null || state.streaming.isNotEmpty,
              onOpenInfo: info == null || info.isNexa ? null : _openInfo,
              onNewTopic: info?.isNexa == true ? _newTopic : null,
              onSearch: _searchHere,
              onOpenHistory: info?.isNexa == true
                  ? () => Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(builder: (_) => const NexaHistoryScreen()))
                  : null,
              onOpenMemories: info?.isNexa == true
                  ? () => Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(builder: (_) => const NexaMemoriesScreen()))
                  : null,
              onAsk: _send,
            ),
      // Channels are flat rows on the page background; DMs get the wallpaper.
      body: isChannel ? body : ChatWallpaper(theme: theme, child: body),
    ));
  }
}

/// Replaces the composer in a DM with a blocked user.
class _BlockedComposer extends StatelessWidget {
  const _BlockedComposer({required this.name, required this.onUnblock});
  final String name;
  final VoidCallback onUnblock;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      color: c.surface,
      child: SafeArea(
        top: false,
        child: Row(children: [
          Expanded(child: Text('You blocked $name. Unblock to send messages.', style: TextStyle(color: c.text2))),
          TextButton(onPressed: onUnblock, child: const Text('Unblock')),
        ]),
      ),
    );
  }
}

class _ChatAppBar extends ConsumerWidget implements PreferredSizeWidget {
  const _ChatAppBar({
    required this.conv,
    this.embedded = false,
    required this.info,
    required this.typing,
    required this.nexaBusy,
    this.onOpenInfo,
    this.onNewTopic,
    this.onOpenHistory,
    this.onOpenMemories,
    this.onSearch,
    this.onAsk,
  });
  final ConvRef conv;
  final VoidCallback? onOpenInfo;
  final VoidCallback? onSearch;

  /// Nexa chat only.
  final VoidCallback? onNewTopic;
  final VoidCallback? onOpenHistory;
  final VoidCallback? onOpenMemories;

  /// Sends a question to Nexa (from an alert's "Ask about this").
  final void Function(String)? onAsk;
  final bool embedded;
  final ConvInfo? info;
  final Map<int, String> typing;
  final bool nexaBusy;

  @override
  Size get preferredSize => const Size.fromHeight(60);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.c;
    final session = ref.watch(sessionProvider);
    final i = info;
    final online = i?.otherUserId != null && ref.watch(presenceProvider).contains(i!.otherUserId);

    String subtitle;
    Color subColor = c.text2;
    if (typing.isNotEmpty) {
      subtitle = i?.isGroup == true || i?.isChannel == true ? '${typing.values.first.split(' ').first} is typing…' : 'typing…';
      subColor = c.primary;
    } else if (i?.isNexa == true) {
      final scope = ref.watch(nexaCapabilitiesProvider).valueOrNull?.scopeLabel;
      subtitle = nexaBusy ? 'thinking…' : (scope == null ? 'AI assistant' : 'AI assistant · $scope');
      subColor = c.nexa;
    } else if (online) {
      subtitle = 'online';
      subColor = c.online;
    } else {
      subtitle = i?.subtitle ?? '';
    }

    final avatar = i == null
        ? const SizedBox(width: 40, height: 40)
        : i.isNexa
            ? Avatar(name: 'Timo', kind: AvatarKind.nexa, size: 40, animate: true, emotion: nexaBusy ? TimuEmotion.thinking : TimuEmotion.neutral)
            : i.isChannel
                ? Avatar(name: i.title, kind: AvatarKind.channel, size: 40, channelPrivate: i.channelType == 'private', imageUrl: i.iconUrl)
                : i.isGroup
                    ? Avatar(name: i.title, kind: AvatarKind.group, size: 40, imageUrl: i.iconUrl)
                    : Avatar(name: i.title, imageUrl: i.avatarUser?.imageUrl(session.server.baseUrl), size: 40, online: online);

    return AppBar(
      toolbarHeight: 60,
      titleSpacing: embedded ? 16 : 0,
      automaticallyImplyLeading: false,
      leading: embedded ? null : IconButton(icon: const Icon(Icons.arrow_back_rounded), onPressed: () => context.pop()),
      title: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onOpenInfo,
        child: Row(children: [
        avatar,
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Flexible(
                child: Text(
                  i == null ? '' : (i.isChannel ? '# ${i.title}' : i.title),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700, color: c.text),
                ),
              ),
              if (i?.disappearing != null) ...[
                const SizedBox(width: 4),
                Icon(Icons.timer_outlined, size: 15, color: c.text2),
              ],
            ]),
            if (subtitle.isNotEmpty)
              Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: subColor, fontWeight: FontWeight.w500)),
          ]),
        ),
      ])),
      actions: [
        if (i?.isNexa == true && onAsk != null) NexaAlertsButton(onAsk: onAsk!),
        if (i?.isNexa == true && onNewTopic != null)
          IconButton(tooltip: 'New conversation', icon: const Icon(Icons.add_comment_outlined), onPressed: onNewTopic),
        if (i != null && conv.kind == ConvKind.dm && !i.isNexa && !i.isGroup && !i.isChannel && i.otherUserId != null && !ref.watch(blockedProvider).has(i.otherUserId))
          IconButton(
            tooltip: 'Voice call',
            icon: const Icon(Icons.call_outlined),
            onPressed: () async {
              final err = await ref.read(callProvider.notifier).startCall(conv.id, i.title, peerImage: i.avatarUser?.imageUrl(session.server.baseUrl));
              if (err != null && context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
              }
            },
          ),
        PopupMenuButton<String>(
          icon: const Icon(Icons.more_vert_rounded),
          onSelected: (v) {
            if (v == 'theme') context.push('/theme?chat=${conv.key}');
            if (v == 'info') onOpenInfo?.call();
            if (v == 'history') onOpenHistory?.call();
            if (v == 'memories') onOpenMemories?.call();
            if (v == 'search') onSearch?.call();
          },
          itemBuilder: (_) => [
            if (onSearch != null)
              const PopupMenuItem(value: 'search', child: ListTile(leading: Icon(Icons.search_rounded), title: Text('Search'), contentPadding: EdgeInsets.zero)),
            if (onOpenHistory != null)
              const PopupMenuItem(
                value: 'history',
                child: ListTile(leading: Icon(Icons.history_rounded), title: Text('Past conversations'), contentPadding: EdgeInsets.zero),
              ),
            if (onOpenMemories != null)
              const PopupMenuItem(
                value: 'memories',
                child: ListTile(leading: Icon(Icons.psychology_outlined), title: Text('What Timo remembers'), contentPadding: EdgeInsets.zero),
              ),
            if (onOpenInfo != null)
              PopupMenuItem(
                value: 'info',
                child: ListTile(
                  leading: const Icon(Icons.info_outline_rounded),
                  title: Text(conv.kind == ConvKind.channel ? 'Channel info' : (info?.isGroup == true ? 'Group info' : 'Contact info')),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            const PopupMenuItem(value: 'theme', child: ListTile(leading: Icon(Icons.palette_outlined), title: Text('Chat theme'), contentPadding: EdgeInsets.zero)),
          ],
        ),
      ],
    );
  }
}

class _MessageList extends StatelessWidget {
  const _MessageList({
    required this.controller,
    required this.state,
    required this.theme,
    required this.isChannel,
    required this.isGroup,
    required this.myId,
    required this.baseUrl,
    required this.unreadAtOpen,
    required this.onLongPress,
    required this.onReply,
    required this.onRetry,
    required this.onReact,
    required this.onVote,
    required this.onClosePoll,
    required this.onShowReactors,
    required this.selected,
    required this.onToggleSelect,
    required this.rowKeys,
    this.highlightId,
    this.onOpenThread,
    this.header,
  });

  final void Function(ChatMessage)? onOpenThread;

  /// Shown above the oldest message (a thread's root).
  final Widget? header;

  final Map<int, GlobalKey> rowKeys;
  final int? highlightId;

  final void Function(ChatMessage, Set<int>) onVote;
  final void Function(ChatMessage) onClosePoll;
  final void Function(ChatMessage) onShowReactors;

  /// Select mode: tapping a row toggles it instead of acting on it.
  final Set<int> selected;
  final void Function(ChatMessage) onToggleSelect;
  final ScrollController controller;
  final ChatState state;
  final ResolvedChatTheme theme;
  final bool isChannel;
  final bool isGroup;
  final int myId;
  final String baseUrl;
  final int unreadAtOpen;
  final void Function(ChatMessage) onLongPress;
  final void Function(ChatMessage) onReply;
  final void Function(ChatMessage) onRetry;
  final void Function(ChatMessage, String) onReact;

  /// Same sender within 5 minutes and the same day = one visual run.
  static bool _joins(ChatMessage a, ChatMessage b) =>
      a.user.id == b.user.id && sameDay(a.createdAt, b.createdAt) && b.createdAt.difference(a.createdAt).inMinutes.abs() < 5;

  @override
  Widget build(BuildContext context) {
    final msgs = state.messages;
    final n = msgs.length;
    // Index of the first unread message (oldest-first), for the divider.
    final firstUnread = unreadAtOpen > 0 && unreadAtOpen <= n ? n - unreadAtOpen : -1;

    return ListView.builder(
      controller: controller,
      reverse: true,
      padding: const EdgeInsets.only(top: 8, bottom: 6),
      itemCount: n + (state.loadingOlder ? 1 : 0) + (header != null ? 1 : 0),
      itemBuilder: (context, i) {
        if (header != null && i == n + (state.loadingOlder ? 1 : 0)) return header!;
        if (i >= n) {
          return const Padding(padding: EdgeInsets.all(12), child: Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))));
        }
        final idx = n - 1 - i;
        final m = msgs[idx];
        final prev = idx > 0 ? msgs[idx - 1] : null;
        final next = idx < n - 1 ? msgs[idx + 1] : null;
        final group = BubbleGroup(first: prev == null || !_joins(prev, m), last: next == null || !_joins(m, next));
        final newDay = prev == null || !sameDay(prev.createdAt, m.createdAt);
        final streaming = state.streaming.contains(m.id);
        if (m.type == 'system') {
          return Column(mainAxisSize: MainAxisSize.min, children: [
            if (newDay) _DayChip(label: dayLabel(m.createdAt), theme: theme, flat: isChannel),
            _SystemChip(text: m.content, time: m.createdAt),
          ]);
        }
        // The server also lets channel / group admins close polls; the
        // button is shown to the creator only to keep it uncluttered.
        final closePoll = m.poll != null && m.poll!.creatorId == myId && !m.isLocal ? () => onClosePoll(m) : null;

        final item = isChannel
            ? ChannelRow(
                message: m,
                group: group,
                myId: myId,
                baseUrl: baseUrl,
                streaming: streaming,
                onLongPress: () => onLongPress(m),
                onReply: () => onReply(m),
                onRetry: () => onRetry(m),
                onReact: (e) => onReact(m, e),
                onVote: (ids) => onVote(m, ids),
                onClosePoll: closePoll,
                onShowReactors: () => onShowReactors(m),
                onOpenThread: onOpenThread == null ? null : () => onOpenThread!(m),
              )
            : MessageBubble(
                message: m,
                mine: m.user.id == myId,
                group: group,
                theme: theme,
                showSender: isGroup && group.first,
                myId: myId,
                baseUrl: baseUrl,
                streaming: streaming,
                onLongPress: () => onLongPress(m),
                onReply: () => onReply(m),
                onRetry: () => onRetry(m),
                onReact: (e) => onReact(m, e),
                onVote: (ids) => onVote(m, ids),
                onClosePoll: closePoll,
                onShowReactors: () => onShowReactors(m),
              );
        final selecting = selected.isNotEmpty;
        final picked = selected.contains(m.id);

        return Column(mainAxisSize: MainAxisSize.min, children: [
          if (newDay) _DayChip(label: dayLabel(m.createdAt), theme: theme, flat: isChannel),
          if (idx == firstUnread) _UnreadDivider(count: unreadAtOpen),
          AnimatedContainer(
            key: m.isLocal ? null : rowKeys.putIfAbsent(m.id, GlobalKey.new),
            duration: const Duration(milliseconds: 400),
            color: highlightId == m.id || picked ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.16) : Colors.transparent,
            child: !selecting || m.isLocal
                ? item
                : GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => onToggleSelect(m),
                    child: Row(children: [
                      Padding(
                        padding: const EdgeInsets.only(left: 10),
                        child: Icon(picked ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                            size: 22, color: picked ? Theme.of(context).colorScheme.primary : Colors.grey),
                      ),
                      Expanded(child: IgnorePointer(child: item)),
                    ]),
                  ),
          ),
        ]);
      },
    );
  }
}

/// Centered event line, e.g. Nexa's "New conversation" divider.
class _SystemChip extends StatelessWidget {
  const _SystemChip({required this.text, required this.time});
  final String text;
  final DateTime time;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
      child: Row(children: [
        Expanded(child: Divider(color: c.nexa.withValues(alpha: 0.35))),
        Container(
          margin: const EdgeInsets.symmetric(horizontal: 8),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(color: c.nexaSoft, borderRadius: BorderRadius.circular(12)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.auto_awesome_rounded, size: 13, color: c.nexa),
            const SizedBox(width: 5),
            Text('$text · ${bubbleTime(time)}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.text2)),
          ]),
        ),
        Expanded(child: Divider(color: c.nexa.withValues(alpha: 0.35))),
      ]),
    );
  }
}

/// Things Nexa prepared that wait for my confirmation (e.g. a leave
/// request). Nothing happens until I tap Confirm.
class _DraftsCard extends StatefulWidget {
  const _DraftsCard({required this.drafts, required this.onDecide});
  final List<NexaDraft> drafts;
  final Future<void> Function(NexaDraft, bool confirm) onDecide;

  @override
  State<_DraftsCard> createState() => _DraftsCardState();
}

class _DraftsCardState extends State<_DraftsCard> {
  final _busy = <int>{};

  /// Ticks the expiry countdown once a second.
  late final Timer _tick = Timer.periodic(const Duration(seconds: 1), (_) {
    if (mounted) setState(() {});
  });

  @override
  void initState() {
    super.initState();
    _tick;
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  static String _left(DateTime at) {
    final s = at.difference(DateTime.now()).inSeconds;
    if (s <= 0) return 'Expired — ask Timo again';
    if (s >= 3600) return 'Expires in ${s ~/ 3600}h ${(s % 3600) ~/ 60}m';
    return 'Expires in ${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Container(
      margin: const EdgeInsets.fromLTRB(8, 4, 8, 0),
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 4),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.nexa.withValues(alpha: 0.45)),
        boxShadow: [BoxShadow(color: c.shadow, blurRadius: 6)],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          Icon(Icons.pending_actions_rounded, size: 16, color: c.nexa),
          const SizedBox(width: 6),
          Text(widget.drafts.length == 1 ? 'Waiting for your OK' : '${widget.drafts.length} requests waiting for your OK',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: c.nexa)),
        ]),
        ConstrainedBox(
          // Several drafts with details: scroll inside the card, keep the input visible.
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.4),
          child: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final d in widget.drafts.take(3)) _draft(c, d),
            ]),
          ),
        ),
        const SizedBox(height: 4),
      ]),
    );
  }

  Widget _draft(AppColors c, NexaDraft d) {
    final expired = d.expired;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(d.title, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: c.text, height: 1.3)),
        Text('Not submitted yet', style: TextStyle(fontSize: 11.5, color: c.text3)),
        if (d.lines.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Column(children: [
              for (final (label, value) in d.lines)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 1.5),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    SizedBox(width: 92, child: Text(label, style: TextStyle(fontSize: 12.5, color: c.text2))),
                    Expanded(child: Text(value, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: c.text))),
                  ]),
                ),
            ]),
          ),
        for (final w in d.warnings)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.warning_amber_rounded, size: 15, color: Color(0xFFD97706)),
              const SizedBox(width: 5),
              Expanded(child: Text(w, style: const TextStyle(fontSize: 12.5, color: Color(0xFFB45309)))),
            ]),
          ),
        if (d.note != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(d.note!, style: TextStyle(fontSize: 11.5, color: c.text2))),
        Row(children: [
          if (d.expiresAt != null)
            Expanded(child: Text(_left(d.expiresAt!), style: TextStyle(fontSize: 11.5, color: expired ? c.danger : c.text3, fontWeight: FontWeight.w600)))
          else
            const Spacer(),
          if (_busy.contains(d.id))
            const Padding(padding: EdgeInsets.all(10), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)))
          else ...[
            TextButton(
              style: TextButton.styleFrom(foregroundColor: c.text2, visualDensity: VisualDensity.compact),
              onPressed: () => _go(d, false),
              child: Text(expired ? 'Dismiss' : 'Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: c.nexa, visualDensity: VisualDensity.compact, minimumSize: const Size(0, 36)),
              onPressed: expired ? null : () => _go(d, true),
              child: const Text('Confirm'),
            ),
          ],
        ]),
      ]),
    );
  }

  Future<void> _go(NexaDraft d, bool confirm) async {
    setState(() => _busy.add(d.id));
    await widget.onDecide(d, confirm);
    if (mounted) setState(() => _busy.remove(d.id));
  }
}

/// Root message on top of a thread, then a "N replies" rule.
class _ThreadHeader extends StatelessWidget {
  const _ThreadHeader({required this.root, required this.count, required this.loading, required this.myId, required this.baseUrl});
  final ChatMessage root;
  final int count;
  final bool loading;
  final int myId;
  final String baseUrl;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      ChannelRow(
        message: root,
        group: const BubbleGroup(first: true, last: true),
        myId: myId,
        baseUrl: baseUrl,
        onLongPress: () {},
        onReply: () {},
        onRetry: () {},
        onReact: (_) {},
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
        child: Row(children: [
          Text(
            loading && count == 0 ? 'Loading replies…' : (count == 0 ? 'No replies yet' : '$count ${count == 1 ? 'reply' : 'replies'}'),
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: c.text2),
          ),
          const SizedBox(width: 10),
          Expanded(child: Divider(color: c.divider)),
        ]),
      ),
    ]);
  }
}

class _DayChip extends StatelessWidget {
  const _DayChip({required this.label, required this.theme, required this.flat});
  final String label;
  final ResolvedChatTheme theme;
  final bool flat;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    if (flat) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(children: [
          Expanded(child: Divider(color: c.divider)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.text2)),
          ),
          Expanded(child: Divider(color: c.divider)),
        ]),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          decoration: BoxDecoration(color: theme.chipBg(c), borderRadius: BorderRadius.circular(10)),
          child: Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.text2)),
        ),
      ),
    );
  }
}

class _UnreadDivider extends StatelessWidget {
  const _UnreadDivider({required this.count});
  final int count;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      padding: const EdgeInsets.symmetric(vertical: 6),
      color: c.surface.withValues(alpha: 0.85),
      alignment: Alignment.center,
      child: Text('$count unread ${count == 1 ? 'message' : 'messages'}', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: c.primary)),
    );
  }
}

/// Three bouncing dots ("typing…") or Nexa's lookup state.
class _TypingRow extends StatefulWidget {
  const _TypingRow({required this.label, required this.nexa});
  final String label;
  final bool nexa;

  @override
  State<_TypingRow> createState() => _TypingRowState();
}

class _TypingRowState extends State<_TypingRow> with SingleTickerProviderStateMixin {
  late final AnimationController _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100))..repeat();

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final color = widget.nexa ? c.nexa : c.text2;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 2),
      child: Row(children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(14)),
          child: AnimatedBuilder(
            animation: _a,
            builder: (_, _) => Row(mainAxisSize: MainAxisSize.min, children: [
              if (widget.nexa) ...[Icon(Icons.auto_awesome_rounded, size: 14, color: color), const SizedBox(width: 6)],
              for (var k = 0; k < 3; k++)
                Transform.translate(
                  offset: Offset(0, -3 * _bounce((_a.value - k * 0.15) % 1)),
                  child: Container(
                    margin: const EdgeInsets.symmetric(horizontal: 1.5),
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                  ),
                ),
            ]),
          ),
        ),
        const SizedBox(width: 8),
        Flexible(child: Text(widget.label, style: TextStyle(fontSize: 12.5, color: color, fontStyle: FontStyle.italic), overflow: TextOverflow.ellipsis)),
      ]),
    );
  }

  double _bounce(double t) => t < 0.3 ? (t / 0.3) : (t < 0.6 ? 1 - (t - 0.3) / 0.3 : 0);
}

class _EmptyChat extends ConsumerWidget {
  const _EmptyChat({required this.info, required this.onSuggestion});
  final ConvInfo? info;
  final void Function(String) onSuggestion;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.c;
    if (info?.isNexa == true) {
      // Role-specific starters from the server; fixed ones if it has none.
      final fromServer = ref.watch(nexaCapabilitiesProvider).valueOrNull?.suggestions ?? const [];
      final ideas = fromServer.isNotEmpty
          ? fromServer
          : const ['How many leave days do I have?', 'What meetings do I have today?', 'Show my attendance this month', 'What is the leave policy?'];
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Avatar(name: 'Timo', kind: AvatarKind.nexa, size: 72, animate: true),
            const SizedBox(height: 14),
            Text('Hi, I am Timo', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: c.text)),
            const SizedBox(height: 6),
            Text('Your HR assistant. Ask about leave, attendance, meetings or company policy.',
                textAlign: TextAlign.center, style: TextStyle(color: c.text2, fontSize: 14)),
            const SizedBox(height: 18),
            Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
              for (final q in ideas)
                ActionChip(
                  label: Text(q),
                  avatar: Icon(Icons.auto_awesome_rounded, size: 16, color: c.nexa),
                  backgroundColor: c.nexaSoft,
                  labelStyle: TextStyle(color: c.text, fontSize: 13, fontWeight: FontWeight.w500),
                  onPressed: () => onSuggestion(q),
                ),
            ]),
          ]),
        ),
      );
    }
    return Center(
      child: Container(
        margin: const EdgeInsets.all(32),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        decoration: BoxDecoration(color: c.surface.withValues(alpha: 0.92), borderRadius: BorderRadius.circular(16)),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('👋', style: const TextStyle(fontSize: 32)),
          const SizedBox(height: 6),
          Text('Say hi to ${info?.title ?? 'your teammate'}', style: TextStyle(fontWeight: FontWeight.w600, color: c.text)),
        ]),
      ),
    );
  }
}
