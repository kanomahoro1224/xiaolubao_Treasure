import 'package:flutter/material.dart';

import '../kano/presentation/kano_notifications.dart';
import '../kano/presentation/kano_palette.dart';
import 'settings_controller.dart';
import 'settings_strings.dart';

String _label(Object? code) => switch (code) {
      null || '' => '—',
      'unavailable' => SettingsStrings.t('push_unreachable'),
      _ => SettingsStrings.t('push_$code'),
    };

String pushStateLabel(Map<String, dynamic> status) {
  if (status['unsubscribing'] == true) return _label('unsubscribing');
  if (status['enabled'] != true) return _label('off');
  if (status['contentChannel'] == false) return _label('permission');
  if (status['pending'] == true && status['pushState'] != 'retry') {
    return _label('starting');
  }
  return _label(status['pushState']);
}

String _time(Object? millis) {
  if (millis is! int || millis <= 0) return '—';
  return DateTime.fromMillisecondsSinceEpoch(millis)
      .toString()
      .split('.')
      .first;
}

Future<void> showPushGuide(BuildContext context) async {
  final settings = SettingsController.instance;
  settings.applyPushStatus(await KanoNotifications.status());
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (context) {
      final palette = KanoPalette.of(context);
      final t = SettingsStrings.t;
      return SafeArea(
        child: ValueListenableBuilder(
          valueListenable: settings.pushStatus,
          builder: (context, status, _) {
            Widget link(String name, String target, IconData icon,
                [String? key]) {
              final ok = key != null && status[key] == true;
              return ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(icon, color: palette.berry),
                title:
                    Text(t('push_$name'), style: const TextStyle(fontSize: 15)),
                subtitle: target == 'app'
                    ? Text(SettingsStrings.fmt(
                        'push_rom', status['manufacturer'] ?? 'Android'))
                    : null,
                trailing: Text(ok ? t('push_allow') : t('push_check')),
                onTap: () => KanoNotifications.openSettings(target),
              );
            }

            final rows = {
              'FCM': _label(status['fcmStatus']),
              'Huawei Push Kit': _label(status['hmsStatus']),
              t('push_connected_at'): _time(status['pushConnectedAt']),
              t('push_last_event'): _time(status['pushLastEventAt']),
              t('push_last_error'): _label(status['pushLastError']),
            };
            return ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(22, 0, 22, 24),
              children: [
                Text(t('push_guide'),
                    style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 12),
                Text(pushStateLabel(status),
                    style: TextStyle(
                        color: palette.berry, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                for (final row in rows.entries)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(children: [
                      Expanded(child: Text(row.key)),
                      Flexible(
                        flex: 2,
                        child: Text(row.value,
                            textAlign: TextAlign.end,
                            style: TextStyle(color: palette.textSecondary)),
                      ),
                    ]),
                  ),
                const Divider(height: 24),
                link('alerts', 'notifications', Icons.notifications_outlined,
                    'contentChannel'),
                link(
                    'service', 'service', Icons.sync_rounded, 'serviceChannel'),
                link('battery', 'battery', Icons.battery_charging_full,
                    'batteryUnrestricted'),
                link('autostart', 'app', Icons.settings_applications_outlined),
                const SizedBox(height: 12),
                Text(t('push_limit'),
                    style:
                        TextStyle(color: palette.textSecondary, height: 1.5)),
              ],
            );
          },
        ),
      );
    },
  );
}
