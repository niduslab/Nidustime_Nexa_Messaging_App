import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/json.dart';
import '../../core/auth/auth_state.dart';
import '../../core/theme/app_colors.dart';
import '../../core/ui/kit.dart';
import '../inbox/inbox_controller.dart';
import 'create_channel_sheet.dart';

/// My channels grouped by category (department / team / project / ...).
final myChannelsProvider = FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  final res = await ref.watch(apiProvider).get('chat/channels', query: {'without_members': 1});
  return asList(asMap(res)['data']).map(asMap).toList();
});

const _categoryLabels = {
  'announcement': 'Announcements',
  'department': 'Departments',
  'team': 'Teams',
  'project': 'Projects',
  'general': 'General',
};

class ChannelsScreen extends ConsumerStatefulWidget {
  const ChannelsScreen({super.key});

  @override
  ConsumerState<ChannelsScreen> createState() => _ChannelsScreenState();
}

class _ChannelsScreenState extends ConsumerState<ChannelsScreen> {
  final Set<String> _collapsed = {};

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final async = ref.watch(myChannelsProvider);

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 60,
        title: Text('Channels', style: Theme.of(context).textTheme.titleLarge),
        actions: [
          IconButton(tooltip: 'Browse channels', icon: const Icon(Icons.explore_outlined), onPressed: () => context.push('/channels/discover')),
          const SizedBox(width: 4),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        heroTag: 'new-channel',
        tooltip: 'New channel',
        onPressed: () async {
          final id = await showCreateChannel(context);
          if (id == null || !context.mounted) return;
          ref.invalidate(myChannelsProvider);
          ref.read(inboxProvider.notifier).refresh();
          context.push('/chat/channel/$id');
        },
        child: const Icon(Icons.add_comment_rounded),
      ),
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(myChannelsProvider.future),
        child: async.when(
          loading: () => ListView(children: List.generate(6, (_) => const SkeletonTile())),
          error: (e, _) => ListView(children: [EmptyState(icon: Icons.wifi_off_rounded, title: 'Could not load channels', message: '$e')]),
          data: (channels) {
            final unreadTotal = channels.fold<int>(0, (a, ch) => a + asInt(ch['unread_count']));
            final groups = <String, List<Map<String, dynamic>>>{};
            for (final ch in channels) {
              groups.putIfAbsent(asStr(ch['channel_category']).isEmpty ? 'general' : asStr(ch['channel_category']), () => []).add(ch);
            }
            final order = _categoryLabels.keys.where(groups.containsKey).toList();

            return ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.only(bottom: 96),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: _HeroCard(
                    title: unreadTotal > 0 ? '$unreadTotal unread' : 'All caught up',
                    subtitle: '${channels.length} channels · tap to discover more',
                    onTap: () => context.push('/channels/discover'),
                  ),
                ),
                if (channels.isEmpty)
                  EmptyState(
                    icon: Icons.tag_rounded,
                    title: 'You are not in any channel yet',
                    action: 'Browse channels',
                    onAction: () => context.push('/channels/discover'),
                  ),
                for (final cat in order) ...[
                  InkWell(
                    onTap: () => setState(() => _collapsed.contains(cat) ? _collapsed.remove(cat) : _collapsed.add(cat)),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 14, 16, 6),
                      child: Row(children: [
                        Text(_categoryLabels[cat]!, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: c.text2, letterSpacing: 0.2)),
                        const Spacer(),
                        AnimatedRotation(
                          turns: _collapsed.contains(cat) ? -0.25 : 0,
                          duration: const Duration(milliseconds: 180),
                          child: Icon(Icons.expand_more_rounded, color: c.text3),
                        ),
                      ]),
                    ),
                  ),
                  if (!_collapsed.contains(cat))
                    for (final ch in groups[cat]!) _ChannelRow(ch: ch),
                  const Divider(indent: 20, endIndent: 20),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

