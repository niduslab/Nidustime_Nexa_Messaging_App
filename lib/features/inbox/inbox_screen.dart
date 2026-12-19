import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/realtime/reverb_client.dart';
import '../../core/theme/app_colors.dart';
import '../../core/ui/kit.dart';
import '../chat/models.dart';
import '../channels/create_channel_sheet.dart';
import 'chat_tile.dart';
import 'inbox_controller.dart';

class InboxScreen extends ConsumerStatefulWidget {
  const InboxScreen({super.key, this.archived = false});
  final bool archived;

  @override
  ConsumerState<InboxScreen> createState() => _InboxScreenState();
}

class _InboxScreenState extends ConsumerState<InboxScreen> {
  final _search = TextEditingController();
  InboxFilter _filter = InboxFilter.all;
  String _query = '';

  /// One entry point for everything you can start: chat, group, channel.
  void _showCreateMenu(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.person_add_alt_1_rounded),
            title: const Text('New chat'),
            subtitle: const Text('Message a teammate'),
            onTap: () {
              Navigator.pop(sheet);
              context.push('/new-chat');
            },
          ),
          ListTile(
            leading: const Icon(Icons.group_add_rounded),
            title: const Text('New group'),
            subtitle: const Text('Chat with several teammates'),
            onTap: () {
              Navigator.pop(sheet);
              context.push('/new-chat?group=1');
            },
          ),
          ListTile(
            leading: const Icon(Icons.tag_rounded),
            title: const Text('New channel'),
            subtitle: const Text('A shared space for a team or topic'),
            onTap: () async {
              Navigator.pop(sheet);
              final id = await showCreateChannel(context);
              if (id == null || !context.mounted) return;
              ref.read(inboxProvider.notifier).refresh();
              context.push('/chat/channel/$id');
            },
          ),
        ]),
      ),
    );
  }

  StateNotifierProvider<InboxController, InboxState> get _p => inboxProvider;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<InboxItem> _visible(List<InboxItem> items) {
    final q = _query.trim().toLowerCase();
    return items.where((i) {
      if (q.isNotEmpty && !i.title.toLowerCase().contains(q) && !(i.lastMessage?.content.toLowerCase().contains(q) ?? false)) return false;
      return switch (_filter) {
        InboxFilter.all => true,
        InboxFilter.unread => i.unread > 0 || i.markedUnread,
        InboxFilter.groups => i.isGroup,
        InboxFilter.channels => i.ref.kind == ConvKind.channel,
        InboxFilter.favorites => i.pinned,
      };
    }).toList();
  }

  void _open(InboxItem item) {
    final unread = item.unread;
    ref.read(widget.archived ? archivedInboxProvider.notifier : _p.notifier).markOpened(item.ref);
    context.push('/chat/${item.ref.kind.name}/${item.ref.id}?unread=$unread');
  }

  Future<void> _actions(InboxItem item) async {
    HapticFeedback.mediumImpact();
    final ctl = ref.read(widget.archived ? archivedInboxProvider.notifier : _p.notifier);
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) {
        Widget tile(IconData icon, String label, VoidCallback onTap, {Color? color}) => ListTile(
              leading: Icon(icon, color: color),
              title: Text(label, style: TextStyle(color: color, fontWeight: FontWeight.w500)),
              onTap: () {
                Navigator.pop(ctx);
                onTap();
              },
            );
        return SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(item.title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700), maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            tile(item.pinned ? Icons.push_pin_outlined : Icons.push_pin_rounded, item.pinned ? 'Unpin' : 'Pin to top',
                () => ctl.updateSettings(item, {'is_pinned': !item.pinned})),
            tile(item.muted ? Icons.notifications_active_outlined : Icons.notifications_off_outlined, item.muted ? 'Unmute' : 'Mute',
                () => item.muted ? ctl.updateSettings(item, {'is_muted': false}) : _muteOptions(item, ctl)),
            tile(item.unread > 0 || item.markedUnread ? Icons.mark_chat_read_outlined : Icons.mark_chat_unread_outlined,
                item.unread > 0 || item.markedUnread ? 'Mark as read' : 'Mark as unread',
                () => ctl.updateSettings(item, {'marked_unread': !(item.unread > 0 || item.markedUnread)})),
            tile(item.archived ? Icons.unarchive_outlined : Icons.archive_outlined, item.archived ? 'Unarchive' : 'Archive',
                () => ctl.updateSettings(item, {'is_archived': !item.archived})),
            const SizedBox(height: 8),
          ]),
        );
      },
    );
  }

  Future<void> _muteOptions(InboxItem item, InboxController ctl) async {
    final choice = await showModalBottomSheet<Duration?>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text('Mute notifications for…', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          ),
          for (final (label, d) in [('8 hours', const Duration(hours: 8)), ('1 week', const Duration(days: 7)), ('Always', Duration.zero)])
            ListTile(title: Text(label), onTap: () => Navigator.pop(ctx, d)),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (choice == null) return;
    await ctl.updateSettings(item, {
      'is_muted': true,
      if (choice != Duration.zero) 'muted_until': DateTime.now().add(choice).toUtc().toIso8601String(),
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final p = widget.archived ? archivedInboxProvider : _p;
    final state = ref.watch(p);
    final connected = ref.watch(connectionProvider).valueOrNull ?? true;
    final items = _visible(state.items);
    final unreadCount = state.items.where((i) => i.unread > 0 || i.markedUnread).length;
    final groupCount = state.items.where((i) => i.isGroup).length;

    return Scaffold(
      appBar: widget.archived
          ? AppBar(title: const Text('Archived'))
          : AppBar(
              toolbarHeight: 60,
              title: Text('Chats', style: Theme.of(context).textTheme.titleLarge),
              actions: [
                IconButton(
                  tooltip: 'Search messages',
                  icon: const Icon(Icons.manage_search_rounded),
                  onPressed: () => context.push('/search'),
                ),
                IconButton(
                  tooltip: 'Starred messages',
                  icon: const Icon(Icons.star_outline_rounded),
                  onPressed: () => context.push('/starred'),
                ),
                const SizedBox(width: 4),
              ],
            ),
      floatingActionButton: widget.archived
          ? null
          : FloatingActionButton(
              tooltip: 'New chat, group or channel',
              onPressed: () => _showCreateMenu(context),
              child: const Icon(Icons.edit_square),
            ),
      body: Column(children: [
        ConnectionBanner(visible: !connected),
        Expanded(
          child: RefreshIndicator(
            onRefresh: () => ref.read(p.notifier).refresh(),
            child: NotificationListener<ScrollNotification>(
              onNotification: (n) {
                if (n.metrics.pixels > n.metrics.maxScrollExtent - 400) ref.read(p.notifier).loadMore();
                return false;
              },
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  if (!widget.archived) ...[
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                        child: TextField(
                          controller: _search,
                          onChanged: (v) => setState(() => _query = v),
                          textInputAction: TextInputAction.search,
                          onSubmitted: (v) {
                            if (v.trim().isNotEmpty && items.isEmpty) context.push('/nexa?q=${Uri.encodeQueryComponent(v.trim())}');
                          },
                          decoration: InputDecoration(
                            hintText: 'Ask Timo or search',
                            prefixIcon: Icon(Icons.search_rounded, color: c.text2),
                            suffixIcon: _query.isEmpty
                                ? Icon(Icons.auto_awesome_rounded, color: c.nexa, size: 20)
                                : IconButton(
                                    icon: const Icon(Icons.close_rounded),
                                    onPressed: () => setState(() {
                                      _search.clear();
                                      _query = '';
                                    }),
                                  ),
                            contentPadding: const EdgeInsets.symmetric(vertical: 10),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(999), borderSide: BorderSide.none),
                            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(999), borderSide: BorderSide(color: c.primary)),
                          ),
                        ),
                      ),
                    ),
                    SliverToBoxAdapter(
                      child: SizedBox(
                        height: 40,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          children: [
                            _chip('All', InboxFilter.all),
                            _chip(unreadCount > 0 ? 'Unread $unreadCount' : 'Unread', InboxFilter.unread),
                            _chip(groupCount > 0 ? 'Groups $groupCount' : 'Groups', InboxFilter.groups),
                            _chip('Channels', InboxFilter.channels),
                            _chip('Favorites', InboxFilter.favorites),
                          ],
                        ),
                      ),
                    ),
                    SliverToBoxAdapter(
                      child: InkWell(
                        onTap: () => context.push('/archived'),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(28, 12, 20, 8),
                          child: Row(children: [
                            Icon(Icons.archive_outlined, color: c.text2, size: 22),
                            const SizedBox(width: 22),
                            Text('Archived', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: c.text)),
                          ]),
                        ),
                      ),
                    ),
                  ],
                  if (state.loading && state.items.isEmpty)
                    SliverList.builder(itemCount: 8, itemBuilder: (_, _) => const SkeletonTile())
                  else if (items.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: _query.isNotEmpty
                          ? EmptyState(
                              icon: Icons.auto_awesome_rounded,
                              title: 'No chats match "$_query"',
                              message: 'Ask Timo instead?',
                              action: 'Ask Timo',
                              onAction: () => context.push('/nexa?q=${Uri.encodeQueryComponent(_query.trim())}'),
                            )
                          : EmptyState(
                              icon: widget.archived ? Icons.archive_outlined : Icons.chat_bubble_outline_rounded,
                              title: widget.archived ? 'No archived chats' : 'No chats here yet',
                              message: widget.archived ? null : 'Start a conversation with a teammate.',
                              action: widget.archived ? null : 'New chat',
                              onAction: () => context.push('/new-chat'),
                            ),
                    )
                  else
                    SliverList.builder(
                      itemCount: items.length + (state.loadingMore ? 1 : 0),
                      itemBuilder: (_, i) {
                        if (i >= items.length) {
                          return const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator(strokeWidth: 2)));
                        }
                        final item = items[i];
                        return _Swipe(
                          key: ValueKey(item.ref.key),
                          item: item,
                          onArchive: () => ref.read(p.notifier).updateSettings(item, {'is_archived': !item.archived}),
                          onPin: () => ref.read(p.notifier).updateSettings(item, {'is_pinned': !item.pinned}),
                          child: ChatTile(item: item, onTap: () => _open(item), onLongPress: () => _actions(item)),
                        );
                      },
                    ),
                  const SliverToBoxAdapter(child: SizedBox(height: 96)),
                ],
              ),
            ),
          ),
        ),
      ]),
    );
  }

  Widget _chip(String label, InboxFilter f) {
    final selected = _filter == f;
    final c = context.c;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        showCheckmark: false,
        labelStyle: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: selected ? c.primary : c.text2),
        onSelected: (_) => setState(() => _filter = f),
      ),
    );
  }
}

/// Swipe left: archive. Swipe right: pin. The row snaps back; the action
/// runs (no destructive dismiss).
class _Swipe extends StatelessWidget {
  const _Swipe({super.key, required this.item, required this.child, required this.onArchive, required this.onPin});
  final InboxItem item;
  final Widget child;
  final VoidCallback onArchive;
  final VoidCallback onPin;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    Widget bg(Alignment a, Color color, IconData icon, String label) => Container(
          color: color,
          alignment: a,
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, color: Colors.white),
            const SizedBox(height: 2),
            Text(label, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600)),
          ]),
        );

    return Dismissible(
      key: ValueKey('swipe-${item.ref.key}'),
      background: bg(Alignment.centerLeft, c.primary, Icons.push_pin_rounded, item.pinned ? 'Unpin' : 'Pin'),
      secondaryBackground: bg(Alignment.centerRight, c.text2, Icons.archive_outlined, item.archived ? 'Unarchive' : 'Archive'),
      confirmDismiss: (dir) async {
        HapticFeedback.lightImpact();
        dir == DismissDirection.startToEnd ? onPin() : onArchive();
        return false;
      },
      child: child,
    );
  }
}
