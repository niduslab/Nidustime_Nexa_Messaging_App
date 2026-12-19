import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../models.dart';
import 'voice.dart';

/// Server limit per file (FileController: max:10240 KB).
const kMaxUploadBytes = 10 * 1024 * 1024;

enum AttachChoice { camera, video, gallery, document, poll }

/// WhatsApp-style grid of what to attach.
Future<AttachChoice?> showAttachSheet(BuildContext context, {bool allowPoll = true}) {
  final c = context.c;
  Widget tile(BuildContext sheet, AttachChoice v, IconData icon, String label, Color color) => InkWell(
        borderRadius: BorderRadius.circular(16),
        // Pop the sheet's own (root) navigator, not the chat screen's.
        onTap: () => Navigator.of(sheet, rootNavigator: true).pop(v),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            CircleAvatar(radius: 26, backgroundColor: color, child: Icon(icon, color: Colors.white, size: 24)),
            const SizedBox(height: 6),
            Text(label, style: TextStyle(fontSize: 12.5, color: c.text2, fontWeight: FontWeight.w500)),
          ]),
        ),
      );
  return showModalBottomSheet<AttachChoice>(
    context: context,
    useRootNavigator: true,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        child: GridView(
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 4, mainAxisExtent: 104),
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          children: [
            tile(ctx, AttachChoice.gallery, Icons.photo_library_rounded, 'Gallery', const Color(0xFF7C3AED)),
            tile(ctx, AttachChoice.camera, Icons.photo_camera_rounded, 'Camera', const Color(0xFFDB2777)),
            tile(ctx, AttachChoice.video, Icons.videocam_rounded, 'Video', const Color(0xFFEA580C)),
            tile(ctx, AttachChoice.document, Icons.insert_drive_file_rounded, 'Document', const Color(0xFF2563EB)),
            if (allowPoll) tile(ctx, AttachChoice.poll, Icons.poll_rounded, 'Poll', const Color(0xFF059669)),
          ],
        ),
      ),
    ),
  );
}

/// Runs the picker for [choice]. Files over the limit are dropped and
/// reported through [onError].
Future<List<PickedMedia>> pickMedia(AttachChoice choice, {required void Function(String) onError}) async {
  final picker = ImagePicker();
  List<({String name, String? mime, Future<List<int>> Function() read, int? size})> raw;
  try {
    switch (choice) {
      case AttachChoice.camera:
        final x = await picker.pickImage(source: ImageSource.camera, imageQuality: 85, maxWidth: 2560);
        raw = [if (x != null) (name: x.name, mime: x.mimeType, read: x.readAsBytes, size: null)];
      case AttachChoice.video:
        final x = await picker.pickVideo(source: ImageSource.camera, maxDuration: const Duration(minutes: 3));
        raw = [if (x != null) (name: x.name, mime: x.mimeType, read: x.readAsBytes, size: null)];
      case AttachChoice.gallery:
        final xs = await picker.pickMultipleMedia(imageQuality: 85, maxWidth: 2560, limit: 10);
        raw = [for (final x in xs) (name: x.name, mime: x.mimeType, read: x.readAsBytes, size: null)];
      case AttachChoice.document:
        final fs = await FilePicker.pickFiles();
        raw = [for (final f in fs) (name: f.name, mime: null, read: f.readAsBytes, size: await f.length())];
      case AttachChoice.poll:
        return const [];
    }
  } catch (e) {
    onError('Could not open the picker');
    return const [];
  }

  final out = <PickedMedia>[];
  var tooBig = 0;
  for (final r in raw) {
    if ((r.size ?? 0) > kMaxUploadBytes) {
      tooBig++;
      continue;
    }
    final bytes = await r.read();
    if (bytes.length > kMaxUploadBytes) {
      tooBig++;
      continue;
    }
    final mime = (r.mime == null || r.mime!.isEmpty || r.mime == 'application/octet-stream') ? mimeFromName(r.name) : r.mime!;
    out.add(PickedMedia(bytes: bytes is Uint8List ? bytes : Uint8List.fromList(bytes), name: r.name, mime: mime));
  }
  if (tooBig > 0) onError(tooBig == 1 ? 'That file is over 10 MB' : '$tooBig files are over 10 MB and were skipped');
  return out;
}

/// Full-screen preview of picked files with a caption box. Returns the
/// caption, or null when cancelled.
Future<String?> showMediaPreview(BuildContext context, List<PickedMedia> files, {Color? accent}) {
  return Navigator.of(context, rootNavigator: true).push<String>(MaterialPageRoute(
    fullscreenDialog: true,
    builder: (_) => _MediaPreview(files: files, accent: accent),
  ));
}

