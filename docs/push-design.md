# 推送通知技术方案

> 状态：Android 与服务端已实现。第 6 阶段已做本地接口联调，真机及厂商送达验收待设备与凭据就绪。
> 日期：2026-12-21
> 适用端：Android（主）、HarmonyOS（已有底座）、iOS（FCM 可覆盖，未签名包受限）
>
> 已定决策：
> 1. FCM 凭据由用户自行在 Firebase Console 申请，本文档第 6 节给出操作步骤
> 2. 华为 Push Kit 顺手接上，与鸿蒙端共用一套
> 3. **Android 推送内容必须与鸿蒙端一致**——复用同一条 `Dispatcher` 链路，不另建推送系统
> 4. **长连接选 HTTPS 长轮询 + at-least-once 游标 + `event_id` 去重**（论证见 3.1–3.4）
> 5. **FCM 和华为 Push Kit 直接下发服务端生成的内容**，收到后无需再次联网取文案。

---

## 1. 目标与场景

给用户推送**内容更新**：新视频 / 新动态 / 直播开播。要求"比较实时"，即用户不打开 App 时也能收到，且延迟在秒级到分钟级。

不做的：用户间 IM 消息。那需要离线队列、已读回执、服务端存储，复杂度翻倍，当前不纳入。

明确一个前提（前几轮已反复确认）：**进程被系统彻底杀死后，任何 App 自建长连接都收不到消息**。要做到这一点只能借助系统级推送服务。因此本方案是双通道，不是二选一：

| 通道 | 进程状态 | 覆盖范围 |
|---|---|---|
| 前台服务 + 长轮询 | Android 前台服务运行时 | 不依赖 GMS 或 HMS |
| FCM | 系统回收进程后由厂商尝试投递 | 可用 GMS 的设备 |
| 华为 Push Kit | 系统回收进程后由厂商尝试投递 | 制造商为华为且可用 HMS 的 Android 设备，以及已有鸿蒙端 |

---

## 2. 实施前的基础与对齐目标

### 2.1 服务端已有完整推送底座

`F:/Huawei/xiaolubao/kano-navi/backend`，Go 1.26.11，module `github.com/yexca/kano-navi/backend`。

```
internal/push/
  huawei.go     华为 Push Kit 客户端（AGC 服务账号签发 PS256 JWT，直接用于批量发送）
  web.go        Web Push（浏览器通知，webpush-go）
  notify.go     Dispatcher：统一分发、去重、分类过滤、多语言、失败清理
  receipt.go    送达回执
internal/httpapi/push.go    设备注册接口
cmd/kano-go/standalone.go   启动时组装 Dispatcher + 定时 FlushPending
internal/ingest/bambino.go  抓到更新后调用 DispatchPosts / Dispatch
```

**已有能力**：
- 分类：live / video / post，对应设备的 `notifyLive` / `notifyVideo` / `notifyPost` 开关
- `Update` 结构已经承载了平台、作者、标题、正文、原始 URL、多语言译文
- `Dispatcher` 已做按作者去重（单批最多 8 条）、按分类过滤、按 locale 选文案、失效 token 清理
- 事件源头已接好：`bambino.go` 抓取 → `DispatchPosts` → 华为 Push Kit + Web Push

**这意味着**：不是从零搭推送。要做的是在 `Dispatcher.deliver()` 旁边加两个出口，并把同一批 `Update` 喂给它们。

**设备注册接口** `POST /api/push/device`（`internal/httpapi/push.go`）：

```json
{
  "deviceId": "...", "token": "...", "platform": "android",
  "locale": "zh-CN", "appVersion": "1.0.3",
  "enabled": true, "live": true, "video": true, "post": true
}
```

`token` 字段当前语义是华为 Push Kit 的 token。新增 FCM 时需要扩展（见 4.2）。

### 2.2 客户端目前没有任何远端推送

`lib/features/kano/presentation/kano_notifications.dart` 只有 `ensure()` / `enabled()` 两个方法，走 `MethodChannel('kano/notifications')` 申请系统通知权限。文件注释写得很直白：

