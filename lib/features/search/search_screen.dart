import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/json.dart';
import '../../core/auth/auth_state.dart';
import '../../core/safety/blocked_users.dart';
import '../../core/theme/app_colors.dart';
import '../../core/ui/kit.dart';
import '../chat/models.dart';
import '../chat/widgets/pinned.dart' show messagePreview;
import '../inbox/inbox_controller.dart';
import '../inbox/new_chat_screen.dart' show directoryProvider;

/// Search messages, chats and people. With [within], searches only that
/// conversation and returns the picked message id (for jump-to-message).
class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key, this.within, this.withinTitle});
  final ConvRef? within;
  final String? withinTitle;

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _Hit {
  _Hit(this.message, this.where);
  final ChatMessage message;
  final String where;
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final _q = TextEditingController();
  Timer? _debounce;
  bool _loading = false;
  String _ran = '';
  List<_Hit> _hits = const [];
  String? _error;

  bool get _inChat => widget.within != null;

  @override
  void dispose() {
    _debounce?.cancel();
    _q.dispose();
    super.dispose();
  }

  void _changed(String v) {
    setState(() {});
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () => _search(v.trim()));
  }

  /// Full-text search on the server (MySQL FULLTEXT, so at least 2
  /// characters and whole words).
  Future<void> _search(String q) async {
    if (q.length < 2) {
      setState(() {
        _hits = const [];
        _ran = '';
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    final api = ref.read(apiProvider);
    final titles = {for (final i in ref.read(inboxProvider).items) i.ref.key: i.title};
    final w = widget.within;
    try {
      final calls = <Future<List<_Hit>>>[
        if (w == null || w.kind == ConvKind.channel)
          api.get('chat/search', query: {'query': q, 'channel_id': ?(w?.id)}).then((res) => asList(asMap(res)['data']).map((j) {
                final m = asMap(j);
                final ref = ConvRef(ConvKind.channel, asInt(m['channel_id']));
                return _Hit(ChatMessage.fromJson(m, ref), '# ${titles[ref.key] ?? 'channel'}');
              }).toList()),
        if (w == null || w.kind == ConvKind.dm)
          api.get('chat/direct/search', query: {'query': q, 'conversation_id': ?(w?.id)}).then((res) => asList(asMap(res)['data']).map((j) {
                final m = asMap(j);
                final ref = ConvRef(ConvKind.dm, asInt(m['conversation_id']));
                return _Hit(ChatMessage.fromJson(m, ref), titles[ref.key] ?? 'Chat');
              }).toList()),
      ];
      final blocked = ref.read(blockedProvider);
      final hits = (await Future.wait(calls)).expand((h) => h).where((h) => h.message.isBot || !blocked.has(h.message.user.id)).toList()
        ..sort((a, b) => b.message.createdAt.compareTo(a.message.createdAt));
      if (!mounted || _q.text.trim() != q) return;
      setState(() {
        _hits = hits;
        _ran = q;
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '$e';
          _loading = false;
        });
      }
    }
  }

  void _open(ChatMessage m) {
    if (_inChat) {
      Navigator.pop(context, m.id);
    } else {
      context.push('/chat/${m.conv.kind == ConvKind.channel ? 'channel' : 'dm'}/${m.conv.id}?msg=${m.id}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final q = _q.text.trim().toLowerCase();
    final baseUrl = ref.watch(sessionProvider).server.baseUrl;

    final chats = _inChat || q.isEmpty
        ? const <InboxItem>[]
        : ref.watch(inboxProvider).items.where((i) => i.title.toLowerCase().contains(q)).take(5).toList();
    final people = _inChat || q.isEmpty
        ? const <Map<String, dynamic>>[]
        : (ref.watch(directoryProvider).valueOrNull ?? const [])
            .where((p) => asStr(p['name']).toLowerCase().contains(q) || asStr(p['email']).toLowerCase().contains(q))
            .take(5)
            .toList();

    Widget header(String t) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
          child: Text(t, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: c.text2, letterSpacing: 0.3)),
        );

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: TextField(
          controller: _q,
          autofocus: true,
          onChanged: _changed,
          onSubmitted: (v) => _search(v.trim()),
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: _inChat ? 'Search in ${widget.withinTitle ?? 'this chat'}' : 'Search messages, chats, people',
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            filled: false,
          ),
        ),
        actions: [
          if (_q.text.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.close_rounded),
              onPressed: () {
                _q.clear();
                _changed('');
              },
            ),
        ],
        bottom: _loading ? const PreferredSize(preferredSize: Size.fromHeight(2), child: LinearProgressIndicator(minHeight: 2)) : null,
      ),
      body: ListView(children: [
        if (q.isEmpty)
          Padding(
            padding: const EdgeInsets.all(32),
            child: Text(
              _inChat ? 'Type at least 2 letters to search this chat.' : 'Find a message, a chat or a teammate.',
              textAlign: TextAlign.center,
              style: TextStyle(color: c.text2),
            ),
          ),
        if (chats.isNotEmpty) ...[
          header('CHATS & CHANNELS'),
          for (final i in chats)
            ListTile(
              leading: i.ref.kind == ConvKind.channel
                  ? Avatar(name: i.title, kind: AvatarKind.channel, size: 40, imageUrl: i.iconUrl, channelPrivate: i.channelType == 'private')
                  : i.isNexa
                      ? const Avatar(name: 'Timo', kind: AvatarKind.nexa, size: 40)
                      : i.isGroup
                          ? Avatar(name: i.title, kind: AvatarKind.group, size: 40, imageUrl: i.iconUrl)
                          : Avatar(name: i.title, imageUrl: i.avatarUser?.imageUrl(baseUrl), size: 40),
              title: Text(i.ref.kind == ConvKind.channel ? '# ${i.title}' : i.title),
              onTap: () => context.push('/chat/${i.ref.kind == ConvKind.channel ? 'channel' : 'dm'}/${i.ref.id}'),
            ),
        ],
        if (people.isNotEmpty) ...[
          header('PEOPLE'),
          for (final p in people)
            ListTile(
              leading: Avatar(name: asStr(p['name']), imageUrl: asStr(p['image_name']).isEmpty ? null : '$baseUrl${asStr(p['image_name'])}', size: 40),
              title: Text(asStr(p['name'])),
              subtitle: Text(asStr(p['email']), maxLines: 1, overflow: TextOverflow.ellipsis),
              onTap: () => _openPerson(asInt(p['id'])),
            ),
        ],
        if (_error != null) Padding(padding: const EdgeInsets.all(16), child: Text(_error!, style: TextStyle(color: c.danger))),
        if (q.length >= 2 && _ran.isNotEmpty) ...[
          header('MESSAGES'),
          if (_hits.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: Text('No messages match "$_ran". Search matches whole words.', style: TextStyle(color: c.text3)),
            ),
          for (final h in _hits)
            ListTile(
              leading: h.message.isBot
                  ? const Avatar(name: 'Timo', kind: AvatarKind.nexa, size: 40)
                  : Avatar(name: h.message.user.name, imageUrl: h.message.user.imageUrl(baseUrl), size: 40),
              title: Row(children: [
                Expanded(child: Text(_inChat ? h.message.user.name : '${h.message.user.name} · ${h.where}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600))),
                Text(dayLabel(h.message.createdAt), style: TextStyle(fontSize: 12, color: c.text3)),
              ]),
              subtitle: _Highlighted(text: messagePreview(h.message), query: _ran),
              onTap: () => _open(h.message),
            ),
        ],
      ]),
    );
  }

  /// Opens (or creates) the 1:1 chat with a person.
  Future<void> _openPerson(int userId) async {
    try {
      final data = asMap(unwrap(await ref.read(apiProvider).post('chat/direct', body: {'participant_ids': [userId]})));
      if (mounted) context.push('/chat/dm/${asInt(data['id'])}');
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }
}

/// Preview text with the search words in bold.
class _Highlighted extends StatelessWidget {
  const _Highlighted({required this.text, required this.query});
  final String text;
  final String query;

  @override
  Widget build(BuildContext context) {
    final words = query.toLowerCase().split(RegExp(r'\s+')).where((w) => w.length >= 2).toList();
    if (words.isEmpty) return Text(text, maxLines: 2, overflow: TextOverflow.ellipsis);
    final pattern = RegExp(words.map(RegExp.escape).join('|'), caseSensitive: false);
    final spans = <TextSpan>[];
    var last = 0;
    for (final m in pattern.allMatches(text)) {
      if (m.start > last) spans.add(TextSpan(text: text.substring(last, m.start)));
      spans.add(TextSpan(text: m.group(0), style: TextStyle(fontWeight: FontWeight.w700, color: context.c.text)));
      last = m.end;
    }
    if (last < text.length) spans.add(TextSpan(text: text.substring(last)));
    return Text.rich(TextSpan(children: spans), maxLines: 2, overflow: TextOverflow.ellipsis);
  }
}
