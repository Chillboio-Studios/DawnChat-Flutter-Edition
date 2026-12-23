import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../api/client_store.dart';
import '../../core/i18n.dart';
import '../../theme/tokens.dart';
import '../widgets.dart';

/// Persistent banner shown while the active session is an admin impersonation.
/// Unlike the view-as-role preview this is a REAL session acting as another
/// user, so the banner is deliberately louder and the exit path revokes the
/// impersonated token rather than just flipping a local flag.
class ImpersonationBanner extends StatelessWidget {
  const ImpersonationBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ClientStore>();
    if (!store.isImpersonating) return const SizedBox.shrink();
    final cs = context.cs;
    final me = store.me;
    final name = me?['display_name'] as String? ?? me?['username'] as String? ?? '';
    return Container(
      width: double.infinity,
      color: cs.errorContainer,
      padding: const EdgeInsets.symmetric(horizontal: Gap.md, vertical: 6),
      child: Row(
        children: [
          Icon(Icons.warning_amber_rounded, size: 18, color: cs.onErrorContainer),
          const SizedBox(width: Gap.sm),
          Expanded(
            child: Text(
              tr('Impersonating {name} — actions are performed as them.', {
                'name': name,
              }),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: cs.onErrorContainer,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          TextButton(
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              foregroundColor: cs.onErrorContainer,
            ),
            onPressed: () async {
              try {
                await store.endImpersonation();
              } catch (e) {
                if (context.mounted) showSnack(context, errorText(e));
              }
            },
            child: Text(tr('Return to your account')),
          ),
        ],
      ),
    );
  }
}