> Android 这边没有同一套推送后端……真正的远端推送没有在这里发明。

`MainActivity.kt` 已注册三个通道：`kano/app`、`kano/notifications`、`kano/widget`。新增推送通道沿用同一套写法即可。

### 2.3 参考实现：Bambino 1.0.5 反编译结论

对 `G:/下载/9Bambino-1.0.5.apk`（`com.kanotic.bambino`）做了 dex 反编译，实际实现如下：

| 项 | 实测结果 |
|---|---|
| 主通道 | **HTTP 长轮询**，非 WebSocket。`PushApi.waitEvents(since)` → `PushWaitResponse(seq, events, resync)` |
| 保活 | `PushReceiverService` 前台服务，`foregroundServiceType=dataSync`，常驻通知渠道 `kp_push_service` |
| 唤醒 | `PushKeepAliveReceiver` + `AlarmManager.setKeepAliveTime` + `BOOT_COMPLETED` + `MY_PACKAGE_REPLACED` |
| 电池 | `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`，有 `batteryUnrestricted` 状态字段 |
| 辅助通道 | `BambinoMessagingService` 继承 `FirebaseMessagingService`，`onMessageReceived` / `onNewToken` |
| 服务端 | `https://www.kanotic.com/api/v1` |
| 诊断 | `pushLastEventAt` / `pushState` / `pushLastError` / `fcm_status` 等完整埋点 |

**关键观察**：一个宣称"不依赖任何推送服务"的方案，作者自己接了 FCM 兜底。这印证了第 1 节的前提——单靠前台服务长轮询，进程被杀后照样收不到。

dex 里出现 `WebSocketListener` 是 OkHttp 库自带类，不是它自己用的；搜不到 `ws://` / `wss://`。

### 2.4 鸿蒙端现状：一致性的基准线

`F:/Huawei/xiaolubao/entry/src/main/ets/utils/PushUtil.ets`（258 行）已经在跑，走的是华为 Push Kit。它定义了"推送内容一致"的具体含义——Android 端必须逐条对齐：

| 维度 | 鸿蒙端现状 | Android 要求 |
|---|---|---|
| 注册接口 | `POST /api/push/device`，字段 `token/deviceId/platform/locale/appVersion/enabled/live/video/post` | **同一个接口，同名字段**，不许另建 |
| 分类开关 | 三个布尔：`live` / `video` / `post` | 同名同义，偏好本地存 `SettingsController` |
| token 轮换 | 监听 `on('tokenUpdate')`，变化时重报；FCM 对应 `onNewToken` | 每次拿到新 token 都上报，服务端按 token 幂等 |
| 设备标识 | 首次生成后持久化复用，重装换新 | 同样策略，避免重装后老设备记录残留 |
| 文案 | **服务端生成**，按 locale 选语言 | 客户端不自己拼文案，直接显示服务端给的 title/body |
| 点击路由 | 服务端 `routeFor()` 决定：`live → recent`，其它 → `feed` 或 `feed:<platform>`（twitter 映射为 x） | 读同一套路由值，映射到 Android 的 tab |
| 通知 ID | `notifyID()` 用 `platform + author + category` 的 FNV-32a 哈希，同作者同类覆盖不堆叠 | 照搬此算法，保证两端通知栏行为一致 |

**结论**：Android 端不产生任何推送内容，只做三件事——拿 token 上报、接收服务端下发的 title/body、按路由值跳转。这样"内容一致"由服务端单点保证，而不是靠两个客户端各自实现再对齐。

---

## 3. 总体架构

```
                        ┌─ 华为 Push Kit（鸿蒙 v3 和 Android v2 通知栏直发）
    bambino.go 抓取 ──→ Dispatcher ─┼─ Web Push（已有）
           │                       ├─ FCM（新增，海外/进程被杀）
           │                       └─ 事件队列（新增，供长轮询拉取）
           │
           └─ Update{platform, author, title, text, url, kind}

    Android App
      ├─ PushReceiverService（前台服务）
      │    └─ runLoop: waitEvents(since) ──→ 事件队列 ──→ 本地通知
      ├─ PushKeepAliveReceiver（Alarm + 开机自启）
      ├─ FcmMessagingService（onNewToken 上报 / onMessageReceived 弹通知）
      └─ 华为通知中心（后台展示）/ HmsPushService（令牌上报、前台回调）
```