class _MediaPreview extends StatefulWidget {
  const _MediaPreview({required this.files, this.accent});
  final List<PickedMedia> files;
  final Color? accent;

  @override
  State<_MediaPreview> createState() => _MediaPreviewState();
}

class _MediaPreviewState extends State<_MediaPreview> {
  final _caption = TextEditingController();
  final _pages = PageController();
  int _at = 0;

  @override
  void dispose() {
    _caption.dispose();
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = widget.accent ?? context.c.primary;
    final files = widget.files;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(files.length == 1 ? files.first.name : '${_at + 1} of ${files.length}', style: const TextStyle(fontSize: 15)),
      ),
      body: Column(children: [
        Expanded(
          child: PageView.builder(
            controller: _pages,
            itemCount: files.length,
            onPageChanged: (i) => setState(() => _at = i),
            itemBuilder: (_, i) {
              final f = files[i];
              if (f.type == 'image') {
                return InteractiveViewer(maxScale: 4, child: Center(child: Image.memory(f.bytes, fit: BoxFit.contain)));
              }
              return Center(child: _FileGlyph(name: f.name, type: f.type, size: f.bytes.length, fg: Colors.white, meta: Colors.white70, large: true));
            },
          ),
        ),
        if (files.length > 1)
          SizedBox(
            height: 64,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              itemCount: files.length,
              separatorBuilder: (_, _) => const SizedBox(width: 6),
              itemBuilder: (_, i) => GestureDetector(
                onTap: () => _pages.animateToPage(i, duration: const Duration(milliseconds: 220), curve: Curves.easeOut),
                child: Container(
                  width: 52,
                  decoration: BoxDecoration(
                    border: Border.all(color: i == _at ? accent : Colors.transparent, width: 2),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: files[i].type == 'image'
                      ? Image.memory(files[i].bytes, fit: BoxFit.cover)
                      : ColoredBox(color: Colors.white12, child: Icon(_iconFor(files[i].type), color: Colors.white70)),
                ),
              ),
            ),
          ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
            child: Row(children: [
              Expanded(
                child: TextField(
                  controller: _caption,
                  minLines: 1,
                  maxLines: 4,
                  style: const TextStyle(color: Colors.white, fontSize: 15),
                  decoration: InputDecoration(
                    hintText: 'Add a caption…',
                    hintStyle: const TextStyle(color: Colors.white54),
                    filled: true,
                    fillColor: Colors.white12,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FloatingActionButton.small(
                heroTag: null,
                backgroundColor: accent,
                foregroundColor: onColor(accent),
                onPressed: () => Navigator.pop(context, _caption.text),
                child: const Icon(Icons.send_rounded),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}

IconData _iconFor(String type) => switch (type) {
      'audio' => Icons.graphic_eq_rounded,
      'video' => Icons.movie_rounded,
      'image' => Icons.image_rounded,
      _ => Icons.insert_drive_file_rounded,
    };

String fmtBytes(int b) => b > 1 << 20 ? '${(b / (1 << 20)).toStringAsFixed(1)} MB' : '${(b / 1024).ceil()} KB';

class _FileGlyph extends StatelessWidget {
  const _FileGlyph({required this.name, required this.type, required this.size, required this.fg, required this.meta, this.large = false});
  final String name;
  final String type;
  final int size;
  final Color fg;
  final Color meta;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final ext = name.contains('.') ? name.split('.').last.toUpperCase() : '';
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Container(
        width: large ? 56 : 38,
        height: large ? 56 : 38,
        decoration: BoxDecoration(color: fg.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(8)),
        alignment: Alignment.center,
        child: ext.isNotEmpty && ext.length <= 4 && type == 'file'
            ? Text(ext, style: TextStyle(color: fg, fontSize: large ? 14 : 11, fontWeight: FontWeight.w800))
            : Icon(_iconFor(type), color: fg, size: large ? 30 : 22),
      ),
      const SizedBox(width: 10),
      Flexible(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(name, style: TextStyle(color: fg, fontSize: large ? 16 : 14, fontWeight: FontWeight.w600), maxLines: 2, overflow: TextOverflow.ellipsis),
          Text(fmtBytes(size), style: TextStyle(color: meta, fontSize: large ? 13 : 11.5)),
        ]),
      ),
    ]);
  }
}

/// Attachments of one message: uploading previews for a local message,
/// otherwise images (grid when several), videos, voice notes and files.
class MessageMedia extends StatelessWidget {
  const MessageMedia({super.key, required this.message, required this.fg, required this.meta, required this.accent, this.onRetry});
  final ChatMessage message;
  final Color fg;
  final Color meta;
  final Color accent;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final m = message;
    if (m.isLocal && m.uploads.isNotEmpty) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        for (final u in m.uploads) _UploadingTile(u: u, failed: m.sendState == SendState.failed, fg: fg, meta: meta, onRetry: onRetry),
      ]);
    }
    final images = m.attachments.where((a) => a.type == 'image' && a.url.isNotEmpty).toList();
    final rest = m.attachments.where((a) => !images.contains(a)).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      if (images.length == 1) _SingleImage(a: images.first, onTap: () => openImageViewer(context, images, 0)),
      if (images.length > 1) _ImageGrid(images: images),
      for (final a in rest)
        switch (a.type) {
          'audio' => Padding(padding: const EdgeInsets.only(bottom: 2), child: VoiceNotePlayer(attachment: a, fg: fg, meta: meta, accent: accent)),
          'video' => _VideoTile(a: a),
          _ => _FileTile(a: a, fg: fg, meta: meta),
        },
    ]);
  }
}

