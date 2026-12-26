import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Android 原生服务在 Flutter 未启动时也能接收消息和刷新令牌。
/// 安装标识与两个令牌只保存在原生层，不通过页面或事件流传递。
class KanoNotifications {
  KanoNotifications._();

  static const _channel = MethodChannel('kano/notifications');
  static const _push = MethodChannel('kano/push');
  static const _events = EventChannel('kano/push/events');

  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static final events = _events.receiveBroadcastStream().map(
        (event) => Map<String, dynamic>.from(event as Map),
      );

  static Future<Map<String, dynamic>> status() async {
    if (!supported) return const {};
    try {
      return await _push.invokeMapMethod<String, dynamic>('status') ?? const {};
    } on PlatformException {
      return const {};
    } on MissingPluginException {
      return const {};
    }
  }

  static Future<bool> _call(String name, Object args) async {
    if (!supported) return false;
    try {
      return await _push.invokeMethod<bool>(name, args) == true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  static Future<bool> registerPush(Map<String, Object> preferences) =>
      _call('registerPush', preferences);

  static Future<bool> setCategoryEnabled(Map<String, Object> preferences) =>
      _call('setCategoryEnabled', preferences);

  static Future<bool> openSettings(String kind) => _call('settings', kind);

  // PageView 提前构建或延迟构建目标页时，都只消费一次点击。
  static final pendingRoute = ValueNotifier<String?>(null);

  static String? routePlatform(String route) {
    if (!route.startsWith('feed:')) return null;
    return switch (route.substring(5)) {
      'twitter' || 'x' => 'x',
      'youtube' => 'youtube',
      'bilibili' => 'bilibili',
      _ => null,
    };
  }

  /// 已授权或系统版本不需要运行时权限时返回 true。
  static Future<bool> ensure() async {
    try {
      final ok = await _channel.invokeMethod<bool>('ensure');
      return ok == true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// 系统通知是否还开着。通道不可用时不把已保存的开关打成关。
  static Future<bool> enabled() async {
    try {
      final ok = await _channel.invokeMethod<bool>('enabled');
      return ok == true;
    } on PlatformException {
      return true;
    } on MissingPluginException {
      return true;
    }
  }
}
