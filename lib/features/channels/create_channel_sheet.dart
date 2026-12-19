import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../../core/api/json.dart';
import '../../core/auth/auth_state.dart';
import '../../core/theme/app_colors.dart';

/// New channel form. Returns the new channel id, or null when cancelled.
/// People are added from the channel's info screen afterwards (the create
/// endpoint takes no member list).
Future<int?> showCreateChannel(BuildContext context) => showModalBottomSheet<int>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      builder: (_) => const _CreateChannel(),
    );

class _CreateChannel extends ConsumerStatefulWidget {
  const _CreateChannel();

  @override
  ConsumerState<_CreateChannel> createState() => _CreateChannelState();
}

class _CreateChannelState extends ConsumerState<_CreateChannel> {
  final _name = TextEditingController();
  final _desc = TextEditingController();
  String _type = 'public';
  String _category = 'general';
  bool _readOnly = false;
  bool _busy = false;
  String? _error;

  static const _categories = {
    'general': 'General',
    'team': 'Team',
    'department': 'Department',
    'project': 'Project',
    'announcement': 'Announcement',
  };

  @override
  void dispose() {
    _name.dispose();
    _desc.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final res = asMap(unwrap(await ref.read(apiProvider).post('chat/channels', body: {
        'name': _name.text.trim(),
        if (_desc.text.trim().isNotEmpty) 'description': _desc.text.trim(),
        'type': _type,
        'channel_category': _category,
        'is_read_only': _readOnly,
      })));
      if (mounted) Navigator.pop(context, asInt(res['id']));
    } on ApiException catch (e) {
      setState(() {
        _busy = false;
        _error = e.errors?.values.expand((v) => v is List ? v : [v]).join('\n') ?? e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
          Row(children: [
            Expanded(child: Text('New channel', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: c.text))),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(88, 40)),
              onPressed: _busy || _name.text.trim().isEmpty ? null : _create,
              child: _busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Create'),
            ),
          ]),
          const SizedBox(height: 10),
          TextField(
            controller: _name,
            autofocus: true,
            maxLength: 255,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: 'Name', hintText: 'e.g. design-team', prefixText: '# ', counterText: ''),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _desc,
            maxLength: 1000,
            minLines: 1,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'Description (optional)', counterText: ''),
          ),
          const SizedBox(height: 14),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'public', label: Text('Public'), icon: Icon(Icons.tag_rounded)),
              ButtonSegment(value: 'private', label: Text('Private'), icon: Icon(Icons.lock_outline_rounded)),
            ],
            selected: {_type},
            onSelectionChanged: (s) => setState(() => _type = s.first),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              _type == 'public' ? 'Anyone in the company can find and join it.' : 'Only people you add can see it.',
              style: TextStyle(fontSize: 12.5, color: c.text2),
            ),
          ),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: Text('Category', style: TextStyle(fontSize: 14, color: c.text))),
            DropdownButton<String>(
              value: _category,
              underline: const SizedBox(),
              items: [for (final e in _categories.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
              onChanged: (v) => setState(() => _category = v ?? 'general'),
            ),
          ]),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: const Text('Only admins can post'),
            value: _readOnly,
            onChanged: (v) => setState(() => _readOnly = v),
          ),
          if (_error != null) Text(_error!, style: TextStyle(color: c.danger, fontSize: 13)),
        ]),
      ),
    );
  }
}
