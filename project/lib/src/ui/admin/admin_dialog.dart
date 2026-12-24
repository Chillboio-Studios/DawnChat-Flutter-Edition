import 'package:material_ui/material_ui.dart';

import '../../core/i18n.dart';
import '../../theme/tokens.dart';
import '../net_image.dart';

/// Admin dialog design language copied from the Python temp admin panel
/// (Examples/Admin/DawnChat-Temp-Admin-Python): a bordered, sharp-cornered
/// dialog with an avatar header carrying status tags, an underline tab bar,
/// mono uppercase eyebrow labels, bordered ink panels for grouped controls,
/// and a red-tinted danger zone. Base surfaces follow the app theme; the
/// semantic tag accents reuse the Python palette verbatim.

typedef AdminTagColorSet = ({Color border, Color bg, Color fg});

AdminTagColorSet _tagSet(int border, int bg, int fg) =>
    (border: Color(border), bg: Color(bg), fg: Color(fg));

/// Small mono status chip — the Python panel's `.tag` with its variants.
class AdminTag extends StatelessWidget {
  const AdminTag(this.label, this.colors, {super.key});

  factory AdminTag.danger(String label, {Key? key}) =>
      AdminTag(label, _tagSet(0xFF713A32, 0xFF4A2520, 0xFFFFB5A9), key: key);
  factory AdminTag.good(String label, {Key? key}) =>
      AdminTag(label, _tagSet(0xFF345446, 0xFF1C3529, 0xFFA9EAC4), key: key);
  factory AdminTag.admin(String label, {Key? key}) =>
      AdminTag(label, _tagSet(0xFF63552C, 0xFF352F1B, 0xFFF2D88D), key: key);
  factory AdminTag.badge(String label, {Key? key}) =>
      AdminTag(label, _tagSet(0xFF415557, 0xFF1E3032, 0xFFA9DED9), key: key);
  factory AdminTag.official(String label, {Key? key}) =>
      AdminTag(label, _tagSet(0xFF695735, 0xFF544322, 0xFFFFDF91), key: key);
  factory AdminTag.verified(String label, {Key? key}) =>
      AdminTag(label, _tagSet(0xFF31645F, 0xFF1E514B, 0xFFA1EBE0), key: key);
  factory AdminTag.neutral(String label, {Key? key}) =>
      AdminTag(label, _tagSet(0xFF4A4F57, 0xFF2B2F36, 0xFFB9C0CC), key: key);

  final String label;
  final AdminTagColorSet colors;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: colors.bg,
        border: Border.all(color: colors.border),
        borderRadius: BorderRadius.circular(2),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: colors.fg,
          fontSize: 9,
          fontFamily: 'monospace',
          height: 1.4,
        ),
      ),
    );
  }
}

/// Mono uppercase micro-label — the Python panel's `.eyebrow` / `.field-label`.
class AdminEyebrow extends StatelessWidget {
  const AdminEyebrow(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text.toUpperCase(),
      style: TextStyle(
        color: context.cs.onSurfaceVariant.withValues(alpha: .7),
        fontSize: 10,
        fontFamily: 'monospace',
        fontWeight: FontWeight.w500,
        height: 1.4,
      ),
    );
  }
}

/// Bordered ink panel grouping a control section — `.ownership-panel` /
/// `.server-edit-flags` / `.strike-row`.
class AdminPanel extends StatelessWidget {
  const AdminPanel({super.key, required this.child, this.padding});
  final Widget child;
  final EdgeInsets? padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: padding ?? const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: context.cs.surfaceContainerLowest,
        border: Border.all(
          color: context.cs.outlineVariant.withValues(alpha: .6),
        ),
        borderRadius: BorderRadius.circular(2),
      ),
      child: child,
    );
  }
}

/// Red-tinted destructive-action panel — the Python `.danger-zone`.
class AdminDangerZone extends StatelessWidget {
  const AdminDangerZone({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF241C1A),
        border: Border.all(color: const Color(0xFF68413B)),
        borderRadius: BorderRadius.circular(2),
      ),
      child: child,
    );
  }
}

/// Sharp, dense input decoration in the panel's `.field-input` style.
InputDecoration adminInputDecoration(String label, {String? hint}) {
  return InputDecoration(
    labelText: label,
    hintText: hint,
    isDense: true,
    labelStyle: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(2)),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(2),
      borderSide: const BorderSide(color: Color(0xFF465044), width: 1),
    ),
  );
}

enum AdminActionKind { primary, secondary, danger, success, indigo }

