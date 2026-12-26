import 'dart:convert';
import 'dart:io' show Platform;

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';

import '../kano/data/kano_cache.dart';
import '../../core/app_info.dart';

/// 分发站 `dl.xiaolubao.com/latest.json` 里对应平台的更新条目（Android / iOS）。
///
/// 下载地址**只能**来自这里：客户端不写死任何 apk / ipa / 网盘链接，换分发方式时
/// 只改那个 json，装出去的旧版本不用跟着发版。
class AppRelease {
  const AppRelease({
    required this.versionCode,
    required this.versionName,
    required this.minSupportedCode,
    required this.downloadUrl,
    required this.notes,
  });

  /// 与 APK 的 versionCode 对齐的整数；版本比较只用它。
  final int versionCode;
  final String versionName;

  /// 低于这个版本属于「必须更新」。目前只用来加重语气，不做无法退出的封锁：
  /// 侧载没有应用商店兜底，把弹窗做成关不掉等于自断退路。
  final int minSupportedCode;
  final String downloadUrl;
  final String notes;

  bool get hasDownload => downloadUrl.isNotEmpty;
  bool get forced => versionCode > 0 && minSupportedCode >= versionCode;

  /// 更新跳转**统一**走分发站，不跟 json 里那个地址跑。
  ///
  /// 起因：json 里 android 那条给了网盘（`pan.xiaolubao.com`）、ios 那条给了
  /// GitHub Releases。同一个弹窗，点下去落到三个不同的地方，用户还得自己判断
  /// 下载的是哪个版本；网盘那边一旦没跟着更新，就变成「提示有新版本 → 下完还是老的」。
  ///
  /// 规则很简单：
  /// - json 里已经是 `dl.xiaolubao.com` 下的具体文件 → 照用（以后分平台放包时不用改代码）
  /// - 其它任何域名（网盘、GitHub、临时图床）→ 收敛到站点首页，让用户自己挑平台
  static const downloadSite = 'https://dl.xiaolubao.com';

  Uri get downloadUri {
    final uri = Uri.tryParse(downloadUrl);
    if (uri != null && uri.hasScheme && uri.host == 'dl.xiaolubao.com') return uri;
    return Uri.parse(downloadSite);
  }

  /// 只认分发站这一种结构：`platforms.android` 下面才是这台机器要的版本。
  ///
  /// 分发站那份还带 `package` 字段，理论上能校验包名是否对得上；这里不做——
  /// 客户端本来就只认 `kano.xiaolubao.com`（见 [AppUpdate.pending] 的包名判断），
  /// 再加一层校验只会让「json 配错」变成「静默不弹」，更难排查。
  static AppRelease? fromJson(Object? raw, {String platform = 'android'}) {
    if (raw is! Map) return null;
    final platforms = raw['platforms'];
    if (platforms is! Map) return null;
    final body = platforms[platform];
    if (body is! Map) return null;
    final code = (body['versionCode'] as num?)?.toInt();
    if (code == null || code <= 0) return null;
    final url = (body['downloadUrl'] as String?)?.trim() ?? '';
    if (url.isEmpty) return null;
    return AppRelease(
      versionCode: code,
      versionName: (body['versionName'] as String?)?.trim() ?? '',
      minSupportedCode: (body['minSupportedCode'] as num?)?.toInt() ?? 0,
      downloadUrl: url,
      notes: (body['notes'] as String?)?.trim() ?? '',
    );
  }

  /// 缓存格式 = 网络格式切下来的一条。
  ///
  /// 故意不另定义一套扁平结构：一旦缓存格式和 json 格式分叉，就得多写一个解析器，
  /// 「存进去能读出来」这件事就永远有两份逻辑要同步。现在 `_decode` 直接走同一个
  /// [fromJson]，round-trip 是恒等的。
  Map<String, Object?> toJson({String platform = 'android'}) => {
        'platforms': {
          platform: {
            'versionCode': versionCode,
            'versionName': versionName,
            'minSupportedCode': minSupportedCode,
            'downloadUrl': downloadUrl,
            'notes': notes,
          },
        },
      };
}

enum AppUpdateAction { ignore, later, download }

enum AppUpdateCheckStatus { available, upToDate, ignored, unsupported, failed }

class AppUpdateCheckResult {
  const AppUpdateCheckResult(this.status, [this.release]);

  final AppUpdateCheckStatus status;
  final AppRelease? release;
}

/// 版本检查（支持 Android 与 iOS）。
///
/// 每次冷启动与手动检查都直接向分发站请求最新 `latest.json`（不让 24h 节流锁死刚发出的新版本）：
/// - `latest` 仅作为离线兜底缓存，让「下次再说」在断网冷启动时仍能提醒
/// - `ignored` 是「忽略此版本」：记住那个 versionCode，更高的版本照常提示
class AppUpdate {
  AppUpdate._();

  static const _channel = MethodChannel('kano/app');

  static const _latestKey = 'kanoPrefs:updateLatest';
  static const _ignoredKey = 'kanoPrefs:updateIgnoredCode';

