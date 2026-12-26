import '../kano/domain/kano_text.dart';

/// 设置页里 Flutter 侧新增的那几条文案（鸿蒙资源表里没有对应项）。
///
/// 包括服务器、缓存、日历订阅和 Android 后台推送设置。
/// 只有这里列出的 key 走本表，其余仍从 `kanoStrings` 里取，四个语言逐条对齐。
class SettingsStrings {
  const SettingsStrings._();

  static String t(String key) {
    final row = _rows[key];
    if (row == null) return KanoText.ui(key);
    final index = KanoText.langIndex;
    final picked = index >= 0 && index < row.length ? row[index] : '';
    return picked.isEmpty ? row[0] : picked;
  }

  static String fmt(String key, String arg) => t(key).replaceFirst('%s', arg);
}

/// 每行按 简中 / 繁中 / 日 / 英 排列（与 `kanoStrings` 同一口径）。
const _rows = <String, List<String>>{
  'push_consent': ['推送隐私说明', '推播隱私說明', '通知のプライバシー', 'Notification privacy'],
  'push_consent_body': [
    '同意后，应用会为本次安装生成随机标识，在可用时向 Google 和华为申请推送令牌，并把标识、令牌、语言、应用版本及通知偏好发送到 %s，用于投递提醒。\n\n后台连接会显示常驻通知。你可以随时关闭推送，换服务器后需重新同意。',
    '同意後，應用程式會為本次安裝產生隨機識別碼，在可用時向 Google 和華為申請推播權杖，並將識別碼、權杖、語言、應用程式版本及通知偏好傳送到 %s，用於投遞提醒。\n\n背景連線會顯示常駐通知。你可以隨時關閉推播，更換伺服器後需重新同意。',
    '同意すると、アプリはインストールごとにランダムな識別子を作成し、利用可能な場合は Google と Huawei に通知トークンを要求します。通知配信のため、識別子、トークン、言語、アプリのバージョンと通知設定を %s に送信します。\n\nバックグラウンド接続中は常駐通知が表示されます。通知はいつでも停止できます。サーバーを変更すると再度同意が必要です。',
    'With your consent, the app creates a random installation ID and requests push tokens from Google and Huawei when available. It sends the ID, tokens, language, app version and notification preferences to %s to deliver alerts.\n\nA persistent notification appears while connected. You can turn this off at any time. Changing servers requires fresh consent.',
  ],
  'push_agree': ['同意并开启', '同意並開啟', '同意して有効にする', 'Agree and enable'],
  'push_unavailable': ['请确认推送服务器使用 HTTPS', '請確認推播伺服器使用 HTTPS', 'HTTPS サーバーを確認してください', 'Check that the push server uses HTTPS'],
  'push_guide': ['后台运行与诊断', '背景執行與診斷', 'バックグラウンドと診断', 'Background & diagnostics'],
  'push_connected': ['已连接', '已連線', '接続中', 'Connected'],
  'push_starting': ['正在连接', '正在連線', '接続しています', 'Connecting'],
  'push_retry': ['等待重试', '等待重試', '再試行待ち', 'Retrying'],
  'push_stopped': ['已暂停', '已暫停', '一時停止', 'Paused'],
  'push_off': ['未开启', '未開啟', 'オフ', 'Off'],
  'push_unsubscribing': ['退订待同步', '取消訂閱待同步', '購読解除の同期待ち', 'Unsubscribe pending'],
  'push_ready': ['已就绪', '已就緒', '利用可能', 'Ready'],
  'push_registering': ['注册中', '註冊中', '登録中', 'Registering'],
  'push_unconfigured': ['未配置', '未設定', '未設定', 'Not configured'],
  'push_unreachable': ['不可用', '無法使用', '利用不可', 'Unavailable'],
  'push_connected_at': ['连接时间', '連線時間', '接続時刻', 'Connected at'],
  'push_last_event': ['最近通知', '最近通知', '直近の通知', 'Last notification'],
  'push_last_error': ['最近错误', '最近錯誤', '直近のエラー', 'Last error'],
  'push_network': ['网络连接失败', '網路連線失敗', 'ネットワークエラー', 'Network error'],
  'push_registration': ['设备注册失败', '裝置註冊失敗', '端末登録に失敗', 'Registration failed'],
  'push_delivery': ['通知处理失败', '通知處理失敗', '通知処理に失敗', 'Delivery failed'],
  'push_background': ['系统限制后台启动', '系統限制背景啟動', 'バックグラウンド起動制限', 'Background start restricted'],
  'push_timeout': ['已到后台时限', '已達背景時限', 'バックグラウンド時間切れ', 'Background time limit'],
  'push_permission': ['通知权限已关闭', '通知權限已關閉', '通知が無効です', 'Notifications blocked'],
  'push_allow': ['已允许', '已允許', '許可済み', 'Allowed'],
  'push_check': ['去设置', '前往設定', '設定を開く', 'Review'],
  'push_alerts': ['允许内容通知', '允許內容通知', '新着通知を許可', 'Allow content alerts'],
  'push_service': ['允许常驻通知', '允許常駐通知', '常駐通知を許可', 'Allow ongoing notifications'],
  'push_battery': ['取消电池优化', '取消電池最佳化', '電池の最適化を解除', 'Allow unrestricted battery use'],
  'push_autostart': ['允许自启动与后台运行', '允許自動啟動與背景執行', '自動起動とバックグラウンドを許可', 'Allow auto-start and background activity'],
  'push_rom': [
    '在 %s 的应用详情或手机管家中允许自启动，并将本应用加入后台运行白名单。',
    '在 %s 的應用程式資訊或手機管家中允許自動啟動，並將本程式加入背景執行白名單。',
    '%s のアプリ情報または端末管理で、自動起動とバックグラウンド動作を許可してください。',
    'On %s, check App info or the device manager and allow auto-start and background activity.',
  ],
  'push_limit': [
    '系统可能暂停后台连接。强行停止后需要重新打开应用。未配置厂商推送时，进程结束后只能等下次连接补取消息。',
    '系統可能暫停背景連線。強制停止後需要重新開啟應用程式。未設定廠商推播時，程序結束後只能等下次連線補取訊息。',
    'システムが接続を停止することがあります。強制停止後はアプリを開き直してください。端末向け配信が未設定の場合、終了中の通知は再接続時に取得します。',
    'Android may pause the connection. After a force stop, reopen the app. Without a push provider, missed updates arrive when the app reconnects.',
  ],
  'section_data': ['数据与网络', '資料與網路', 'データとネットワーク', 'Data & Network'],
  'server': ['服务器', '伺服器', 'サーバー', 'Server'],
  'server_auto': ['自动', '自動', '自動', 'Auto'],
  'server_primary': ['主站', '主站', 'メイン', 'Primary'],
  'server_fallback': ['备用站 1', '備用站 1', '予備 1', 'Fallback 1'],
  'server_fallback_2': ['备用站 2', '備用站 2', '予備 2', 'Fallback 2'],
  'server_custom': ['自定义', '自訂', 'カスタム', 'Custom'],
  'server_desc': [
    '主站连不上时自动切备用站；填了自定义地址就只用它',
    '主站連不上時自動切備用站；填了自訂位址就只用它',
    'メインに接続できないときは予備へ自動で切り替えます。カスタムを入れるとそれだけを使います',
    "Falls back automatically when the primary is unreachable; a custom URL is used exclusively",
  ],
  'server_custom_hint': [
    '例如 https://kano.example.com',
    '例如 https://kano.example.com',
    '例：https://kano.example.com',
    'e.g. https://kano.example.com',
  ],
  'server_active': ['当前 %s', '目前 %s', '現在 %s', 'Now %s'],
  'cache': ['缓存', '快取', 'キャッシュ', 'Cache'],
  'cache_count': ['%s 项', '%s 項', '%s 件', '%s items'],
  'cache_empty': ['没有缓存', '沒有快取', 'キャッシュなし', 'Empty'],
  'cache_clear': ['清空缓存', '清除快取', 'キャッシュを消去', 'Clear cache'],
  'cache_clear_desc': [
    '清空后下次打开会重新联网拉一次；离线时会暂时没有内容',
    '清除後下次開啟會重新連網抓一次；離線時會暫時沒有內容',
    '消去すると次回はネットワークから取り直します。オフライン時は一時的に何も表示されません',
    'Next launch refetches from the network; offline you will see nothing until then',
  ],
  'cache_cleared': ['缓存已清空', '快取已清除', 'キャッシュを消去しました', 'Cache cleared'],
  'calendar_sub': ['日历订阅', '日曆訂閱', 'カレンダー購読', 'Calendar subscription'],
  'calendar_sub_desc': [
    '把日程订阅到系统日历，活动变更自动跟着更新',
    '把日程訂閱到系統日曆，活動變更自動跟著更新',
    'システムカレンダーに登録すると、予定の変更も自動で反映されます',
    'Subscribe in your system calendar so schedule changes follow automatically',
  ],
  'action_open': ['打开', '開啟', '開く', 'Open'],
  'action_copy': ['复制', '複製', 'コピー', 'Copy'],
  'action_copied': ['已复制', '已複製', 'コピーしました', 'Copied'],
  'action_cancel': ['取消', '取消', 'キャンセル', 'Cancel'],
  'action_ok': ['确定', '確定', 'OK', 'OK'],
  'about_licenses': ['开源许可', '開源授權', 'オープンソースライセンス', 'Open-source licenses'],
  'about_backend': ['后端状态', '後端狀態', 'バックエンド状態', 'Backend status'],
  'about_backend_ok': ['正常', '正常', '正常', 'Operational'],
  'about_backend_fail': ['连不上', '連不上', '接続できません', 'Unreachable'],
  'about_sources': ['数据来源', '資料來源', 'データ提供', 'Data sources'],
  'about_sources_desc': [
    'X · bilibili · YouTube，由 kano-navi 汇总',
    'X · bilibili · YouTube，由 kano-navi 彙整',
    'X · bilibili · YouTube（kano-navi が集約）',
    'X · bilibili · YouTube, aggregated by kano-navi',
  ],
  'about_site': ['项目主页', '專案主頁', 'プロジェクトサイト', 'Project site'],
  'about_package': ['包名', '套件名稱', 'パッケージ名', 'Package'],
  'about_build': ['构建', '建置', 'ビルド', 'Build'],
  'check_update': ['检查更新', '檢查更新', 'アップデートを確認', 'Check for updates'],
  'update_checking': ['检查中…', '檢查中…', '確認中…', 'Checking…'],
  'update_latest': [
    '已是最新版本 v%s',
    '已是最新版本 v%s',
    '最新バージョンです (v%s)',
    'Up to date (v%s)',
  ],
  'update_check_failed': [
    '检查更新失败，请稍后重试',
    '檢查更新失敗，請稍後重試',
    '確認に失敗しました。しばらくしてからお試しください',
    'Update check failed, try again later',
  ],
  'update_unsupported': [
    '当前安装包不参与在线更新',
    '目前安裝包不參與線上更新',
    'このパッケージはオンライン更新対象外です',
    'Updates disabled for this build',
  ],
};
