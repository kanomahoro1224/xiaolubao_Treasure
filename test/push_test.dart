import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kafuno_music/features/feed/feed_page.dart';
import 'package:kafuno_music/features/kano/data/kano_cache.dart';
import 'package:kafuno_music/features/kano/domain/kano_text.dart';
import 'package:kafuno_music/features/kano/presentation/kano_notifications.dart';
import 'package:kafuno_music/features/settings/push_guide.dart';
import 'package:kafuno_music/features/settings/settings_controller.dart';
import 'package:kafuno_music/features/settings/settings_page.dart';
import 'package:kafuno_music/features/settings/settings_strings.dart';
import 'package:kafuno_music/features/shell/app_shell.dart';
import 'package:kafuno_music/features/shell/kafuno_bottom_bar.dart';
import 'package:kafuno_music/features/shell/shell_tab.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('通知只选择应用内已有的平台，未知路由不作为网址打开', () {
    for (final platform in ['x', 'youtube', 'bilibili']) {
      expect(KanoNotifications.routePlatform('feed:$platform'), platform);
    }
    expect(KanoNotifications.routePlatform('feed:twitter'), 'x');
    for (final route in [
      'recent',
      'feed',
      'feed:other',
      'https://example.invalid'
    ]) {
      expect(KanoNotifications.routePlatform(route), isNull);
    }
  });

  testWidgets('冷启动和热启动通知统一进入新版动态，消费一次路由并忽略外部链接', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = EventChannel('kano/push/events');
    late MockStreamHandlerEventSink events;
    messenger.setMockStreamHandler(channel, MockStreamHandler.inline(
      onListen: (_, sink) {
        events = sink;
        events.success({'route': 'feed:youtube'});
      },
    ));
    addTearDown(() {
      messenger.setMockStreamHandler(channel, null);
      KanoNotifications.pendingRoute.value = null;
    });
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
        MaterialApp(navigatorKey: navigator, home: const AppShell()));
    Future<void> settleRoute(ShellTab expected) async {
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      final bar = tester.widget<KafunoBottomBar>(find.byType(KafunoBottomBar));
      expect(bar.selectedIndex, expected.index);
      expect(KanoNotifications.pendingRoute.value, isNull);
    }

    await settleRoute(ShellTab.feed);
    expect(find.byType(FeedPage), findsOneWidget);
    expect(find.byType(PlatformFeedPage), findsNothing);
    expect(find.text(KanoText.ui('tab_shorts')), findsNothing);
    navigator.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('detail'))));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('detail'), findsOneWidget);
    events.success({'route': 'feed:x'});
    await settleRoute(ShellTab.feed);
    expect(find.text('detail'), findsNothing);
    expect(find.text(KanoText.ui('archive_post')), findsOneWidget);
    events.success({'route': 'feed:x'});
    events.success({'route': 'feed:youtube'});
    await settleRoute(ShellTab.feed);
    expect(find.text(KanoText.ui('tab_shorts')), findsNothing);
    for (final route in ['recent', 'feed', 'feed:bilibili', 'feed:twitter']) {
      events.success({'route': route});
      await settleRoute(ShellTab.feed);
      expect(find.text(KanoText.ui('archive_post')), findsOneWidget);
    }
    navigator.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('keep detail'))));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    events.success({'route': 'https://example.invalid/'});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('keep detail'), findsOneWidget);
    expect(KanoNotifications.pendingRoute.value, isNull);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  });

  test('隐私同意、拒绝权限、注册、分类、语言和换站退订', () async {
    SharedPreferences.setMockInitialValues({});
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const notification = MethodChannel('kano/notifications');
    const push = MethodChannel('kano/push');
    final calls = <MethodCall>[];
    var permitted = false;
    messenger.setMockMethodCallHandler(notification, (_) async => permitted);
    messenger.setMockMethodCallHandler(push, (call) async {
      calls.add(call);
      return true;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(notification, null);
      messenger.setMockMethodCallHandler(push, null);
      KanoText.overrideLangIndex(-1);
    });
    final settings = SettingsController.instance;
    expect(await settings.setPushEnabled(true), isFalse);
    expect(await settings.setPushEnabled(true, consent: true), isFalse);
    expect(calls, isEmpty);
    permitted = true;
    await settings.setLangMode(2);
    expect(await settings.setPushEnabled(true, consent: true), isTrue);
    expect(calls.single.method, 'registerPush');
    expect(calls.single.arguments, containsPair('locale', 'zh-Hant'));
    expect(calls.single.arguments, containsPair('consent', true));
    await settings.setPushLive(false);
    await settings.setPushVideo(false);
    expect(calls.last.method, 'setCategoryEnabled');
    expect(calls.last.arguments, containsPair('live', false));
    expect(calls.last.arguments, containsPair('video', false));
    expect(calls.last.arguments, containsPair('post', true));
    await settings.setPushLanguage(3);
    expect(calls.last.arguments, containsPair('locale', 'ja-JP'));
    settings.applyPushStatus({
      'enabled': true,
      'pending': false,
      'live': true,
      'video': false,
      'post': false,
    });
    expect(settings.pushLive, isTrue);
    expect(settings.pushPost, isFalse);
    await settings.setCustomBase('https://example.invalid');
    expect(settings.pushWanted, isFalse);
    expect(calls.last.arguments, containsPair('enabled', false));
    expect(calls.last.arguments['base'], isNot('https://example.invalid'));
    expect(await KanoPrefs.getBool(KanoPrefs.pushEnabledKey), isFalse);
    await settings.setCustomBase('');
  });

  test('四语诊断状态与保活说明', () {
    addTearDown(() => KanoText.overrideLangIndex(-1));
    for (var index = 0; index < 4; index++) {
      KanoText.overrideLangIndex(index);
      for (final state in ['connected', 'retry', 'stopped', 'starting']) {
        expect(pushStateLabel({'enabled': true, 'pushState': state}),
            isNot(startsWith('push_')));
      }
      expect(pushStateLabel({'enabled': false, 'unsubscribing': true}),
          SettingsStrings.t('push_unsubscribing'));
      for (final key in [
        'push_consent_body',
        'push_unsubscribing',
        'push_guide',
        'push_limit',
        'push_battery'
      ]) {
        expect(SettingsStrings.t(key), isNot(key));
      }
    }
  });

  testWidgets('设置页取消推送说明不会请求权限，确认后才允许注册', (tester) async {
    SharedPreferences.setMockInitialValues({});
    KanoText.overrideLangIndex(0);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const notification = MethodChannel('kano/notifications');
    const push = MethodChannel('kano/push');
    final calls = <String>[];
    for (final channel in [notification, push]) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return true;
      });
    }
    final settings = SettingsController.instance;
    addTearDown(() async {
      if (settings.pushWanted) await settings.setPushEnabled(false);
      messenger.setMockMethodCallHandler(notification, null);
      messenger.setMockMethodCallHandler(push, null);
      KanoText.overrideLangIndex(-1);
    });
    await tester
        .pumpWidget(const MaterialApp(home: Scaffold(body: SettingsPage())));
    await tester.pumpAndSettle();
    Future<void> turnOn() async {
      final menu = find
          .descendant(
            of: find.byType(PopupMenuButton<int>),
            matching: find.text(KanoText.ui('setting_off')),
          )
          .first;
      await tester.ensureVisible(menu);
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(
        of: find.byType(PopupMenuItem<int>),
        matching: find.text(KanoText.ui('setting_on')),
      ));
      await tester.pumpAndSettle();
      expect(find.text(SettingsStrings.t('push_consent')), findsOneWidget);
    }

    await turnOn();
    await tester.tap(find.text(KanoText.ui('common_cancel')));
    await tester.pumpAndSettle();
    expect(settings.pushWanted, isFalse);
    expect(calls, isEmpty);
    await turnOn();
    await tester.tap(find.text(SettingsStrings.t('push_agree')));
    await tester.pumpAndSettle();
    expect(calls, ['ensure', 'registerPush']);
    expect(settings.pushWanted, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('窄屏四语保活向导显示状态，系统设置使用对应入口', (tester) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const push = MethodChannel('kano/push');
    final settings = SettingsController.instance;
    final links = <String>[];
    final status = <String, dynamic>{
      'enabled': true,
      'pending': false,
      'pushState': 'connected',
      'fcmStatus': 'unconfigured',
      'hmsStatus': 'ready',
      'manufacturer': 'Android',
      'pushConnectedAt': 1780012345000,
      'pushLastEventAt': 1780012505000,
      'pushLastError': '',
      'contentChannel': true,
      'serviceChannel': true,
    };
    messenger.setMockMethodCallHandler(push, (call) async {
      if (call.method == 'status') return status;
      expect(call.method, 'settings');
      links.add(call.arguments as String);
      return true;
    });
    await tester.binding.setSurfaceSize(const Size(320, 580));
    addTearDown(() async {
      await tester.binding.setSurfaceSize(null);
      messenger.setMockMethodCallHandler(push, null);
      KanoText.overrideLangIndex(-1);
    });
    await tester.pumpWidget(MaterialApp(
      home: Builder(
          builder: (context) => Scaffold(
                body: TextButton(
                    onPressed: () => showPushGuide(context),
                    child: const Text('guide')),
              )),
    ));
    for (var language = 0; language < 4; language++) {
      KanoText.overrideLangIndex(language);
      await tester.tap(find.text('guide'));
      await tester.pumpAndSettle();
      expect(find.text(SettingsStrings.t('push_guide')), findsOneWidget);
      expect(find.text(SettingsStrings.t('push_connected')), findsOneWidget);
      expect(find.text('FCM'), findsOneWidget);
      expect(find.text('Huawei Push Kit'), findsOneWidget);
      settings.applyPushStatus(
          {...status, 'pushState': 'retry', 'pushLastError': 'network'});
      await tester.pump();
      expect(find.text(SettingsStrings.t('push_network')), findsOneWidget);
      if (language == 0) {
        for (final name in ['alerts', 'service', 'battery', 'autostart']) {
          final link = find.text(SettingsStrings.t('push_$name'));
          await tester.scrollUntilVisible(link, 80,
              scrollable: find.byType(Scrollable).last);
          await tester.pumpAndSettle();
          await tester.tap(link);
          await tester.pumpAndSettle();
        }
        expect(links, ['notifications', 'service', 'battery', 'app']);
      }
      Navigator.of(tester.element(find.byType(ListView))).pop();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });

  test('离线更改后进程重启时，原生待同步的分类优先于旧的 Flutter 偏好', () async {
    SharedPreferences.setMockInitialValues({});
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const push = MethodChannel('kano/push');
    final settings = SettingsController.instance;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(push, (call) async {
      if (call.method == 'status') {
        return {
          'enabled': true,
          'pending': true,
          'live': false,
          'video': true,
          'post': false,
        };
      }
      calls.add(call);
      return true;
    });
    addTearDown(() async {
      await settings.setPushEnabled(false);
      messenger.setMockMethodCallHandler(push, null);
      KanoText.overrideLangIndex(-1);
    });
    await KanoPrefs.setBool(KanoPrefs.pushLiveKey, true);
    await KanoPrefs.setBool(KanoPrefs.pushVideoKey, false);
    await KanoPrefs.setBool(KanoPrefs.pushPostKey, true);
    await settings.load();
    expect(calls.single.method, 'registerPush');
    expect(calls.single.arguments, containsPair('refresh', true));
    expect(calls.single.arguments, containsPair('live', false));
    expect(calls.single.arguments, containsPair('video', true));
    expect(calls.single.arguments, containsPair('post', false));
    expect(settings.pushStatus.value['pending'], isTrue);
    settings.applyPushStatus({
      'enabled': true,
      'pending': true,
      'live': true,
      'video': false,
      'post': true,
    });
    expect(settings.pushLive, isFalse);
    expect(settings.pushVideo, isTrue);
    expect(settings.pushPost, isFalse);
  });
}
