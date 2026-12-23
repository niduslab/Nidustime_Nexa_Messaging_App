import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/json.dart';
import '../../../core/auth/auth_state.dart';
import '../../../core/safety/blocked_users.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/ui/kit.dart';
import '../models.dart';
import 'media.dart';
import 'voice.dart';

/// Everything shared in a chat: photos/videos grid, files, voice notes.
/// Built from the message list (newest first, 100 at a time), so hidden and
/// cleared messages stay out.
class SharedMediaScreen extends ConsumerStatefulWidget {
  const SharedMediaScreen({super.key, required this.base});

  /// `chat/channels/{id}` or `chat/direct/{id}`.
  final String base;

  @override
  ConsumerState<SharedMediaScreen> createState() => _SharedMediaScreenState();
}

class _SharedMediaScreenState extends ConsumerState<SharedMediaScreen> {
  final _items = <Attachment>[];
  int? _oldestId;
  bool _more = true;
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_loading || !_more) return;
    setState(() => _loading = true);
    try {
      final res = asMap(await ref.read(apiProvider).get('${widget.base}/messages', query: {
        if (_oldestId == null) 'latest': 1 else 'before_id': _oldestId,
        'limit': 100,
        'no_mark_read': 1,
      }));
      final rows = asList(res['data']).map(asMap).toList();
      // Oldest first from the server; show newest first.
      final ids = rows.map((r) => asInt(r['id'])).where((id) => id > 0).toList();
      final blocked = ref.read(blockedProvider);
      final found = <Attachment>[
        for (final r in rows.reversed)
          if (r['is_deleted'] != true && !blocked.has(asInt(asMap(r['user'])['id'] ?? r['user_id']))) ...asList(r['attachments']).map((a) => Attachment.fromJson(asMap(a))).where((a) => a.url.isNotEmpty),
      ];
      setState(() {
        _items.addAll(found);
        if (ids.isNotEmpty) _oldestId = ids.reduce((a, b) => a < b ? a : b);
        _more = rows.length >= 100 && asMap(res['meta'])['has_more'] != false;
      });
    } catch (e) {
      setState(() => _error = 'Could not load media');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final visual = _items.where((a) => a.type == 'image' || a.type == 'video').toList();
    final files = _items.where((a) => a.type != 'image' && a.type != 'video' && a.type != 'audio').toList();
    final voice = _items.where((a) => a.type == 'audio').toList();
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Media, files and voice'),
          bottom: TabBar(tabs: [
            Tab(text: 'Media${visual.isEmpty ? '' : ' (${visual.length})'}'),
            Tab(text: 'Files${files.isEmpty ? '' : ' (${files.length})'}'),
            Tab(text: 'Voice${voice.isEmpty ? '' : ' (${voice.length})'}'),
          ]),
        ),
        body: _error != null && _items.isEmpty
            ? EmptyState(icon: Icons.error_outline_rounded, title: 'Could not load', message: _error!, action: 'Try again', onAction: () {
                setState(() => _error = null);
                _load();
              })
            : TabBarView(children: [
                _paged(visual.isEmpty ? _empty(Icons.photo_outlined, 'No photos or videos') : _grid(visual)),
                _paged(files.isEmpty ? _empty(Icons.insert_drive_file_outlined, 'No files') : _files(files)),
                _paged(voice.isEmpty ? _empty(Icons.mic_none_rounded, 'No voice notes') : _voice(voice)),
              ]),
      ),
    );
  }

  /// Loads the next page when scrolled near the end.
  Widget _paged(Widget child) => NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (n.metrics.pixels > n.metrics.maxScrollExtent - 300) _load();
          return false;
        },
        child: Column(children: [
          Expanded(child: child),
          if (_loading) const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))),
          if (!_loading && _more)
            TextButton(onPressed: _load, child: const Text('Load older')),
        ]),
      );

  Widget _empty(IconData icon, String title) =>
      _loading ? const SizedBox.shrink() : EmptyState(icon: icon, title: title, message: 'Things shared in this chat show up here.');

  Widget _grid(List<Attachment> items) {
    final images = items.where((a) => a.type == 'image').toList();
    return GridView.builder(
      padding: const EdgeInsets.all(2),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 130, mainAxisSpacing: 2, crossAxisSpacing: 2),
      itemCount: items.length,
      itemBuilder: (context, i) {
        final a = items[i];
        if (a.type == 'video') {
          return GestureDetector(
            onTap: () => Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(builder: (_) => VideoViewer(attachment: a))),
            child: const ColoredBox(color: Colors.black87, child: Center(child: Icon(Icons.play_circle_outline_rounded, color: Colors.white, size: 40))),
          );
        }
        return GestureDetector(
          onTap: () => openImageViewer(context, images, images.indexOf(a)),
          child: Image.network(
            a.url,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => const ColoredBox(color: Color(0x22000000), child: Icon(Icons.broken_image_outlined, color: Colors.black38)),
          ),
        );
      },
    );
  }

  Widget _files(List<Attachment> items) {
    final c = context.c;
    return ListView.separated(
      itemCount: items.length,
      separatorBuilder: (_, _) => Divider(height: 1, color: c.divider),
      itemBuilder: (_, i) {
        final a = items[i];
        return ListTile(
          leading: CircleAvatar(backgroundColor: c.primarySoft, child: Icon(Icons.insert_drive_file_outlined, color: c.primary)),
          title: Text(a.name.isEmpty ? 'File' : a.name, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(_size(a.size)),
          trailing: Icon(Icons.download_rounded, color: c.text2),
          onTap: () => openExternal(a.url),
        );
      },
    );
  }

  Widget _voice(List<Attachment> items) {
    final c = context.c;
    return ListView.builder(
      padding: const EdgeInsets.all(12),
      itemCount: items.length,
      itemBuilder: (_, i) => Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: c.divider)),
        child: VoiceNotePlayer(attachment: items[i], fg: c.text, meta: c.text2, accent: c.primary),
      ),
    );
  }

  static String _size(int b) {
    if (b <= 0) return '';
    if (b < 1024) return '$b B';
    if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(0)} KB';
    return '${(b / 1024 / 1024).toStringAsFixed(1)} MB';
  }
}
