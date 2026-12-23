import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/api/api_client.dart';
import '../../core/api/json.dart';
import '../../core/auth/auth_state.dart';
import '../../core/safety/block_actions.dart';
import '../../core/safety/blocked_users.dart';
import '../../core/safety/report.dart';
import '../../core/theme/app_colors.dart';
import '../../core/ui/kit.dart';
import '../inbox/inbox_controller.dart';
import '../inbox/new_chat_screen.dart' show directoryProvider;
import 'chat_controller.dart';
import 'models.dart';
import 'widgets/shared_media.dart';

class _Member {
  _Member(this.user, this.role);
  final ChatUser user;

  /// owner | admin | member
  final String role;
}

/// What the info screen shows, read from `channels/{id}` or `direct/{id}`.
class _Details {
  _Details({
    required this.title,
    required this.members,
    required this.myRole,
    required this.muted,
    this.disappearing,
    this.notify = 'all',
    this.description = '',
    this.channelType,
    this.isGroup = false,
    this.other,
    this.iconUrl,
  });

  final String title;
  final String description;
  final String? channelType;
  final bool isGroup;
  final List<_Member> members;
  final String myRole;
  final bool muted;

  /// Seconds, or null when off.
  final int? disappearing;

  /// all | mentions | none
  final String notify;

  /// The other person of a 1:1 DM.
  final ChatUser? other;
  final String? iconUrl;
}

/// Channel / group / contact info: header, quick actions, members with
/// role management, add people, leave and transfer ownership.
class ConvInfoScreen extends ConsumerStatefulWidget {
  const ConvInfoScreen({super.key, required this.conv, this.onOpenPinned});
  final ConvRef conv;

  /// Opens the pinned list on the chat underneath (this screen pops first).
  final VoidCallback? onOpenPinned;

  @override
  ConsumerState<ConvInfoScreen> createState() => _ConvInfoScreenState();
}

class _ConvInfoScreenState extends ConsumerState<ConvInfoScreen> {
  _Details? _d;
  String? _error;
  bool _busy = false;
  bool _showAll = false;

  /// Active channel restrictions by user id -> types (mute / restrict / ban).
  /// Admins only.
  Map<int, Set<String>> _restricted = {};

  bool get _isChannel => widget.conv.kind == ConvKind.channel;
  String get _base => _isChannel ? 'chat/channels/${widget.conv.id}' : 'chat/direct/${widget.conv.id}';
  ApiClient get _api => ref.read(apiProvider);
  int get _me => ref.read(sessionProvider).userId;

  /// Channel owner/admin, or a group admin.
  bool get _canManage => _d != null && (_d!.myRole == 'owner' || _d!.myRole == 'admin');

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final j = asMap(unwrap(await _api.get(_base)));
      final my = asMap(j['my_settings']);
      final muted = DateTime.tryParse(asStr(my['muted_until']))?.isAfter(DateTime.now()) ?? (my['is_muted'] == true);
      _Details d;
      if (_isChannel) {
        d = _Details(
          title: asStr(j['name']),
          description: asStr(j['description']),
          channelType: asStr(j['type']),
          members: asList(j['members']).map(asMap).map((m) => _Member(ChatUser.fromJson(m), asStr(m['role']))).toList(),
          myRole: asStr(my['role']).isEmpty ? 'member' : asStr(my['role']),
          muted: muted,
          disappearing: j['disappearing_messages_duration'] == null ? null : asInt(j['disappearing_messages_duration']),
          notify: asStr(my['notification_preference']).isEmpty ? 'all' : asStr(my['notification_preference']),
          iconUrl: asStr(j['icon_url']).isEmpty ? null : asStr(j['icon_url']),
        );
      } else {
        final ps = asList(j['participants']).map(asMap).where((p) => p['has_left'] != true).toList();
        final isGroup = asStr(j['conversation_type']) == 'group';
        final others = ps.where((p) => asInt(p['id']) != _me).map(ChatUser.fromJson).toList();
        d = _Details(
          title: asStr(j['name']).isNotEmpty ? asStr(j['name']) : others.map((o) => o.name).take(3).join(', '),
          isGroup: isGroup,
          members: ps.map((p) => _Member(ChatUser.fromJson(p), asStr(p['role']).isEmpty ? 'member' : asStr(p['role']))).toList(),
          myRole: asStr(my['role']).isEmpty ? 'member' : asStr(my['role']),
          muted: muted,
          disappearing: j['disappearing_messages_duration'] == null ? null : asInt(j['disappearing_messages_duration']),
          notify: asStr(my['notification_preference']).isEmpty ? 'all' : asStr(my['notification_preference']),
          iconUrl: asStr(j['icon_url']).isEmpty ? null : asStr(j['icon_url']),
          other: isGroup || others.isEmpty ? null : others.first,
        );
      }
      // Owner first, then admins, then by name; me last among equals.
      const rank = {'owner': 0, 'admin': 1};
      d.members.sort((a, b) {
        final r = (rank[a.role] ?? 2).compareTo(rank[b.role] ?? 2);
        return r != 0 ? r : a.user.name.toLowerCase().compareTo(b.user.name.toLowerCase());
      });
      if (mounted) setState(() => _d = d);
      if (_isChannel && _canManage) await _loadRestrictions();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _loadRestrictions() async {
    try {
      final rows = asList(unwrap(await _api.get('$_base/moderation/restrictions'))).map(asMap);
      final map = <int, Set<String>>{};
      for (final r in rows) {
        map.putIfAbsent(asInt(asMap(r['user'])['id']), () => {}).add(asStr(r['restriction_type']));
      }
      if (mounted) setState(() => _restricted = map);
    } catch (_) {}
  }