  static const _timeout = Duration(seconds: 5);

  static final Dio _dio = Dio(BaseOptions(
    connectTimeout: _timeout,
    receiveTimeout: _timeout,
    responseType: ResponseType.plain,
    // 版本号绝对不能吃缓存：改了配置却读回旧 JSON，等于没发版。
    headers: const {'Cache-Control': 'no-cache, no-store', 'Pragma': 'no-cache'},
  ));

  /// 当前设备对应 `latest.json` 的平台键；非移动端返回空串。
  static String get currentPlatform {
    if (Platform.isAndroid) return 'android';
    if (Platform.isIOS) return 'ios';
    return '';
  }

  /// 本机安装版本的构建号（Android 从原生 PackageManager 取真实 versionCode，iOS 取 AppInfo.build）。
  static Future<int> installedVersionCode() async {
    if (Platform.isAndroid) {
      try {
        final version = await _channel.invokeMapMethod<String, Object?>('version');
        return (version?['versionCode'] as num?)?.toInt() ?? 0;
      } catch (_) {
        return 0;
      }
    }
    if (Platform.isIOS) return AppInfo.build;
    return 0;
  }

  /// 只有正式包参与更新链。旁路包（包名结尾加 1）走 `--dart-define` 换包名，
  /// 它装不上正式包的安装包，提示了也只会多出一个图标，所以直接跳过检查。
  static const _canonicalPackageId = 'kano.xiaolubao.com';

  /// 完整检查结果：供设置页「检查更新」区分「已是最新」和「检查失败」。
  static Future<AppUpdateCheckResult> check({bool force = false}) async {
    final platform = currentPlatform;
    if (platform.isEmpty || AppInfo.packageId != _canonicalPackageId) {
      return const AppUpdateCheckResult(AppUpdateCheckStatus.unsupported);
    }
    final installed = await installedVersionCode();
    if (installed <= 0) {
      return const AppUpdateCheckResult(AppUpdateCheckStatus.unsupported);
    }

    if (force) await clearIgnored();

    AppRelease? latest;
    final fetched = await _fetch(platform);
    if (fetched != null) {
      latest = fetched;
      await KanoPrefs.setString(
        _latestKey,
        jsonEncode(fetched.toJson(platform: platform)),
      );
    } else if (!force) {
      latest = _decode(await KanoPrefs.getString(_latestKey), platform: platform);
    }

    if (latest == null) {
      return const AppUpdateCheckResult(AppUpdateCheckStatus.failed);
    }

    // 已经升过：缓存里的旧结论要清掉，否则降级安装后又会被翻出来。
    if (latest.versionCode <= installed) {
      await KanoPrefs.setString(_latestKey, '');
      return const AppUpdateCheckResult(AppUpdateCheckStatus.upToDate);
    }
    final ignored = await KanoPrefs.getInt(_ignoredKey);
    if (!force && latest.versionCode == ignored) {
      return const AppUpdateCheckResult(AppUpdateCheckStatus.ignored);
    }
    return AppUpdateCheckResult(AppUpdateCheckStatus.available, latest);
  }

  /// 有该提示的版本就返回它，否则 null。任何异常都当成「没有更新」。
  static Future<AppRelease?> pending({bool force = false}) async {
    final res = await check(force: force);
    return res.status == AppUpdateCheckStatus.available ? res.release : null;
  }

  /// 「忽略此版本」：只跳过这一个 versionCode。
  static Future<void> ignore(int versionCode) => KanoPrefs.setInt(_ignoredKey, versionCode);

  /// 把「忽略」清掉（设置页手动检查时用，避免用户自己都看不到新版本）。
  static Future<void> clearIgnored() => KanoPrefs.setInt(_ignoredKey, 0);

  static AppRelease? _decode(String raw, {String platform = 'android'}) {
    if (raw.isEmpty) return null;
    try {
      return AppRelease.fromJson(jsonDecode(raw), platform: platform);
    } catch (_) {
      return null;
    }
  }

  /// 版本公告源：分发站的静态 JSON，唯一来源。
  ///
  /// `--dart-define=APP_RELEASE_URL=...` 只是给测试用的逃生门，正式包不带。
  /// 更新链挂在独立域名上，主站换机、换框架、换域名都不影响它。
  static const _defaultUrl = 'https://dl.xiaolubao.com/latest.json';
  static const _overrideUrl = String.fromEnvironment('APP_RELEASE_URL');

  static Future<AppRelease?> _fetch(String platform) async {
    final url = _overrideUrl.isNotEmpty ? _overrideUrl : _defaultUrl;
    try {
      final response = await _dio.get<String>(
        url,
        // latest.json 响应带 max-age=60，用时间戳绕开边缘/本地 60s 缓存
        queryParameters: <String, Object>{'_t': DateTime.now().millisecondsSinceEpoch},
      );
      if (response.statusCode != 200) return null;
      final text = response.data;
      if (text == null || text.isEmpty) return null;
      return AppRelease.fromJson(jsonDecode(text), platform: platform);
    } catch (_) {
      return null;
    }
  }
}
