import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_state.dart';
import '../../../core/safety/blocked_users.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/ui/kit.dart';
import '../../inbox/inbox_controller.dart';
import '../models.dart';

/// Chat picker for forwarding: search + multi-select over the inbox.
/// Only chats of [kind] are listed, because the server forwards channel
/// messages to channels and DMs to DMs. Returns the picked chats, or null.
Future<List<InboxItem>?> showForwardPicker(BuildContext context, {required ConvKind kind}) =>
    Navigator.of(context, rootNavigator: true).push<List<InboxItem>>(MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => _ForwardPicker(kind: kind),
    ));

class _ForwardPicker extends ConsumerStatefulWidget {
  const _ForwardPicker({required this.kind});
  final ConvKind kind;

  @override
  ConsumerState<_ForwardPicker> createState() => _ForwardPickerState();
}

class _ForwardPickerState extends ConsumerState<_ForwardPicker> {
  static const _max = 10;
  final _q = TextEditingController();
  final _picked = <String, InboxItem>{};
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 300) ref.read(inboxProvider.notifier).loadMore();
    });
  }

  @override
  void dispose() {
    _q.dispose();
    _scroll.dispose();
    super.dispose();
  }

  bool _postable(InboxItem i) {
    if (i.ref.kind != widget.kind || i.isNexa) return false;
    // A blocked person's DM cannot be messaged.
    if (!i.isGroup && i.ref.kind == ConvKind.dm && ref.read(blockedProvider).has(i.otherUserId)) return false;
    // Read-only channels accept posts from admins only.
    if (i.ref.kind == ConvKind.channel && i.raw['is_read_only'] == true) {
      final role = '${(i.raw['my_settings'] as Map?)?['role'] ?? ''}';
      return role == 'owner' || role == 'admin';
    }
    return true;
  }

  void _toggle(InboxItem i) {
    setState(() {
      if (_picked.remove(i.ref.key) == null) {
        if (_picked.length >= _max) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('You can forward to up to $_max chats at once')));
          return;
        }
        _picked[i.ref.key] = i;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final inbox = ref.watch(inboxProvider);
    final baseUrl = ref.watch(sessionProvider).server.baseUrl;
    final q = _q.text.trim().toLowerCase();
    final items = inbox.items.where(_postable).where((i) => q.isEmpty || i.title.toLowerCase().contains(q)).toList();

    Widget avatar(InboxItem i, {double size = 44}) => i.ref.kind == ConvKind.channel
        ? Avatar(name: i.title, kind: AvatarKind.channel, size: size, channelPrivate: i.channelType == 'private', imageUrl: i.iconUrl)
        : i.isGroup
            ? Avatar(name: i.title, kind: AvatarKind.group, size: size, imageUrl: i.iconUrl)
            : Avatar(name: i.title, imageUrl: i.avatarUser?.imageUrl(baseUrl), size: size);

    return Scaffold(
      appBar: AppBar(
        title: Text(_picked.isEmpty ? 'Forward to…' : '${_picked.length} selected'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(56),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: TextField(
              controller: _q,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                hintText: widget.kind == ConvKind.channel ? 'Search channels' : 'Search chats',
                prefixIcon: const Icon(Icons.search_rounded),
                isDense: true,
                suffixIcon: _q.text.isEmpty
                    ? null
                    : IconButton(icon: const Icon(Icons.close_rounded), onPressed: () => setState(_q.clear)),
              ),
            ),
          ),
        ),
      ),
      body: Column(children: [
        Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            color: c.surface2,
            child: Text(
              widget.kind == ConvKind.channel ? 'Channel messages can be forwarded to channels.' : 'Chat messages can be forwarded to chats and groups.',
              style: TextStyle(fontSize: 12.5, color: c.text2),
            ),
          ),
        if (_picked.isNotEmpty)
          SizedBox(
            height: 84,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              children: [
                for (final i in _picked.values)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: GestureDetector(
                      onTap: () => _toggle(i),
                      child: SizedBox(
                        width: 56,
                        child: Column(children: [
                          Stack(clipBehavior: Clip.none, children: [
                            avatar(i, size: 44),
                            Positioned(
                              right: -2,
                              bottom: -2,
                              child: CircleAvatar(radius: 9, backgroundColor: c.text2, child: Icon(Icons.close_rounded, size: 12, color: c.surface)),
                            ),
                          ]),
                          const SizedBox(height: 4),
                          Text(i.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: c.text2)),
                        ]),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        Expanded(
          child: inbox.loading && inbox.items.isEmpty
              ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
              : items.isEmpty
                  ? Center(child: Text(q.isEmpty ? 'No chats to forward to' : 'No matches', style: TextStyle(color: c.text2)))
                  : ListView.builder(
                      controller: _scroll,
                      itemCount: items.length,
                      itemBuilder: (_, k) {
                        final i = items[k];
                        final on = _picked.containsKey(i.ref.key);
                        return ListTile(
                          leading: avatar(i),
                          title: Text(i.ref.kind == ConvKind.channel ? '# ${i.title}' : i.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: i.isGroup || i.ref.kind == ConvKind.channel ? Text('${i.membersCount} members', style: TextStyle(color: c.text3)) : null,
                          trailing: Icon(on ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded, color: on ? c.primary : c.text3),
                          onTap: () => _toggle(i),
                        );
                      },
                    ),
        ),
      ]),
      floatingActionButton: _picked.isEmpty
          ? null
          : FloatingActionButton(
              tooltip: 'Forward',
              onPressed: () => Navigator.pop(context, _picked.values.toList()),
              child: const Icon(Icons.send_rounded),
            ),
    );
  }
}