  /// Same rule as the server: only people below me, never myself.
  bool _outranks(_Member m) {
    const rank = {'owner': 2, 'admin': 1};
    return m.user.id != _me && (rank[m.role] ?? 0) < (rank[_d!.myRole] ?? 0);
  }

  /// Reason (required for warn / restrict) and duration (mute / restrict).
  Future<({String reason, int? hours})?> _askModeration(String kind, String name) async {
    final reason = TextEditingController();
    int? hours = kind == 'mute' ? 24 : null;
    const choices = <int?, String>{1: '1 hour', 8: '8 hours', 24: '1 day', 168: '1 week', 720: '30 days', null: 'Until lifted'};
    final title = switch (kind) { 'mute' => 'Mute $name', 'warn' => 'Warn $name', _ => 'Restrict $name' };
    final needsReason = kind != 'mute';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(title),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: reason,
              autofocus: true,
              maxLength: 500,
              minLines: 1,
              maxLines: 3,
              onChanged: (_) => set(() {}),
              decoration: InputDecoration(labelText: needsReason ? 'Reason' : 'Reason (optional)', counterText: ''),
            ),
            if (kind != 'warn') ...[
              const SizedBox(height: 12),
              Row(children: [
                const Expanded(child: Text('For')),
                DropdownButton<int?>(
                  value: hours,
                  underline: const SizedBox(),
                  items: [for (final e in choices.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                  onChanged: (v) => set(() => hours = v),
                ),
              ]),
            ],
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            TextButton(
              onPressed: needsReason && reason.text.trim().isEmpty ? null : () => Navigator.pop(ctx, true),
              child: Text(kind == 'warn' ? 'Send' : 'Apply'),
            ),
          ],
        ),
      ),
    );
    final text = reason.text.trim();
    reason.dispose();
    return ok == true ? (reason: text, hours: hours) : null;
  }

  void _toast(String m) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));

  /// Runs a change, then refreshes this screen, the chat header and the inbox.
  Future<void> _run(Future<dynamic> Function() call, {String? done}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await call();
      if (done != null) _toast(done);
      await _load();
      ref.read(chatProvider(widget.conv).notifier).reloadInfo();
      ref.read(inboxProvider.notifier).refresh();
    } on ApiException catch (e) {
      _toast(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirm(String title, String body, String action, {bool danger = false}) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(action, style: danger ? TextStyle(color: context.c.danger) : null),
          ),
        ],
      ),
    );
    return ok == true;
  }

  // ------------------------------------------------------------- actions

  Future<void> _edit() async {
    final d = _d!;
    final name = TextEditingController(text: d.title);
    final desc = TextEditingController(text: d.description);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_isChannel ? 'Edit channel' : 'Rename group'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: name, autofocus: true, maxLength: 255, decoration: const InputDecoration(labelText: 'Name', counterText: '')),
          if (_isChannel) ...[
            const SizedBox(height: 12),
            TextField(controller: desc, maxLength: 1000, minLines: 1, maxLines: 4, decoration: const InputDecoration(labelText: 'Description', counterText: '')),
          ],
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
        ],
      ),
    );
    final n = name.text.trim(), ds = desc.text.trim();
    name.dispose();
    desc.dispose();
    if (ok != true || n.isEmpty) return;
    await _run(() => _api.put(_base, body: {'name': n, if (_isChannel) 'description': ds}), done: 'Saved');
  }

  Future<void> _toggleMute() async {
    final next = !_d!.muted;
    await _run(() => _api.put('$_base/settings', body: {'is_muted': next}), done: next ? 'Muted' : 'Unmuted');
  }

  Future<void> _addPeople() async {
    final existing = _d!.members.map((m) => m.user.id).toSet();
    final picked = await showModalBottomSheet<List<int>>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      builder: (_) => _PeoplePicker(exclude: existing),
    );
    if (picked == null || picked.isEmpty) return;
    await _run(
      () => _api.post(_isChannel ? '$_base/members' : '$_base/participants', body: {'user_ids': picked}),
      done: picked.length == 1 ? 'Added 1 person' : 'Added ${picked.length} people',
    );
  }

  Future<void> _memberActions(_Member m) async {
    final d = _d!;
    final ownerActor = d.myRole == 'owner';
    // Server rules: channel roles change by the owner only; admins can
    // remove members but not other admins; the owner is never removed.
    final canRole = _isChannel ? ownerActor && m.role != 'owner' : d.myRole == 'admin';
    final canRemove = _isChannel ? (m.role == 'member' || (ownerActor && m.role == 'admin')) : d.myRole == 'admin';
    final canTransfer = _isChannel && ownerActor;
    final canModerate = _isChannel && _outranks(m);
    final types = _restricted[m.user.id] ?? const <String>{};
    final where = _isChannel ? 'channel' : 'group';

    final choice = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: Avatar(name: m.user.name, imageUrl: m.user.imageUrl(ref.read(sessionProvider).server.baseUrl), size: 40),
            title: Text(m.user.name, style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(m.user.email),
          ),
          const Divider(height: 1),
          if (canRole)
            ListTile(
              leading: Icon(m.role == 'admin' ? Icons.remove_moderator_outlined : Icons.add_moderator_outlined),
              title: Text(m.role == 'admin' ? 'Remove as admin' : 'Make admin'),
              onTap: () => Navigator.pop(ctx, 'role'),
            ),
          if (canTransfer)
            ListTile(leading: const Icon(Icons.swap_horiz_rounded), title: const Text('Transfer ownership'), onTap: () => Navigator.pop(ctx, 'transfer')),
          if (canRemove)
            ListTile(
              leading: Icon(Icons.person_remove_outlined, color: context.c.danger),
              title: Text('Remove from $where', style: TextStyle(color: context.c.danger)),
              onTap: () => Navigator.pop(ctx, 'remove'),
            ),
          if (canModerate) ...[
            const Divider(height: 1),
            types.contains('mute')
                ? ListTile(leading: const Icon(Icons.volume_up_rounded), title: const Text('Unmute in channel'), onTap: () => Navigator.pop(ctx, 'unmute'))
                : ListTile(
                    leading: const Icon(Icons.volume_off_rounded),
                    title: const Text('Mute in channel'),
                    subtitle: const Text('Can read but not post'),
                    onTap: () => Navigator.pop(ctx, 'mute'),
                  ),
            ListTile(leading: const Icon(Icons.warning_amber_rounded), title: const Text('Send a warning'), onTap: () => Navigator.pop(ctx, 'warn')),
            types.contains('restrict')
                ? ListTile(leading: const Icon(Icons.lock_open_rounded), title: const Text('Lift restriction'), onTap: () => Navigator.pop(ctx, 'unrestrict'))
                : ListTile(
                    leading: Icon(Icons.block_rounded, color: context.c.danger),
                    title: Text('Restrict', style: TextStyle(color: context.c.danger)),
                    subtitle: const Text('Blocks posting, with a reason'),
                    onTap: () => Navigator.pop(ctx, 'restrict'),
                  ),
          ],
          if (!m.user.isBot) ...[
            ListTile(leading: Icon(Icons.flag_outlined, color: context.c.danger), title: Text('Report user', style: TextStyle(color: context.c.danger)), onTap: () => Navigator.pop(ctx, 'report')),
            ListTile(
              leading: Icon(Icons.block_rounded, color: context.c.danger),
              title: Text(ref.read(blockedProvider).has(m.user.id) ? 'Unblock user' : 'Block user', style: TextStyle(color: context.c.danger)),
              onTap: () => Navigator.pop(ctx, 'block'),
            ),
          ],
          const SizedBox(height: 6),
        ]),
      ),
    );
    if (!mounted || choice == null) return;
    final uid = m.user.id;
    final path = _isChannel ? '$_base/members/$uid' : '$_base/participants/$uid';
    switch (choice) {
      case 'role':
        final role = m.role == 'admin' ? 'member' : 'admin';
        await _run(() => _api.put('$path/role', body: {'role': role}), done: role == 'admin' ? '${m.user.name} is now an admin' : '${m.user.name} is no longer an admin');
      case 'transfer':
        if (await _confirm('Transfer ownership?', '${m.user.name} becomes the owner. You stay as an admin.', 'Transfer')) {
          await _run(() => _api.post('$_base/transfer-ownership', body: {'user_id': uid}), done: 'Ownership transferred');
        }
      case 'mute' || 'restrict' || 'warn':
        final r = await _askModeration(choice, m.user.name);
        if (r == null) return;
        await _run(
          () => _api.post('$_base/moderation/$choice', body: {
            'user_id': uid,
            if (r.reason.isNotEmpty) 'reason': r.reason,
            'duration_hours': ?r.hours,
          }),
          done: switch (choice) { 'mute' => '${m.user.name} muted', 'warn' => 'Warning sent', _ => '${m.user.name} restricted' },
        );
      case 'unmute' || 'unrestrict':
        await _run(() => _api.post('$_base/moderation/$choice', body: {'user_id': uid}), done: 'Done');
      case 'report':
        await showReportFlow(context, ref, reported: m.user, conv: widget.conv);
      case 'block':
        if (ref.read(blockedProvider).has(uid)) {
          await confirmUnblock(context, ref, uid, m.user.name);
        } else {
          await confirmBlock(context, ref, m.user);
        }
      case 'remove':
        if (await _confirm('Remove ${m.user.name}?', 'They will no longer see new messages in this $where.', 'Remove', danger: true)) {
          await _run(() => _api.delete(path), done: 'Removed');
        }
    }
  }

  Future<void> _changeIcon() async {
    final x = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 512, maxHeight: 512, imageQuality: 85);
    if (x == null) return;
    final bytes = await x.readAsBytes();
    if (bytes.length > 5 * 1024 * 1024) {
      _toast('Pick an image under 5 MB');
      return;
    }
    await _run(
      () => _api.upload('$_base/icon', bytes: bytes, filename: x.name, mime: x.mimeType ?? mimeFromName(x.name), field: 'icon'),
      done: 'Picture updated',
    );
  }

  Future<void> _archive() async {
    if (!await _confirm('Archive this channel?', 'It is hidden for every member and no one can post in it any more.', 'Archive', danger: true)) return;
    try {
      await _api.delete(_base);
      ref.read(inboxProvider.notifier).refresh();
      if (mounted) context.go('/channels');
    } on ApiException catch (e) {
      _toast(e.message);
    }
  }

  static const _timers = <int?, String>{null: 'Off', 86400: '24 hours', 604800: '7 days', 7776000: '90 days'};
  static const _notifyLabels = {'all': 'All messages', 'mentions': 'Only @mentions', 'none': 'Nothing'};

  Widget _safetyTiles(ChatUser u, AppColors c) {
    final blocked = ref.watch(blockedProvider).has(u.id);
    return Column(children: [
      ListTile(
        leading: Icon(Icons.flag_outlined, color: c.danger),
        title: Text('Report user', style: TextStyle(color: c.danger)),
        onTap: () => showReportFlow(context, ref, reported: u, conv: widget.conv),
      ),
      ListTile(
        leading: Icon(Icons.block_rounded, color: c.danger),
        title: Text(blocked ? 'Unblock user' : 'Block user', style: TextStyle(color: c.danger)),
        onTap: () => blocked ? confirmUnblock(context, ref, u.id, u.name) : confirmBlock(context, ref, u),
      ),
    ]);
  }

  Widget _settingsTiles(_Details d, AppColors c) => Column(children: [
        ListTile(
          leading: const Icon(Icons.photo_library_outlined),
          title: const Text('Media, files and voice'),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => SharedMediaScreen(base: _base))),
        ),
        ListTile(
          leading: const Icon(Icons.notifications_active_outlined),
          title: const Text('Notify me about'),
          subtitle: Text(_notifyLabels[d.notify] ?? 'All messages'),
          onTap: _busy ? null : () => _pickNotify(d),
        ),
        ListTile(
          leading: const Icon(Icons.timer_outlined),
          title: const Text('Disappearing messages'),
          subtitle: Text(_timers[d.disappearing] ?? 'Off'),
          onTap: _busy ? null : () => _pickTimer(d),
        ),
        ListTile(
          leading: Icon(Icons.cleaning_services_outlined, color: c.danger),
          title: Text('Clear chat', style: TextStyle(color: c.danger)),
          subtitle: const Text('Removes the messages for you only'),
          onTap: _busy ? null : _clear,
        ),
      ]);

  Future<T?> _choose<T>(String title, Map<T, String> options, T current) => showModalBottomSheet<T>(
        context: context,
        useRootNavigator: true,
        builder: (ctx) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 8), child: Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
            for (final e in options.entries)
              ListTile(
                title: Text(e.value),
                trailing: e.key == current ? Icon(Icons.check_rounded, color: ctx.c.primary) : null,
                onTap: () => Navigator.pop(ctx, e.key),
              ),
          ]),
        ),
      );

  Future<void> _pickNotify(_Details d) async {
    final v = await _choose('Notify me about', _notifyLabels, d.notify);
    if (v == null || v == d.notify) return;
    await _run(() => _api.put('$_base/settings', body: {'notification_preference': v}), done: 'Saved');
  }

  Future<void> _pickTimer(_Details d) async {
    // A sentinel, because null means "Off" and the sheet returns null on dismiss.
    const off = -1;
    final v = await _choose<int>('Disappearing messages', {for (final e in _timers.entries) e.key ?? off: e.value}, d.disappearing ?? off);
    if (v == null || v == (d.disappearing ?? off)) return;
    await _run(
      () => _api.put('$_base/disappearing', body: {'duration': v == off ? null : v}),
      done: v == off ? 'Disappearing messages off' : 'New messages disappear after ${_timers[v]}',
    );
  }

  Future<void> _clear() async {
    if (!await _confirm('Clear this chat?', 'Messages are removed for you only. Others still see them.', 'Clear', danger: true)) return;
    await _run(() => ref.read(chatProvider(widget.conv).notifier).clearHistory(), done: 'Chat cleared');
  }

  Future<void> _leave() async {
    final where = _isChannel ? 'channel' : 'group';
    if (_isChannel && _d!.myRole == 'owner') {
      _toast('Transfer ownership to another member before leaving');
      return;
    }
    if (!await _confirm('Leave this $where?', 'You will stop receiving its messages.', 'Leave', danger: true)) return;
    try {
      await _api.post('$_base/leave');
      ref.read(inboxProvider.notifier).refresh();
      if (mounted) context.go(_isChannel ? '/channels' : '/chats');
    } on ApiException catch (e) {
      _toast(e.message);
    }
  }

  // ------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final d = _d;
    final baseUrl = ref.watch(sessionProvider).server.baseUrl;

    if (d == null) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(
          child: _error == null
              ? const CircularProgressIndicator(strokeWidth: 2)
              : Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(_error!, style: TextStyle(color: c.text2)),
                  TextButton(onPressed: () {
                      setState(() => _error = null);
                      _load();
                    }, child: const Text('Retry')),
                ]),
        ),
      );
    }

    final oneToOne = !_isChannel && !d.isGroup;
    final canEdit = _isChannel ? _canManage : (d.isGroup && d.myRole == 'admin');
    final avatar = _isChannel
        ? Avatar(name: d.title, kind: AvatarKind.channel, size: 84, channelPrivate: d.channelType == 'private', imageUrl: d.iconUrl)
        : d.isGroup
            ? Avatar(name: d.title, kind: AvatarKind.group, size: 84, imageUrl: d.iconUrl)
            : Avatar(name: d.title, imageUrl: d.other?.imageUrl(baseUrl), size: 84);
    final subtitle = _isChannel
        ? '${d.channelType == 'private' ? 'Private' : 'Public'} channel · ${d.members.length} members'
        : d.isGroup
            ? 'Group · ${d.members.length} members'
            : (d.other?.email ?? '');
    final shown = _showAll || d.members.length <= 8 ? d.members : d.members.take(8).toList();

    Widget quick(IconData icon, String label, VoidCallback onTap) => Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Column(children: [
                Icon(icon, color: c.primary),
                const SizedBox(height: 4),
                Text(label, style: TextStyle(fontSize: 12.5, color: c.text, fontWeight: FontWeight.w500)),
              ]),
            ),
          ),
        );

    return Scaffold(
      appBar: AppBar(
        actions: [if (canEdit) IconButton(tooltip: 'Edit', icon: const Icon(Icons.edit_outlined), onPressed: _busy ? null : _edit)],
        bottom: _busy ? const PreferredSize(preferredSize: Size.fromHeight(2), child: LinearProgressIndicator(minHeight: 2)) : null,
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(children: [
          Center(
            child: GestureDetector(
              onTap: canEdit && !oneToOne && !_busy ? _changeIcon : null,
              child: Stack(clipBehavior: Clip.none, children: [
                avatar,
                if (canEdit && !oneToOne)
                  Positioned(
                    right: -2,
                    bottom: -2,
                    child: CircleAvatar(radius: 15, backgroundColor: c.primary, child: Icon(Icons.photo_camera_rounded, size: 16, color: c.onPrimary)),
                  ),
              ]),
            ),
          ),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Text(_isChannel ? '# ${d.title}' : d.title,
                textAlign: TextAlign.center, style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700, color: c.text)),
          ),
          const SizedBox(height: 2),
          Text(subtitle, textAlign: TextAlign.center, style: TextStyle(fontSize: 13.5, color: c.text2)),
          if (d.description.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
              child: Text(d.description, textAlign: TextAlign.center, style: TextStyle(fontSize: 14, color: c.text)),
            ),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(children: [
              quick(d.muted ? Icons.notifications_off_rounded : Icons.notifications_none_rounded, d.muted ? 'Unmute' : 'Mute', _toggleMute),
              quick(Icons.palette_outlined, 'Theme', () => context.push('/theme?chat=${widget.conv.key}')),
              // 1:1 chats cannot pin messages.
              if (!oneToOne && widget.onOpenPinned != null)
                quick(Icons.push_pin_outlined, 'Pinned', () {
                  Navigator.pop(context);
                  widget.onOpenPinned!();
                }),
            ]),
          ),
          Divider(color: c.divider, height: 24),
          _settingsTiles(d, c),
          if (oneToOne && d.other != null && !d.other!.isBot) _safetyTiles(d.other!, c),
          Divider(color: c.divider, height: 24),
          if (!oneToOne) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
              child: Row(children: [
                Expanded(child: Text('Members (${d.members.length})', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: c.text2))),
                if (_canManage)
                  TextButton.icon(onPressed: _busy ? null : _addPeople, icon: const Icon(Icons.person_add_alt_1_rounded, size: 18), label: const Text('Add')),
              ]),
            ),
            for (final m in shown)
              ListTile(
                leading: Avatar(name: m.user.name, imageUrl: m.user.imageUrl(baseUrl), size: 40),
                title: Text(m.user.id == _me ? '${m.user.name} (You)' : m.user.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(m.user.email, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: c.text3, fontSize: 12.5)),
                trailing: _restricted[m.user.id]?.isNotEmpty == true
                    ? _RoleBadge(role: _restricted[m.user.id]!.contains('mute') ? 'muted' : 'restricted')
                    : (m.role == 'member' ? null : _RoleBadge(role: m.role)),
                onTap: m.user.id != _me && !m.user.isBot ? () => _memberActions(m) : null,
              ),
            if (!_showAll && d.members.length > 8)
              TextButton(onPressed: () => setState(() => _showAll = true), child: Text('Show all ${d.members.length}')),
            Divider(color: c.divider, height: 24),
            ListTile(
              leading: Icon(Icons.logout_rounded, color: c.danger),
              title: Text(_isChannel ? 'Leave channel' : 'Leave group', style: TextStyle(color: c.danger, fontWeight: FontWeight.w600)),
              onTap: _busy ? null : _leave,
            ),
            if (_isChannel && d.myRole == 'owner')
              ListTile(
                leading: Icon(Icons.archive_outlined, color: c.danger),
                title: Text('Archive channel', style: TextStyle(color: c.danger, fontWeight: FontWeight.w600)),
                subtitle: const Text('Hides it for everyone; no one can post'),
                onTap: _busy ? null : _archive,
              ),
          ],
          const SizedBox(height: 24),
        ]),
      ),
    );
  }
}