class _UploadingTile extends StatelessWidget {
  const _UploadingTile({required this.u, required this.failed, required this.fg, required this.meta, this.onRetry});
  final PendingUpload u;
  final bool failed;
  final Color fg;
  final Color meta;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final f = u.media;
    final done = u.result != null;
    final overlay = done
        ? null
        : failed
            ? IconButton.filled(
                onPressed: onRetry,
                style: IconButton.styleFrom(backgroundColor: Colors.black54),
                icon: const Icon(Icons.refresh_rounded, color: Colors.white),
                tooltip: 'Retry',
              )
            : Stack(alignment: Alignment.center, children: [
                Container(width: 46, height: 46, decoration: const BoxDecoration(color: Colors.black45, shape: BoxShape.circle)),
                SizedBox(
                  width: 38,
                  height: 38,
                  child: CircularProgressIndicator(value: u.progress <= 0 ? null : u.progress, strokeWidth: 3, color: Colors.white),
                ),
                Text('${(u.progress * 100).round()}%', style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700)),
              ]);

    if (f.type == 'image') {
      return Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(Rd.media),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 320, minWidth: 160),
            child: Stack(alignment: Alignment.center, children: [Image.memory(f.bytes, fit: BoxFit.cover), ?overlay]),
          ),
        ),
      );
    }
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Row(mainAxisSize: MainAxisSize.min, children: [
          Flexible(
            child: f.type == 'audio'
                ? Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.mic_rounded, color: fg, size: 22),
                    const SizedBox(width: 6),
                    Text('Voice message · ${fmtClock(Duration(seconds: f.durationSeconds ?? 0))}', style: TextStyle(color: fg, fontSize: 14, fontWeight: FontWeight.w600)),
                  ])
                : _FileGlyph(name: f.name, type: f.type, size: f.bytes.length, fg: fg, meta: meta),
          ),
          if (failed && !done) IconButton(onPressed: onRetry, icon: Icon(Icons.refresh_rounded, color: fg), tooltip: 'Retry'),
        ]),
        if (!done && !failed) ...[
          const SizedBox(height: 6),
          SizedBox(
            width: 200,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(value: u.progress <= 0 ? null : u.progress, minHeight: 4, color: fg, backgroundColor: fg.withValues(alpha: 0.15)),
            ),
          ),
        ],
      ]),
    );
  }
}

class _SingleImage extends StatelessWidget {
  const _SingleImage({required this.a, required this.onTap});
  final Attachment a;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ratio = (a.width != null && a.height != null && a.height! > 0) ? (a.width! / a.height!).clamp(0.6, 1.8) : 4 / 3;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: GestureDetector(
        onTap: onTap,
        child: Hero(
          tag: 'att-${a.id}',
          child: ClipRRect(
            borderRadius: BorderRadius.circular(Rd.media),
            child: AspectRatio(aspectRatio: ratio.toDouble(), child: _NetImage(a.url)),
          ),
        ),
      ),
    );
  }
}

class _ImageGrid extends StatelessWidget {
  const _ImageGrid({required this.images});
  final List<Attachment> images;

