import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/i18n.dart';
import '../../theme/tokens.dart';
import '../../core/updater.dart';

/// Settings-panel lifecycle UI for the desktop self-updater: manual check
/// button, download progress, and the restart-to-apply action. Hidden on
/// platforms the updater does not support (web, mobile).
class UpdateCard extends StatelessWidget {
  const UpdateCard({super.key});

  @override
  Widget build(BuildContext context) {
    if (!updaterSupported) return const SizedBox.shrink();
    final updater = context.watch<DesktopUpdater?>();
    if (updater == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: switch (updater.status) {
        UpdateStatus.checking => _row(
            context,
            icon: Icons.sync,
            text: tr('Checking for updates...'),
          ),
        UpdateStatus.upToDate => _row(
            context,
            icon: Icons.check_circle_outline,
            text: tr('DawnChat is up to date'),
            trailing: TextButton(
              onPressed: updater.check,
              child: Text(tr('Check again')),
            ),
          ),
        UpdateStatus.available => _row(
            context,
            icon: Icons.system_update_alt,
            text: tr('Update available: ') + (updater.update?.tag ?? ''),
            trailing: FilledButton.tonal(
              onPressed: updater.download,
              child: Text(tr('Download')),
            ),
          ),
        UpdateStatus.downloading => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _row(
                context,
                icon: Icons.downloading,
                text: tr('Downloading update...'),
              ),
              const SizedBox(height: 6),
              LinearProgressIndicator(
                value: updater.downloadProgress > 0 ? updater.downloadProgress : null,
                borderRadius: BorderRadius.circular(4),
              ),
            ],
          ),
        UpdateStatus.readyToApply => _row(
            context,
            icon: Icons.restart_alt,
            text: tr('Update ready to install'),
            trailing: FilledButton(
              onPressed: updater.applyAndRestart,
              child: Text(tr('Restart & update')),
            ),
          ),
        UpdateStatus.applying => _row(
            context,
            icon: Icons.restart_alt,
            text: tr('Restarting to apply update...'),
          ),
        UpdateStatus.error => Tooltip(
            message: updater.errorMessage ?? '',
            child: _row(
              context,
              icon: Icons.error_outline,
              text: tr('Update failed'),
              trailing: TextButton(
                onPressed: updater.check,
                child: Text(tr('Retry')),
              ),
            ),
          ),
        UpdateStatus.idle => _row(
            context,
            icon: Icons.system_update_alt,
            text: tr('Check for updates'),
            trailing: TextButton(
              onPressed: updater.check,
              child: Text(tr('Check')),
            ),
          ),
      },
    );
  }

  Widget _row(
    BuildContext context, {
    required IconData icon,
    required String text,
    Widget? trailing,
  }) {
    final cs = context.cs;
    return Row(
      children: [
        Icon(icon, size: 16, color: cs.onSurfaceVariant),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        ?trailing,
      ],
    );
  }
}
