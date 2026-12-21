import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../api/client_store.dart';
import '../../state/settings_store.dart';
import '../../theme/app_theme.dart';
import 'profile.dart';

/// Wraps a desktop avatar/username with a delayed hover preview of the user
/// card. Normal tap behaviour is left to [child]; touching or clicking the
/// trigger dismisses the preview immediately so the existing click-open card
/// can take over.
class HoverUserCard extends StatefulWidget {
  const HoverUserCard({
    super.key,
    required this.userId,
    this.serverId,
    required this.child,
  });

  final String? userId;
  final String? serverId;
  final Widget child;

  @override
  State<HoverUserCard> createState() => _HoverUserCardState();
}

class _HoverUserCardState extends State<HoverUserCard> {
  static const _showDelay = Duration(milliseconds: 350);
  static const _hideDelay = Duration(milliseconds: 140);

  Timer? _showTimer;
  Timer? _hideTimer;
  OverlayEntry? _entry;
  bool _hoveringTrigger = false;
  bool _hoveringCard = false;

  void _cancelShow() {
    _showTimer?.cancel();
    _showTimer = null;
  }

  void _cancelHide() {
    _hideTimer?.cancel();
    _hideTimer = null;
  }

  void _scheduleShow() {
    if (_entry != null || _showTimer != null) return;
    _showTimer = Timer(_showDelay, _show);
  }

  void _scheduleHide() {
    _cancelHide();
    _hideTimer = Timer(_hideDelay, () {
      if (!_hoveringTrigger && !_hoveringCard) _close();
    });
  }

  void _triggerEnter(_) {
    _hoveringTrigger = true;
    _cancelHide();
    _scheduleShow();
  }

  void _triggerExit(_) {
    _hoveringTrigger = false;
    _cancelShow();
    _scheduleHide();
  }

  void _cardEnter(_) {
    _hoveringCard = true;
    _cancelHide();
  }

  void _cardExit(_) {
    _hoveringCard = false;
    _scheduleHide();
  }

  void _show() {
    _showTimer = null;
    if (!mounted || _entry != null) return;
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    final target = context.findRenderObject();
    final overlayBox = overlay?.context.findRenderObject();
    if (overlay == null ||
        target is! RenderBox ||
        overlayBox is! RenderBox ||
        !target.hasSize) {
      return;
    }

    final topLeft = target.localToGlobal(Offset.zero, ancestor: overlayBox);
    final anchor = topLeft & target.size;
    final store = context.read<ClientStore>();
    final settings = context.read<SettingsStore>();
    final parent = context;

    _entry = OverlayEntry(
      builder: (_) => MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: store),
          ChangeNotifierProvider.value(value: settings),
        ],
        child: _HoverCardOverlay(
          userId: widget.userId!,
          serverId: widget.serverId,
          anchor: anchor,
          parent: parent,
          onEnter: _cardEnter,
          onExit: _cardExit,
          onClose: _close,
        ),
      ),
    );
    overlay.insert(_entry!);
  }

  void _close() {
    _cancelShow();
    _cancelHide();
    _hoveringCard = false;
    final entry = _entry;
    _entry = null;
    entry?.remove();
  }

  @override
  void dispose() {
    _close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.userId;
    if (id == null ||
        id.isEmpty ||
        screenClassOf(MediaQuery.sizeOf(context)) == ScreenClass.phone) {
      return widget.child;
    }
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _close(),
      child: MouseRegion(
        onEnter: _triggerEnter,
        onExit: _triggerExit,
        child: widget.child,
      ),
    );
  }
}

class _HoverCardOverlay extends StatefulWidget {
  const _HoverCardOverlay({
    required this.userId,
    required this.serverId,
    required this.anchor,
    required this.parent,
    required this.onEnter,
    required this.onExit,
    required this.onClose,
  });

  final String userId;
  final String? serverId;
  final Rect anchor;
  final BuildContext parent;
  final PointerEnterEventListener onEnter;
  final PointerExitEventListener onExit;
  final VoidCallback onClose;

  @override
  State<_HoverCardOverlay> createState() => _HoverCardOverlayState();
}

class _HoverCardOverlayState extends State<_HoverCardOverlay> {
  late final ProfileData data = ProfileData(
    context.read<ClientStore>(),
    widget.userId,
  );

  @override
  void dispose() {
    data.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    const width = 340.0;
    const nominalHeight = 400.0;
    var left = widget.anchor.right + 5;
    if (left + width > size.width - 8) left = widget.anchor.left - width - 5;
    left = left.clamp(8, size.width - width - 8).toDouble();
    final top = widget.anchor.top
        .clamp(8, size.height - nominalHeight - 8)
        .toDouble();

    return Positioned(
      left: left,
      top: top,
      width: width,
      child: MouseRegion(
        onEnter: widget.onEnter,
        onExit: widget.onExit,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: size.height - top - 8 > nominalHeight
                ? nominalHeight
                : size.height - top - 8,
          ),
          child: ListenableBuilder(
            listenable: data,
            builder: (c, _) {
              void openFull() {
                widget.onClose();
                if (widget.parent.mounted) {
                  showUserProfile(
                    widget.parent,
                    widget.userId,
                    serverId: widget.serverId,
                  );
                }
              }

              return UserCardView(
                data: data,
                serverId: widget.serverId,
                onClose: widget.onClose,
                onOpenFull: openFull,
              );
            },
          ),
        ),
      ),
    );
  }
}