class _HeroCard extends StatelessWidget {
  const _HeroCard({required this.title, required this.subtitle, required this.onTap});
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Material(
      color: c.primarySoft,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: c.text)),
                const SizedBox(height: 4),
                Text(subtitle, style: TextStyle(fontSize: 13, color: c.text2)),
              ]),
            ),
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(color: c.primary, borderRadius: BorderRadius.circular(16)),
              child: const Icon(Icons.forum_rounded, color: Colors.white, size: 28),
            ),
          ]),
        ),
      ),
    );
  }
}

class _ChannelRow extends StatelessWidget {
  const _ChannelRow({required this.ch});
  final Map<String, dynamic> ch;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final unread = asInt(ch['unread_count']);
    final muted = asMap(ch['my_settings'])['is_muted'] == true;
    final private = asStr(ch['type']) == 'private';
    return InkWell(
      onTap: () => context.push('/chat/channel/${asInt(ch['id'])}?unread=$unread'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        child: Row(children: [
          Icon(private ? Icons.lock_outline_rounded : Icons.tag_rounded, size: 20, color: unread > 0 ? c.text : c.text2),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              asStr(ch['name']),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 15.5, fontWeight: unread > 0 ? FontWeight.w700 : FontWeight.w500, color: unread > 0 ? c.text : c.text2),
            ),
          ),
          if (muted) Icon(Icons.notifications_off_outlined, size: 16, color: c.text3),
          if (unread > 0) ...[const SizedBox(width: 6), CountBadge(unread, muted: muted)],
        ]),
      ),
    );
  }
}

/// Public channels I am not in yet.
class DiscoverChannelsScreen extends ConsumerStatefulWidget {
  const DiscoverChannelsScreen({super.key});

  @override
  ConsumerState<DiscoverChannelsScreen> createState() => _DiscoverChannelsScreenState();
}

class _DiscoverChannelsScreenState extends ConsumerState<DiscoverChannelsScreen> {
  List<Map<String, dynamic>>? _items;
  String _q = '';
  final Set<int> _joining = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final res = await ref.read(apiProvider).get('chat/channels/discover', query: {if (_q.isNotEmpty) 'search': _q});
      if (mounted) setState(() => _items = asList(asMap(res)['data']).map(asMap).toList());
    } catch (_) {
      if (mounted) setState(() => _items = []);
    }
  }

  Future<void> _join(int id) async {
    setState(() => _joining.add(id));
    try {
      await ref.read(apiProvider).post('chat/channels/$id/join');
      ref.invalidate(myChannelsProvider);
      if (mounted) context.pushReplacement('/chat/channel/$id');
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _joining.remove(id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final items = _items;
    return Scaffold(
      appBar: AppBar(title: const Text('Browse channels')),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: TextField(
            onChanged: (v) {
              _q = v.trim();
              _load();
            },
            decoration: InputDecoration(
              hintText: 'Search channels',
              prefixIcon: Icon(Icons.search_rounded, color: c.text2),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(999), borderSide: BorderSide.none),
            ),
          ),
        ),
        Expanded(
          child: items == null
              ? ListView(children: List.generate(6, (_) => const SkeletonTile()))
              : items.isEmpty
                  ? const EmptyState(icon: Icons.explore_outlined, title: 'No new public channels', message: 'You are already in every public channel.')
                  : ListView.separated(
                      itemCount: items.length,
                      separatorBuilder: (_, _) => const Divider(indent: 72),
                      itemBuilder: (_, i) {
                        final ch = items[i];
                        final id = asInt(ch['id']);
                        return ListTile(
                          leading: Avatar(name: asStr(ch['name']), kind: AvatarKind.channel, size: 44),
                          title: Text('# ${asStr(ch['name'])}', style: const TextStyle(fontWeight: FontWeight.w600)),
                          subtitle: Text(
                            asStr(ch['description']).isEmpty ? '${asInt(ch['members_count'])} members' : asStr(ch['description']),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: FilledButton.tonal(
                            style: FilledButton.styleFrom(minimumSize: const Size(72, 38)),
                            onPressed: _joining.contains(id) ? null : () => _join(id),
                            child: Text(_joining.contains(id) ? '…' : 'Join'),
                          ),
                        );
                      },
                    ),
        ),
      ]),
    );
  }
}