三条通道共用同一批 `Update`，分类开关和文案翻译沿用 `Dispatcher` 现有逻辑，不重复实现。

### 3.1 为什么选长轮询，而不是 WebSocket / MQTT

选型标准不是"平时谁更快/更省"，而是**在"连接经常被系统掐断"这个前提下，谁断线后恢复代价最小、且不丢事件**。Android 上连接被掐断是常态：Doze 冻结网络、厂商省电策略、内存回收杀后台、WiFi↔4G 切换导致 IP 变化、运营商对长挂起连接的超时。前台服务和白名单只能降低频率，不能消除。这是 design for failure——**别设计成"连接活着"，要设计成"连接随时会死"**。

| 方案 | 事件到达延迟 | 断线恢复动作 | 额外状态 | 结论 |
|---|---|---|---|---|
| HTTP 长轮询 | 响应挂在服务端，事件到达即返回，与 WS 几乎相同 | 再发一次请求 + 带上 `since`，无会话可重建 | 无 | **采用** |
| WebSocket | 最低，全双工 | 重连 + 鉴权 + 重订阅 + 用游标补空洞 | 心跳/状态机 | 弃用：双向优势用不上（本场景是服务端→客户端单向小 JSON），恢复要重建状态 |
| MQTT | 低，Broker 推送 | Broker 补发 + 仍需重连 | 多一个 Broker | 弃用：QoS/持久会话解决的离线积压，`push_events` + 游标已解决，却多一份运维 |

关键点：**长轮询的正常路径和故障恢复路径是同一个动作**——带游标再发一次请求。WS/MQTT 这两条路径是分开的，要写两份逻辑，且永远在补第二份的漏洞。所以这个结论跟代码难度无关，依据是 Android 的系统行为，不会因为代码写得多就改变。

Bambino 反编译（2.3 节）印证了这点：它主通道就是 HTTP 长轮询，dex 里的 `WebSocketListener` 是 OkHttp 自带类，搜不到 `ws://` / `wss://`。

### 3.2 游标语义：at-least-once，处理完才推进

选了长轮询只解决"断了能接上"，还要保证"接上不丢"。这由**游标什么时候推进**决定。

| 推进时机 | 语义 | 崩溃场景后果 |
|---|---|---|
| 收到事件就立刻推进到最新 | at-most-once（最多一次） | 推进后、展示前被杀 → 事件永久丢失，**不可补救** |
| 事件处理完（通知已发出）再推进 | at-least-once（至少一次） | 同样场景 → 重启后游标仍在旧位置，事件被重新取回，最多重复一条，**可补救** |

放到"内容必须与鸿蒙端一致"的要求下称一称：丢一条就永远少一条，两端对不上且无法补救；重复一条用户最多觉得"弹了两次"，且可以靠 `event_id` 去重消除。**所以选至少一次。**

> **游标是"我确实处理完了"的凭据，不是"我收到了"的凭据。** 这是整个方案不丢消息的要害。

### 3.3 event_id 去重：让重复无感

既然允许重复，就要让重复不打扰用户。每条事件带服务端生成的 `event_id`（`push.Update` 已有平台/作者/标题等字段，`event_id` 在写入 `push_events` 时生成），客户端本地去重：

- 去重记录存在**本地持久化存储**（建议与 `seq` 同库，SQLite 或 SharedPreferences），重启不丢
- 保留策略：最近 N 条或最近 T 时间窗即可，超出清理，避免本地存储无限膨胀
- `seq` 推进与 `event_id` 落库应视为一次处理流程：先发通知 → 记 `event_id` → 推进 `seq`，保证"推进"发生在"处理完"之后

