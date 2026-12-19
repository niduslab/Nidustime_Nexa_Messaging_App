import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/json.dart';
import '../../core/auth/auth_state.dart';
import '../../core/theme/app_colors.dart';
import '../../core/ui/kit.dart';
import '../chat/presence.dart';
import 'inbox_controller.dart';

final directoryProvider = FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  return asList(unwrap(await ref.watch(apiProvider).get('chat/directory'))).map(asMap).toList();
});

/// Pick a teammate (1:1 chat) or several + a name (group).
class NewChatScreen extends ConsumerStatefulWidget {
  const NewChatScreen({super.key, this.startGroup = false});

  /// Open straight into group creation (member picker).
  final bool startGroup;

  @override
  ConsumerState<NewChatScreen> createState() => _NewChatScreenState();
}

class _NewChatScreenState extends ConsumerState<NewChatScreen> {
  String _q = '';
  late bool _group = widget.startGroup;
  final Set<int> _picked = {};
  bool _busy = false;

  Future<void> _create(List<int> ids, {String? name}) async {
    setState(() => _busy = true);
    try {
      final data = asMap(unwrap(await ref.read(apiProvider).post('chat/direct', body: {
        'participant_ids': ids,
        if (name != null && name.isNotEmpty) 'name': name,
      })));
      ref.read(inboxProvider.notifier).refresh();
      if (mounted) context.pushReplacement('/chat/dm/${asInt(data['id'])}');
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _createGroup() async {
    final ctl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Group name'),
        content: TextField(controller: ctl, autofocus: true, decoration: const InputDecoration(hintText: 'e.g. Design team')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, ctl.text.trim()), child: const Text('Create')),
        ],
      ),
    );
    if (name == null) return;
    await _create(_picked.toList(), name: name);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final online = ref.watch(presenceProvider);
    final baseUrl = ref.watch(sessionProvider).server.baseUrl;
    final async = ref.watch(directoryProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(_group ? (_picked.isEmpty ? 'New group' : '${_picked.length} selected') : 'New chat'),
        actions: [
          if (_group)
            TextButton(onPressed: _picked.length < 2 || _busy ? null : _createGroup, child: const Text('Next'))
        ],
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: TextField(
            autofocus: true,
            onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
            decoration: InputDecoration(
              hintText: 'Search people',
              prefixIcon: Icon(Icons.search_rounded, color: c.text2),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(999), borderSide: BorderSide.none),
            ),
          ),
        ),
        if (!_group)
          ListTile(
            leading: CircleAvatar(radius: 22, backgroundColor: c.primarySoft, child: Icon(Icons.group_add_outlined, color: c.primary)),
            title: const Text('New group', style: TextStyle(fontWeight: FontWeight.w600)),
            onTap: () => setState(() => _group = true),
          ),
        Expanded(
          child: async.when(
            loading: () => ListView(children: List.generate(8, (_) => const SkeletonTile())),
            error: (e, _) => EmptyState(icon: Icons.wifi_off_rounded, title: 'Could not load people', message: '$e'),
            data: (people) {
              final list = people.where((p) => _q.isEmpty || asStr(p['name']).toLowerCase().contains(_q) || asStr(p['email']).toLowerCase().contains(_q)).toList();
              if (list.isEmpty) return const EmptyState(icon: Icons.person_search_outlined, title: 'Nobody found');
              return ListView.builder(
                itemCount: list.length,
                itemBuilder: (_, i) {
                  final p = list[i];
                  final id = asInt(p['id']);
                  return ListTile(
                    leading: Avatar(
                      name: asStr(p['name']),
                      size: 44,
                      online: online.contains(id),
                      imageUrl: asStr(p['image_name']).isEmpty ? null : '$baseUrl${asStr(p['image_name'])}',
                    ),
                    title: Text(asStr(p['name']), style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text(asStr(p['email']), maxLines: 1, overflow: TextOverflow.ellipsis),
                    trailing: _group
                        ? Checkbox(value: _picked.contains(id), onChanged: (_) => setState(() => _picked.contains(id) ? _picked.remove(id) : _picked.add(id)))
                        : null,
                    onTap: _busy
                        ? null
                        : () {
                            if (_group) {
                              setState(() => _picked.contains(id) ? _picked.remove(id) : _picked.add(id));
                            } else {
                              _create([id]);
                            }
                          },
                  );
                },
              );
            },
          ),
        ),
      ]),
    );
  }
}
