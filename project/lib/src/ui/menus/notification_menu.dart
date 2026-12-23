import 'package:material_ui/material_ui.dart';

import '../../api/client_store.dart';
import '../../api/notification_settings.dart';
import '../messaging/time_utils.dart';
import 'context_menu.dart';
import '../../core/i18n.dart';

Widget _radio(bool on, BuildContext context) => Icon(
  on ? Icons.radio_button_checked : Icons.radio_button_unchecked,
  size: 20,
  color: Theme.of(context).colorScheme.onSurface,
);

String _levelLabel(String level) => switch (level) {
  NotificationSetting.allMessages => 'All Messages',
  NotificationSetting.mentions => 'Mentions Only',
  _ => 'None',
};

/// Mute + notification level entries shared by channel / server / DM menus (`NotificationContextMenu`).
/// [kind] is "channel" or "server".
List<MenuItem> notificationMenu(
  BuildContext context,
  ClientStore store,
  String kind,
  String id,
) {
  final s = store.settings;
  final muted = store.isNotificationMuted(kind, id);
  final until = store.notificationMuteUntil(kind, id);
  final own = store.notificationPreferenceFor(kind, id);
  final isChannelInServer =
      kind == 'channel' && store.channels[id]?['server'] != null;
  // Upstream labels the inherit option with the computed fallback: the server
  // override (or Mentions) for server channels, All Messages for serverless
  // DM/group channels, and Mentions for the server menu itself.
  final defaultLevel = isChannelInServer
      ? (store.notificationPreferenceFor(
              'server',
              store.channels[id]!['server'] as String,
            ) ??
            NotificationSetting.mentions)
      : kind == 'channel'
      ? NotificationSetting.allMessages
      : NotificationSetting.mentions;
  final noun = kind == 'server' ? 'Server' : 'Channel';

  void mute(int? minutes) {
    if (minutes == null) {
      store.setNotificationPreference(kind, id, NotificationSetting.none);
    } else {
      store.setNotificationMuteUntil(
        kind,
        id,
        DateTime.now().add(Duration(minutes: minutes)),
      );
    }
  }

  void level(String? v) {
    // The backend has no delete-override operation — rows always carry an
    // explicit preference — so the inherit option snapshots the computed
    // default rather than writing Mentions blindly (which silently demoted
    // DM/group channels from their All Messages default).
    store.setNotificationPreference(kind, id, v ?? defaultLevel);
  }

  return [
    if (muted)
      MenuItem.button(
        'Unmute $noun',
        icon: Icons.do_not_disturb_off_outlined,
        capitalise: false,
        sublabel: until != null
            ? 'Muted until ${formatDateTime(s, until)}'
            : null,
        onTap: () {
          // "Until I turn it back on" stores the None preference rather than
          // a timed mute, so unmuting must restore the preference too —
          // clearing only the timed mute would leave the target silenced
          // forever with no visible way back.
          if (own == NotificationSetting.none) {
            store.updateNotificationSettings(
              kind,
              id,
              preference: defaultLevel,
              mutedUntil: '',
            );
          } else {
            store.clearNotificationMute(kind, id);
          }
        },
      )
    else
      MenuItem.sub(
        'Mute $noun',
        icon: Icons.do_not_disturb_on_outlined,
        onTap: () => mute(null),
        children: [
          for (final (minutes, label) in <(int?, String)>[
            (15, 'For 15 minutes'),
            (60, 'For 1 hour'),
            (180, 'For 3 hours'),
            (480, 'For 8 hours'),
            (1440, 'For 24 hours'),
            (null, 'Until I turn it back on'),
          ])
            MenuItem.button(
              label,
              capitalise: false,
              onTap: () => mute(minutes),
            ),
        ],
      ),
    MenuItem.sub(
      tr('Notifications'),
      icon: Icons.notifications_outlined,
      children: [
        MenuItem.button(
          kind == 'server' || !isChannelInServer ? 'Default' : 'Server Default',
          sublabel: _levelLabel(defaultLevel),
          trailing: Builder(builder: (c) => _radio(own == null, c)),
          onTap: () => level(null),
        ),
        MenuItem.button(
          tr('All Messages'),
          icon: Icons.notifications_active_outlined,
          trailing: Builder(
            builder: (c) => _radio(own == NotificationSetting.allMessages, c),
          ),
          onTap: () => level(NotificationSetting.allMessages),
        ),
        MenuItem.button(
          tr('Mentions Only'),
          icon: Icons.alternate_email,
          trailing: Builder(
            builder: (c) => _radio(own == NotificationSetting.mentions, c),
          ),
          onTap: () => level(NotificationSetting.mentions),
        ),
        MenuItem.button(
          tr('None'),
          icon: Icons.notifications_off_outlined,
          trailing: Builder(
            builder: (c) => _radio(own == NotificationSetting.none, c),
          ),
          onTap: () => level(NotificationSetting.none),
        ),
      ],
    ),
  ];
}