> 服务端保留最近 1024 条，客户端在不参与备份的 SQLite 库中保留最近 2048 条去重记录。直发先到时仅记录已展示的事件，不推进轮询游标。轮询补到同一事件时只推进游标，迟到的旧内容也不会覆盖同一作者、同类的新通知。

B 站直播变更不会写入视频或动态表。采集端重试时，服务端根据非空的来源事件 ID 和变更类型生成同一个 `event_id`。事件仍在队列中时，重复上报不会增加序号或再次通知厂商。开播和下播使用不同标识。

### 3.4 四层职责小结

| 层 | 机制 | 职责 |
|---|---|---|
| 传输 | HTTPS 长轮询 `waitEvents(since)` | 断了能接上 |
| 可靠性 | at-least-once，处理完才推进游标 | 接上不丢 |
| 去重 | `event_id` 本地去重 | 重复不烦人 |
| 厂商直发 | FCM / 华为 Push Kit | 携带完整文案、分类、路由、通知 ID 和事件标识。华为后台由系统通知中心展示，FCM 及应用内回调共用原生通知入口 |

四层各管一件事，且**没有一层假设连接活着**。内容一致性由服务端 `Dispatcher` 单点保证（见 2.4），不依赖传输协议。

一个排查推论：如果哪天两端内容对不上，先查**事件源和游标语义**（是否同一批 `Update`、游标提交时机是否被提前），而不是先查传输层——传输层只决定"能不能收到"，不决定"收到什么"。

---

## 4. 服务端改动（Go）

### 4.1 新增事件队列 + 长轮询接口

接口形态：

```
GET /api/push/events?since=<seq>&deviceId=<id>
→ { "seq": 12345, "events": [...], "resync": false }
```

约定：

- `seq` 为服务端自增游标，客户端每次带回上次的值
- 无新事件时服务端 hold 住请求，25 秒左右返回空数组（避免频繁空轮询）
- 每页按顺序最多扫描 32 条。首次注册或重新开启从当时的最新位置开始，续注册保留原边界。游标过旧或超过最新序号时返回 `resync: true` 和最新 `seq`。
- 事件体嵌入去掉来源 ID 与译文全集的 `push.Update`，另带 `event_id`、`seq` 和 `data`。后者与厂商直发共用一份字符串映射，键为 `title`、`body`、`route`、`url`、`notifyId`、`category`、`event_id`、`seq`。页面的 `settings` 带回三项分类开关。
- 存储：SQLite 表 `push_events`，带 `seq` 主键和 `created_at`；写入与 `Dispatcher` 分发在同一次调用里，避免一侧成功一侧漏发

### 4.2 FCM 通道

在 `internal/push/` 新增 `fcm.go`，作为 `Dispatcher` 的第三个出口：

- 协议：FCM HTTP v1，`POST https://fcm.googleapis.com/v1/projects/{projectId}/messages:send`
- 鉴权：服务账号 JSON → RS256 JWT → OAuth2 access token（用 `golang.org/x/oauth2/jwt`）
- `FCM_SERVICE_ACCOUNT` 指向 Firebase 服务账号文件。华为账号由 `HUAWEI_PUSH_SERVICE_ACCOUNT` 单独配置，两个文件均不得进入 APK 或版本库。
- 复用 `Dispatcher.deliver()` 的设备过滤、分类开关、多语言文案；只替换发送动作
- 仅当 FCM 返回 HTTP 404 并明确标记 `UNREGISTERED` 时清除对应的旧 FCM token。代理、项目配置等原因产生的普通 404 不触发清理。

**设备表扩展**：决策 2 已定——华为 Push Kit 也接，所以一台 Android 设备会同时持有两个 token。给设备表加 `fcm_token` 列，与现有 `token`（华为）并存，一行记录承载两个通道：

