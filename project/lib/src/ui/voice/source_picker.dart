import 'dart:async';
import 'dart:typed_data' show Uint8List;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;

import '../../core/i18n.dart';
import '../../theme/tokens.dart';

/// Themed replacement for livekit's stock ScreenSelectDialog, which is
/// hardcoded white Material and hides windows behind a barely visible tab.
/// Shows screens and windows together in one scrollable view, both fetched
/// up front so windows are actually discoverable.
class SourcePickerDialog extends StatefulWidget {
  const SourcePickerDialog({super.key});

  /// Shows the picker and returns the chosen capture source, or null when
  /// cancelled. Pass `source.id` to ScreenShareCaptureOptions.sourceId.
  static Future<rtc.DesktopCapturerSource?> show(BuildContext context) {
    return showDialog<rtc.DesktopCapturerSource>(
      context: context,
      builder: (_) => const SourcePickerDialog(),
    );
  }

  @override
  State<SourcePickerDialog> createState() => _SourcePickerDialogState();
}

class _SourcePickerDialogState extends State<SourcePickerDialog> {
  final Map<String, rtc.DesktopCapturerSource> _sources = {};
  final List<StreamSubscription<rtc.DesktopCapturerSource>> _subscriptions = [];
  rtc.DesktopCapturerSource? _selected;
  Timer? _refreshTimer;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _subscriptions.add(
      rtc.desktopCapturer.onAdded.stream.listen((source) {
        if (!mounted) return;
        setState(() => _sources[source.id] = source);
      }),
    );
    _subscriptions.add(
      rtc.desktopCapturer.onRemoved.stream.listen((source) {
        if (!mounted) return;
        setState(() {
          _sources.remove(source.id);
          if (_selected?.id == source.id) _selected = null;
        });
      }),
    );
    _subscriptions.add(
      rtc.desktopCapturer.onThumbnailChanged.stream.listen((source) {
        if (!mounted) return;
        setState(() {});
      }),
    );
    unawaited(_loadSources());
  }

  Future<void> _loadSources() async {
    try {
      final sources = await rtc.desktopCapturer.getSources(
        types: [rtc.SourceType.Screen, rtc.SourceType.Window],
      );
      if (!mounted) return;
      setState(() {
        _sources
          ..clear()
          ..addEntries(sources.map((s) => MapEntry(s.id, s)));
        _loading = false;
      });
      _refreshTimer?.cancel();
      _refreshTimer = Timer.periodic(const Duration(seconds: 3), (_) {
        unawaited(
          rtc.desktopCapturer.updateSources(
            types: [rtc.SourceType.Screen, rtc.SourceType.Window],
          ),
        );
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    for (final sub in _subscriptions) {
      unawaited(sub.cancel());
    }
    super.dispose();
  }

  void _confirm(rtc.DesktopCapturerSource source) {
    Navigator.pop(context, source);
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final screens = _sources.values
        .where((s) => s.type == rtc.SourceType.Screen)
        .toList();
    final windows = _sources.values
        .where((s) => s.type == rtc.SourceType.Window)
        .toList();

    Widget section(String title, List<rtc.DesktopCapturerSource> items) {
      if (items.isEmpty) return const SizedBox.shrink();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: Gap.sm),
            child: Text(
              title,
              style: TextStyle(
                color: cs.outline,
                fontSize: 12,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.5,
              ),
            ),
          ),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 200,
              mainAxisSpacing: Gap.md,
              crossAxisSpacing: Gap.md,
              childAspectRatio: 1.35,
            ),
            itemCount: items.length,
            itemBuilder: (context, i) => _SourceCard(
              source: items[i],
              selected: _selected?.id == items[i].id,
              onTap: () => setState(() => _selected = items[i]),
              onDoubleTap: () => _confirm(items[i]),
            ),
          ),
          const SizedBox(height: Gap.lg),
        ],
      );
    }

    return AlertDialog(
      backgroundColor: cs.surfaceContainer,
      title: Text(tr('Choose what to share')),
      contentPadding: const EdgeInsets.fromLTRB(
        Gap.xxl,
        Gap.lg,
        Gap.xxl,
        Gap.sm,
      ),
      content: SizedBox(
        width: 640,
        height: 480,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : screens.isEmpty && windows.isEmpty
            ? Center(child: Text(tr('No shareable screens or windows found.')))
            : SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    section(tr('Screens'), screens),
                    section(tr('Windows'), windows),
                  ],
                ),
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Cancel')),
        ),
        FilledButton(
          onPressed: _selected == null ? null : () => _confirm(_selected!),
          child: Text(tr('Share')),
        ),
      ],
    );
  }
}

class _SourceCard extends StatefulWidget {
  const _SourceCard({
    required this.source,
    required this.selected,
    required this.onTap,
    required this.onDoubleTap,
  });
  final rtc.DesktopCapturerSource source;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onDoubleTap;

  @override
  State<_SourceCard> createState() => _SourceCardState();
}

class _SourceCardState extends State<_SourceCard> {
  final List<StreamSubscription> _subscriptions = [];
  Uint8List? _thumbnail;
  String _name = '';

  @override
  void initState() {
    super.initState();
    _syncFromSource();
    _subscriptions.add(
      widget.source.onThumbnailChanged.stream.listen((thumbnail) {
        if (!mounted) return;
        setState(() => _thumbnail = thumbnail);
      }),
    );
    _subscriptions.add(
      widget.source.onNameChanged.stream.listen((name) {
        if (!mounted) return;
        setState(() => _name = name);
      }),
    );
  }

  @override
  void didUpdateWidget(_SourceCard old) {
    super.didUpdateWidget(old);
    if (old.source.id != widget.source.id) _syncFromSource();
  }

  void _syncFromSource() {
    _name = widget.source.name;
    _thumbnail = widget.source.thumbnail?.isNotEmpty == true
        ? widget.source.thumbnail
        : null;
  }

  @override
  void dispose() {
    for (final sub in _subscriptions) {
      unawaited(sub.cancel());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    return InkWell(
      borderRadius: br(Radii.md),
      onTap: widget.onTap,
      onDoubleTap: widget.onDoubleTap,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: br(Radii.md),
          border: Border.all(
            color: widget.selected ? cs.primary : cs.outlineVariant,
            width: widget.selected ? 2.5 : 1,
          ),
          color: cs.surfaceContainerHigh,
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: _thumbnail != null
                  ? Image.memory(
                      _thumbnail!,
                      gaplessPlayback: true,
                      fit: BoxFit.cover,
                      alignment: Alignment.center,
                    )
                  : Center(
                      child: Icon(
                        widget.source.type == rtc.SourceType.Screen
                            ? Icons.monitor
                            : Icons.window,
                        color: cs.outline,
                      ),
                    ),
            ),
            Container(
              color: cs.surfaceContainerHighest,
              padding: const EdgeInsets.symmetric(
                horizontal: Gap.sm,
                vertical: Gap.xs,
              ),
              child: Text(
                _name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: cs.onSurface,
                  fontWeight: widget.selected
                      ? FontWeight.bold
                      : FontWeight.normal,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