class _RoleBadge extends StatelessWidget {
  const _RoleBadge({required this.role});
  final String role;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    // owner | admin | muted | restricted
    final (label, fg, bg) = switch (role) {
      'owner' => ('Owner', c.primary, c.primarySoft),
      'muted' => ('Muted', c.text2, c.surface2),
      'restricted' => ('Restricted', c.danger, c.danger.withValues(alpha: 0.12)),
      _ => ('Admin', c.text2, c.surface2),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10)),
      child: Text(label, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: fg)),
    );
  }
}

/// Multi-select from the company directory, minus people already in.
class _PeoplePicker extends ConsumerStatefulWidget {
  const _PeoplePicker({required this.exclude});
  final Set<int> exclude;

  @override
  ConsumerState<_PeoplePicker> createState() => _PeoplePickerState();
}

class _PeoplePickerState extends ConsumerState<_PeoplePicker> {
  final _picked = <int>{};
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final baseUrl = ref.watch(sessionProvider).server.baseUrl;
    final async = ref.watch(directoryProvider);
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.8,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
            child: Row(children: [
              Expanded(child: Text('Add people', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: c.text))),
              FilledButton(
                onPressed: _picked.isEmpty ? null : () => Navigator.pop(context, _picked.toList()),
                child: Text(_picked.isEmpty ? 'Add' : 'Add ${_picked.length}'),
              ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: TextField(
              decoration: const InputDecoration(hintText: 'Search people', prefixIcon: Icon(Icons.search_rounded), isDense: true),
              onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
            ),
          ),
          Expanded(
            child: async.when(
              loading: () => const Center(child: CircularProgressIndicator(strokeWidth: 2)),
              error: (e, _) => Center(child: Text('$e', style: TextStyle(color: c.text2))),
              data: (people) {
                final list = people
                    .where((p) => !widget.exclude.contains(asInt(p['id'])))
                    .where((p) => _q.isEmpty || asStr(p['name']).toLowerCase().contains(_q) || asStr(p['email']).toLowerCase().contains(_q))
                    .toList();
                if (list.isEmpty) return Center(child: Text('No one else to add', style: TextStyle(color: c.text2)));
                return ListView.builder(
                  itemCount: list.length,
                  itemBuilder: (_, i) {
                    final p = list[i];
                    final id = asInt(p['id']);
                    final on = _picked.contains(id);
                    final img = asStr(p['image_name']);
                    return ListTile(
                      leading: Avatar(name: asStr(p['name']), imageUrl: img.isEmpty ? null : (img.startsWith('http') ? img : '$baseUrl$img'), size: 40),
                      title: Text(asStr(p['name'])),
                      subtitle: Text(asStr(p['email']), maxLines: 1, overflow: TextOverflow.ellipsis),
                      trailing: Icon(on ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded, color: on ? c.primary : c.text3),
                      onTap: () => setState(() => on ? _picked.remove(id) : _picked.add(id)),
                    );
                  },
                );
              },
            ),
          ),
        ]),
      ),
    );
  }
}