- 注册接口新增可选字段 `fcmToken`。鸿蒙端继续传 `token`。Android 可以只上报任意一项，也可不带令牌直接注册轮询。刷新时省略令牌保留已有值。
- 两个 token 都有效时各发一次。FCM HTTP v1 使用高优先级数据消息，华为 Android 使用 v2 通知栏消息，鸿蒙沿用 v3 通知。Android 按 `event_id` 去重，按 `notifyId` 覆盖同作者同类通知。
- 任一通道 token 失效只删对应字段，不影响另一通道
- 关闭时停止轮询，并请求华为 SDK 关闭通知栏接收。退订请求只带 `deviceId`、`platform=android` 和 `enabled=false`。离线退订按原服务器保存，联网后重试；同一服务器重新启用时先确认上次退订，换站需要重新同意。

**华为通知栏直发**：同一 AGC 项目下的两个应用共用服务账号。两版都下发本地化标题和正文、相同的自分类、通知 ID 和 24 小时有效期。Android 通过 `message.android.notification` 选择 `kano_push_updates` 渠道，设置 `foreground_show=false`，后台由系统展示；前台回调与轮询静默写入通知栏。点击使用 `click_action.type=3`，主界面从 Intent 读取 `message.data` 中的路由和事件标识。见[华为下行消息](https://developer.huawei.com/consumer/cn/doc/HMSCore-References/https-send-api-0000001050986197/)和[点击动作](https://developer.huawei.com/consumer/en/doc/hmscore-guides/andorid-basic-clickaction-0000001087554076/)。

后台展示可绕过应用进程。点击只记下对应事件的 `event_id`，不采用外部 Intent 中的游标。补发前检查仍在通知栏中的同一条消息。若系统先展示又被用户划掉、没有点击或回调，应用无法确认它已展示。厂商延迟送达时能否覆盖本地通知且不重复响铃，需实机验证。华为 v2 在 `HUAWEI_PUSH_TEST=true` 时仅校验请求，不会实际送达。

这样改动最小，且鸿蒙端现有代码零改动。

### 4.3 分发链路

`Dispatcher` 的构造从：

```go
NewDispatcher(client, store, WithWeb(webPush))
```

变为：

```go
NewDispatcher(client, store, WithWeb(webPush), WithFCM(fcm), WithQueue(queue))
```

`Dispatch` / `DispatchPosts` 在发起厂商网络请求前提交本批队列记录，提交后再通知等待中的请求。单个通道失败会记录错误，抓取流程独立运行。写队列失败时仍尝试直发，此时直发的 `seq` 为 0。

---

## 5. 客户端改动（Flutter / Android）

### 5.1 Android 原生层

新增 `kano/push` MethodChannel + `kano/push/events` EventChannel：

| 类 | 职责 |
|---|---|
| `PushReceiverService` | 前台服务，常驻通知；`runLoop` 内跑长轮询循环；收到事件后弹通知并写 `seq` |
| `PushKeepAliveReceiver` | 接收 `PUSH_KEEPALIVE` 广播 / `BOOT_COMPLETED` / `MY_PACKAGE_REPLACED`，唤醒服务 |
| `FcmMessagingService` | `FirebaseMessagingService` 子类，`onNewToken` 上报，`onMessageReceived` 弹通知 |
| `HmsPushService` | 华为令牌更新和前台消息回调，后台通知由系统展示 |
| `PushHealthJob` | 周期巡检，当系统限制后台启动时提示用户点击恢复 |

Manifest 新增权限：

```xml
INTERNET
ACCESS_NETWORK_STATE
POST_NOTIFICATIONS
FOREGROUND_SERVICE
FOREGROUND_SERVICE_DATA_SYNC
WAKE_LOCK
RECEIVE_BOOT_COMPLETED
SCHEDULE_EXACT_ALARM
REQUEST_IGNORE_BATTERY_OPTIMIZATIONS
```

依赖为 OkHttp、Firebase Messaging 和华为 Push Kit。未授予精确闹钟权限时使用普通闹钟。

### 5.2 Android 12+ 的硬约束

服务使用 `START_NOT_STICKY`。Android 12 起后台启动前台服务需要满足系统豁免条件。目标版本为 Android 15 及以上时，开机广播不能直接启动 `dataSync` 前台服务，后台运行还受时长限制。触发超时后停止服务并提示用户恢复。详见 [Android 前台服务时限](https://developer.android.com/develop/background-work/services/fgs/timeout)。

1. `MainActivity.onResume()` 检查服务状态，不在则拉起（有前台上下文，合法）
2. `JobScheduler` 每 15 分钟巡检，断了就发一条通知，用户点击后进入 App 拉起服务
3. 用户手动加白名单 / 允许自启动 / 关电池优化（ROM 差异大，见 5.3）

强行停止（Force Stop）后，以上全部失效，只能等用户主动打开 App。这一点无法绕过，需要如实告知用户。

### 5.3 保活向导（UI）

引导用户完成三件事，不同 ROM 路径不同：

- 加入后台运行白名单 / 允许自启动
- 关闭电池优化（跳转 `ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`）
- 检查内容通知和前台服务通知渠道。关闭内容通知后停止轮询，关闭常驻通知渠道会影响服务状态提示。

设置页需展示状态：`pushState` / `pushConnectedAt` / `pushLastEventAt` / `pushLastError` / `fcmStatus`，便于排障。Bambino 就是把这些字段全埋了。

### 5.4 Dart 层

扩展 `KanoNotifications`：

- `registerPush(deviceId, fcmToken, switches)` 调服务端注册接口
- `setCategoryEnabled(live/video/post)` 更新偏好
- 监听 `kano/push/events` 事件，接现有通知逻辑
- 分类偏好继续存在 `SettingsController`，与服务端开关双向同步

---

## 6. FCM 凭据申请步骤（用户执行）

这一步需要 Google 账号，且必须用浏览器完成，我无法代劳。按顺序走：

**第 1 步：创建 Firebase 项目**

1. 打开 <https://console.firebase.google.com/>，用 Google 账号登录
2. 点「Add project / 添加项目」
3. 项目名随便填（例如 `kano-push`）
4. **Google Analytics 可以关掉**——推送用不到，关掉少一堆配置
5. 创建完成

**第 2 步：注册 Android 应用**

1. 项目概览页点 Android 图标（「将 Firebase 添加到您的 Android 应用」）
2. Android 包名填 **`kano.xiaolubao.com`**（必须和 APK 完全一致，签名证书 Sha1 也用下面第 4 步生成的那个）
3. 应用昵称可留空或填 `小鹿包们的宝物`
4. 点「注册应用」→ 下载 `google-services.json`
5. 这个文件放到 `android/app/google-services.json`（**不要提交到 git**，加进 `.gitignore`）
6. 下一步的 SDK 安装引导**跳过**——Flutter 侧我会用原生方式集成，不用它给的 Gradle 插件

**第 3 步：生成服务账号（服务端用）**

1. Firebase 控制台左上角齿轮 → 「项目设置」→ 「服务账号」标签页
2. 点「生成新的私钥」→ 确认，会下载一个 `.json` 文件
3. 这个文件包含私钥，**绝对不能进 git、不能发聊天、不能上传任何地方**
4. 里面有三个字段后面要用：`project_id`、`private_key_id`、`client_email`

**第 4 步：拿到 SHA-256 证书指纹（注册应用时可能需要）**

执行下列命令时按提示输入本机签名配置中的密码。签名密码、密钥库和服务账号都不写入文档或版本库。

```bash
keytool -list -v -keystore android/kano-release.jks -alias kano | grep SHA256
```

把输出的 SHA-256 填进 Firebase 控制台。如果第 2 步没要求填指纹，可以跳过。

**第 5 步：配置服务账号路径**

拿到第 3 步那个 JSON 后，放到本机一个**不会被 git 跟踪**的位置，例如：

```
F:/Huawei/xiaolubao/kano-navi/backend/.secrets/firebase-service-account.json
```

在运行服务的环境中将 `FCM_SERVICE_ACCOUNT` 指向该文件。容器部署用只读挂载，填写容器内路径。启用 Firebase Cloud Messaging API 并给服务账号发送权限。

**华为 Android 配置**。在同一 AGC 项目下添加与 APK 包名、签名匹配的 Android 应用，启用 Push Kit，下载 `agconnect-services.json` 放在 `android/app/`。服务端复用该项目的华为服务账号。客户端配置按应用包名匹配，重新构建后生效。未配置的厂商通道保持关闭，长轮询可独立工作。

---

## 6.1 已定决策的落实

| # | 决策 | 落实位置 |
|---|---|---|
| 2 | 华为 Push Kit 顺手接 | Android 端复用服务端已有的 `push.Client`；设备注册走同一个 `/api/push/device`，`platform=android` 时用华为 token |
| 3 | 内容与鸿蒙端一致 | 见 2.4 节基准线：Android 不自己拼文案、不自己定路由，全部由服务端 `Dispatcher` 统一下发 |

**事件源**（第 3 点展开）：`events` 表是运营手工确认的事件，`bambino.go` 的 `Update` 是爬虫抓到的原始更新。因为要与鸿蒙端一致，而鸿蒙端现在收的就是 `Dispatcher` 从 `bambino.go` 发出的 `Update`，所以 Android 长轮询接口读的 `push_events` 表，**必须由 `Dispatcher` 在分发时写入**——和华为 Push Kit 拿到的是同一批数据，不是两条独立管道。

`events` 表不纳入本次推送范围，避免运营事件混进内容流。

---

## 7. 风险与限制

1. **进程被杀后长轮询必失效**，这是 OS 层事实，无技巧可绕过。兜底只能靠 FCM / 华为 Push Kit。
2. **FCM 国内不可用**（无 GMS），只覆盖海外用户。这与"不排除海外用户"的诉求一致，但不能指望它覆盖国内。
3. **内容类消息属于普通推送**，厂商有每日条数限制。Bambino 用 `maxFanout=8` 限制单批数量，本方案沿用。发得多需要申请重要消息权限。
4. **隐私合规**：FCM token 与设备标识必须在用户同意隐私政策之后采集和上报，启动即初始化会被上架审核打回（侧载不受此限，但仍应遵守）。
5. **保活向导的 ROM 适配是长期维护成本**，系统大版本更新后路径可能变化。
6. **未签名 iOS 包无法使用 APNs**，FCM 在 iOS 上依赖 APNs，因此 iOS 通道暂不可用。

---

## 8. 实施顺序（决策后）

```
第 1 步  服务端：事件队列表 + waitEvents 接口（可独立测试）
第 2 步  服务端：FCM HTTP v1 与华为 Android v2 直接下发
第 3 步  客户端：前台服务 + 长轮询（可与第 1 步联调）
第 4 步  客户端：FCM 与华为 SDK、令牌上报、去重和点击路由
第 5 步  客户端：保活向导 + 状态面板
第 6 步  三端联调，真机验证"进程被杀"场景
```

### 8.1 验收方法

- 后端在 `kano-navi/backend` 运行 `go test ./...`，检查设备注册、队列重放、翻译时机、失效令牌清理及三种厂商请求与轮询的文案一致性。厂商接口使用测试响应。
- 客户端在项目根目录运行 `flutter test`，在 `android/` 运行 `gradlew.bat :app:testDebugUnitTest`。本地 JVM 和 SQLite 覆盖游标、消息标识、过滤及失败恢复。
- 真机仅用授权测试设备、隔离测试实例和测试账号。分别在 GMS 与 HMS 可用设备上验证首次拒绝、同意、关闭、分类、语言、通知点击冷启动和热启动。只启用一个厂商通道验证各自直发，再同时开启轮询和厂商通道验证无重复提醒。用同一条测试更新对比鸿蒙的文案、路由和通知覆盖。
- 分别测试断网重连、后台进程被系统回收、重启、应用更新、前台服务超时和强行停止。记录厂商送达和恢复情况。华为需额外区分通知仍保留、已点击、已划掉、轮询先到四种时序。强行停止需手动重开，不能将其作为普通进程回收的测试替代。