/// Small sharp action button — the panel's `.card-action` family.
class AdminActionButton extends StatelessWidget {
  const AdminActionButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.kind = AdminActionKind.secondary,
    this.busy = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final AdminActionKind kind;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final (bg, fg, border) = switch (kind) {
      AdminActionKind.primary => (
        const Color(0xFFD1F36A),
        const Color(0xFF17200E),
        const Color(0xFFD1F36A),
      ),
      AdminActionKind.danger => (
        const Color(0xFF2B1B19),
        const Color(0xFFF59D8E),
        const Color(0xFF57332E),
      ),
      AdminActionKind.success => (
        const Color(0xFF1B3026),
        const Color(0xFFA9EAC4),
        const Color(0xFF345446),
      ),
      AdminActionKind.indigo => (
        const Color(0xFF202833),
        const Color(0xFFC0C9D8),
        const Color(0xFF39434F),
      ),
      AdminActionKind.secondary => (
        cs.surfaceContainerHighest,
        cs.onSurface,
        cs.outlineVariant,
      ),
    };
    return SizedBox(
      height: 34,
      child: TextButton(
        onPressed: busy ? null : onPressed,
        style: TextButton.styleFrom(
          backgroundColor: bg,
          foregroundColor: fg,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(2),
            side: BorderSide(color: border),
          ),
        ),
        child: Text(
          busy ? '$label…' : label,
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }
}

/// Centered fixed dialog shell — `.edit-dialog-content`: sharp corners, 1px
/// border, 760px cap, 84vh max with internal scrolling.
class AdminDialogShell extends StatelessWidget {
  const AdminDialogShell({
    super.key,
    required this.header,
    required this.child,
    this.tabs,
    this.maxWidth = 760,
  });

  final Widget header;
  final Widget child;
  final Widget? tabs;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    return Dialog(
      backgroundColor: cs.surfaceContainerHigh,
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(3),
        side: BorderSide(color: cs.outlineVariant.withValues(alpha: .8)),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: maxWidth,
          maxHeight: MediaQuery.sizeOf(context).height * 0.84,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 18, 16, 0),
              child: header,
            ),
            if (tabs != null) ...[
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: tabs!,
              ),
            ],
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(22, 15, 22, 22),
                child: child,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Dialog heading row — avatar, title + tags, mono meta line, close button —
/// the Python `.dialog-heading` with its bottom rule.
class AdminDialogHeader extends StatelessWidget {
  const AdminDialogHeader({
    super.key,
    required this.title,
    required this.meta,
    this.tags = const [],
    this.avatar,
    this.onClose,
  });

  final String title;
  final String? meta;
  final List<Widget> tags;
  final Widget? avatar;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    return Container(
      padding: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: cs.outlineVariant.withValues(alpha: .6)),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (avatar != null) ...[avatar!, const SizedBox(width: 13)],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        color: cs.onSurface,
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    ...tags,
                  ],
                ),
                if (meta != null) ...[
                  const SizedBox(height: 3),
                  Text(
                    meta!,
                    style: TextStyle(
                      color: cs.onSurfaceVariant,
                      fontSize: 11,
                      fontFamily: 'monospace',
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ],
            ),
          ),
          AdminActionButton(
            label: 'Close',
            onPressed: onClose ?? () => Navigator.of(context).pop(),
          ),
        ],
      ),
    );
  }
}

/// Circular 50px dialog avatar with initials fallback — `.dialog-user-avatar`.
class AdminAvatar extends StatelessWidget {
  const AdminAvatar({
    super.key,
    this.url,
    required this.initials,
    this.size = 50,
  });

  final String? url;
  final String initials;
  final double size;

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final shape = BoxDecoration(
      shape: BoxShape.circle,
      border: Border.all(color: cs.outlineVariant.withValues(alpha: .7)),
      color: cs.surfaceContainerHighest,
    );
    final fallback = Container(
      width: size,
      height: size,
      decoration: shape,
      alignment: Alignment.center,
      child: Text(
        initials.length <= 2
            ? initials.toUpperCase()
            : initials.substring(0, 2).toUpperCase(),
        style: TextStyle(
          color: cs.onSurface,
          fontSize: size * .28,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
    final u = url;
    if (u == null || u.isEmpty) return fallback;
    return Container(
      width: size,
      height: size,
      decoration: shape,
      clipBehavior: Clip.antiAlias,
      child: NetImage(u, width: size, height: size, fit: BoxFit.cover),
    );
  }
}

/// Underline tab bar — `.dialog-tabs` / `.dialog-tab`: transparent buttons,
/// active tab carries the accent underline and accent text.
class AdminTabs extends StatelessWidget {
  const AdminTabs({
    super.key,
    required this.tabs,
    required this.active,
    required this.onSelect,
  });

  final List<String> tabs;
  final String active;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    const accent = Color(0xFFD1F36A);
    return Container(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: cs.outlineVariant.withValues(alpha: .6)),
        ),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final tab in tabs)
              InkWell(
                onTap: () => onSelect(tab),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  height: 34,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        width: 2,
                        color: tab == active
                            ? accent
                            : const Color(0x00000000),
                      ),
                    ),
                  ),
                  child: Text(
                    tab,
                    style: TextStyle(
                      fontSize: 11,
                      color: tab == active ? accent : cs.onSurfaceVariant,
                      fontWeight: tab == active
                          ? FontWeight.w700
                          : FontWeight.w500,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Small confirm dialog matching the Python panel's `_confirmation_dialog`:
/// title, muted description, secondary Cancel + danger Confirm. Returns true
/// when confirmed.
Future<bool> adminConfirm(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'Confirm',
  bool destructive = true,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (c) => Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                message,
                style: TextStyle(
                  fontSize: 13,
                  color: Theme.of(c).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 18),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  AdminActionButton(
                    label: tr('Cancel'),
                    onPressed: () => Navigator.of(c).pop(false),
                  ),
                  const SizedBox(width: 8),
                  AdminActionButton(
                    label: confirmLabel,
                    kind: destructive
                        ? AdminActionKind.danger
                        : AdminActionKind.primary,
                    onPressed: () => Navigator.of(c).pop(true),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
  return result ?? false;
}