  @override
  Widget build(BuildContext context) {
    final shown = images.take(4).toList();
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: SizedBox(
        width: 250,
        child: GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          mainAxisSpacing: 3,
          crossAxisSpacing: 3,
          physics: const NeverScrollableScrollPhysics(),
          padding: EdgeInsets.zero,
          children: [
            for (var i = 0; i < shown.length; i++)
              GestureDetector(
                onTap: () => openImageViewer(context, images, i),
                child: Hero(
                  tag: 'att-${shown[i].id}',
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(Rd.media - 4),
                    child: Stack(fit: StackFit.expand, children: [
                      _NetImage(shown[i].url),
                      if (i == 3 && images.length > 4)
                        ColoredBox(
                          color: Colors.black54,
                          child: Center(child: Text('+${images.length - 4}', style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w700))),
                        ),
                    ]),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _NetImage extends StatelessWidget {
  const _NetImage(this.url);
  final String url;

  @override
  Widget build(BuildContext context) => Image.network(
        url,
        fit: BoxFit.cover,
        loadingBuilder: (_, child, p) => p == null ? child : const ColoredBox(color: Color(0x22000000), child: Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)))),
        errorBuilder: (_, e, _) {
          // Debug builds only: say why a chat photo did not load.
          if (kDebugMode) debugPrint('IMAGE ERROR $url -> $e');
          return const ColoredBox(color: Color(0x22000000), child: Center(child: Icon(Icons.broken_image_outlined, color: Colors.black38)));
        },
      );
}

class _VideoTile extends StatelessWidget {
  const _VideoTile({required this.a});
  final Attachment a;

  @override
  Widget build(BuildContext context) {
    final ratio = (a.width != null && a.height != null && a.height! > 0) ? (a.width! / a.height!).clamp(0.6, 1.8) : 16 / 9;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: GestureDetector(
        onTap: () => Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(builder: (_) => VideoViewer(attachment: a))),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(Rd.media),
          child: SizedBox(
            width: 250,
            child: AspectRatio(
              aspectRatio: ratio.toDouble(),
              child: DecoratedBox(
                decoration: const BoxDecoration(gradient: LinearGradient(colors: [Color(0xFF1F2937), Color(0xFF111827)], begin: Alignment.topLeft, end: Alignment.bottomRight)),
                child: Stack(children: [
                  const Center(child: CircleAvatar(radius: 26, backgroundColor: Colors.black45, child: Icon(Icons.play_arrow_rounded, color: Colors.white, size: 34))),
                  Positioned(
                    left: 8,
                    bottom: 6,
                    child: Row(children: [
                      const Icon(Icons.videocam_rounded, color: Colors.white70, size: 15),
                      const SizedBox(width: 4),
                      Text(
                        a.durationSeconds != null ? fmtClock(Duration(seconds: a.durationSeconds!)) : fmtBytes(a.size),
                        style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w600),
                      ),
                    ]),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FileTile extends StatelessWidget {
  const _FileTile({required this.a, required this.fg, required this.meta});
  final Attachment a;
  final Color fg;
  final Color meta;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: a.url.isEmpty ? null : () => openExternal(a.url),
      child: Container(
        margin: const EdgeInsets.only(bottom: 4),
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(10)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Flexible(child: _FileGlyph(name: a.name, type: a.type, size: a.size, fg: fg, meta: meta)),
          const SizedBox(width: 6),
          Icon(Icons.download_rounded, color: meta, size: 20),
        ]),
      ),
    );
  }
}

Future<void> openExternal(String url) => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);

void openImageViewer(BuildContext context, List<Attachment> images, int initial) {
  Navigator.of(context, rootNavigator: true).push(PageRouteBuilder(
    opaque: false,
    barrierColor: Colors.black,
    pageBuilder: (_, _, _) => ImageViewer(images: images, initial: initial),
    transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
  ));
}

/// Swipe between a message's photos; pinch or double-tap to zoom.
class ImageViewer extends StatefulWidget {
  const ImageViewer({super.key, required this.images, this.initial = 0});
  final List<Attachment> images;
  final int initial;

  @override
  State<ImageViewer> createState() => _ImageViewerState();
}

class _ImageViewerState extends State<ImageViewer> {
  late final _pages = PageController(initialPage: widget.initial);
  late int _at = widget.initial;
  final _zoom = <int, TransformationController>{};
  bool _zoomed = false;
  bool _chrome = true;
  TapDownDetails? _doubleTap;

  TransformationController _tc(int i) => _zoom.putIfAbsent(i, () {
        final t = TransformationController();
        t.addListener(() {
          final z = t.value.getMaxScaleOnAxis() > 1.01;
          if (z != _zoomed && i == _at) setState(() => _zoomed = z);
        });
        return t;
      });

  void _toggleZoom(int i) {
    final t = _tc(i);
    if (t.value.getMaxScaleOnAxis() > 1.01) {
      t.value = Matrix4.identity();
      return;
    }
    final p = _doubleTap?.localPosition ?? Offset.zero;
    const s = 2.5;
    t.value = Matrix4.identity()
      ..translateByDouble(-p.dx * (s - 1), -p.dy * (s - 1), 0, 1)
      ..scaleByDouble(s, s, 1, 1);
  }

  @override
  void dispose() {
    _pages.dispose();
    for (final t in _zoom.values) {
      t.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.images[_at];
    return Scaffold(
      backgroundColor: Colors.black,
      extendBodyBehindAppBar: true,
      appBar: _chrome
          ? AppBar(
              backgroundColor: Colors.black54,
              foregroundColor: Colors.white,
              title: Text(widget.images.length > 1 ? '${_at + 1} of ${widget.images.length}' : a.name, style: const TextStyle(fontSize: 15)),
              actions: [IconButton(tooltip: 'Open original', icon: const Icon(Icons.open_in_new_rounded), onPressed: () => openExternal(a.url))],
            )
          : null,
      body: PageView.builder(
        controller: _pages,
        // Panning a zoomed photo must not flip to the next one.
        physics: _zoomed ? const NeverScrollableScrollPhysics() : const PageScrollPhysics(),
        itemCount: widget.images.length,
        onPageChanged: (i) => setState(() {
          _at = i;
          _zoomed = false;
          _zoom[i]?.value = Matrix4.identity();
        }),
        itemBuilder: (_, i) => GestureDetector(
          onTap: () => setState(() => _chrome = !_chrome),
          onDoubleTapDown: (d) => _doubleTap = d,
          onDoubleTap: () => _toggleZoom(i),
          child: InteractiveViewer(
            transformationController: _tc(i),
            minScale: 1,
            maxScale: 5,
            child: Center(
              child: Hero(
                tag: 'att-${widget.images[i].id}',
                child: Image.network(
                  widget.images[i].url,
                  fit: BoxFit.contain,
                  loadingBuilder: (_, child, p) => p == null ? child : const Center(child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2)),
                  errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined, color: Colors.white54, size: 48),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class VideoViewer extends StatefulWidget {
  const VideoViewer({super.key, required this.attachment});
  final Attachment attachment;

  @override
  State<VideoViewer> createState() => _VideoViewerState();
}

class _VideoViewerState extends State<VideoViewer> {
  late final VideoPlayerController _v = VideoPlayerController.networkUrl(Uri.parse(widget.attachment.url));
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _v.addListener(() => mounted ? setState(() {}) : null);
    _v.initialize().then((_) => _v.play()).catchError((_) {
      if (mounted) setState(() => _failed = true);
    });
  }

  @override
  void dispose() {
    _v.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ready = _v.value.isInitialized;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(widget.attachment.name, style: const TextStyle(fontSize: 15)),
        actions: [IconButton(tooltip: 'Open original', icon: const Icon(Icons.open_in_new_rounded), onPressed: () => openExternal(widget.attachment.url))],
      ),
      body: Center(
        child: _failed
            ? const Text('Could not play this video', style: TextStyle(color: Colors.white70))
            : !ready
                ? const CircularProgressIndicator(color: Colors.white, strokeWidth: 2)
                : GestureDetector(
                    onTap: () => _v.value.isPlaying ? _v.pause() : _v.play(),
                    child: AspectRatio(
                      aspectRatio: _v.value.aspectRatio,
                      child: Stack(alignment: Alignment.center, children: [
                        VideoPlayer(_v),
                        if (!_v.value.isPlaying)
                          const CircleAvatar(radius: 30, backgroundColor: Colors.black45, child: Icon(Icons.play_arrow_rounded, color: Colors.white, size: 40)),
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: Column(mainAxisSize: MainAxisSize.min, children: [
                            VideoProgressIndicator(_v, allowScrubbing: true, padding: const EdgeInsets.symmetric(vertical: 8)),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
                              child: Row(children: [
                                Text(fmtClock(_v.value.position), style: const TextStyle(color: Colors.white, fontSize: 12)),
                                const Spacer(),
                                Text(fmtClock(_v.value.duration), style: const TextStyle(color: Colors.white70, fontSize: 12)),
                              ]),
                            ),
                          ]),
                        ),
                      ]),
                    ),
                  ),
      ),
    );
  }
}
