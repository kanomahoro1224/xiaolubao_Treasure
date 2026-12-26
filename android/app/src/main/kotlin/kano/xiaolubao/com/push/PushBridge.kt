package kano.xiaolubao.com.push

import android.app.Activity
import android.content.Intent
import android.os.Build
import android.provider.Settings
import androidx.core.net.toUri
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

internal class PushBridge(private val activity: Activity) : EventChannel.StreamHandler {
    private val engine get() = activity.push
    private var pendingRoute: String? = null
    private var channel: EventChannel? = null
    private var methods: MethodChannel? = null

    fun attach(messenger: BinaryMessenger) {
        open(activity.intent)
        channel = EventChannel(messenger, "kano/push/events").also { it.setStreamHandler(this) }
        methods = MethodChannel(messenger, "kano/push").also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "registerPush", "setCategoryEnabled" ->
                        result.success(engine.configure(call.arguments as Map<*, *>))
                    "status" -> result.success(engine.status())
                    "settings" -> result.success(settings(call.arguments as String))
                    else -> result.notImplemented()
                }
            }
        }
    }

    fun detach() {
        engine.events = null
        channel?.setStreamHandler(null)
        methods?.setMethodCallHandler(null)
    }

    fun open(intent: Intent) {
        val route = intent.getStringExtra(PUSH_ROUTE) ?: intent.getStringExtra("route") ?: return
        if (route != "recent" && route != "feed" && !route.startsWith("feed:")) return
        if (intent.hasExtra(PUSH_ROUTE)) {
            intent.removeExtra(PUSH_ROUTE)
        } else {
            // HMS click_action.type=3 passes message.data as launcher extras.
            val id = intent.getStringExtra("event_id") ?: return
            intent.removeExtra("route")
            intent.removeExtra("event_id")
            engine.huaweiOpened(id)
        }
        pendingRoute = route
        sendRoute()
    }

    private fun sendRoute() {
        val sink = engine.events ?: return
        val route = pendingRoute ?: return
        sink.success(mapOf("route" to route))
        pendingRoute = null
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        engine.events = events
        engine.emit()
        sendRoute()
    }

    override fun onCancel(arguments: Any?) {
        engine.events = null
    }

    fun resume() {
        engine.foreground = true
        if (engine.allowed) {
            PushReceiverService.start(activity)
        } else if (engine.running) {
            activity.stopService(Intent(activity, PushReceiverService::class.java))
            engine.state("stopped", "permission")
        }
        if (engine.pending || engine.unsubscribing) engine.retryRegistration()
        engine.emit()
    }

    fun pause() {
        engine.foreground = false
    }

    private fun settings(kind: String): Boolean {
        val uri = "package:${activity.packageName}".toUri()
        val details = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, uri)
        val target = when {
            kind == "battery" -> Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, uri)
            kind == "service" && Build.VERSION.SDK_INT >= 26 -> {
                activity.createPushChannels()
                Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                    .putExtra(Settings.EXTRA_APP_PACKAGE, activity.packageName)
                    .putExtra(Settings.EXTRA_CHANNEL_ID, SERVICE_CHANNEL)
            }
            kind == "notifications" && Build.VERSION.SDK_INT >= 26 ->
                Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                    .putExtra(Settings.EXTRA_APP_PACKAGE, activity.packageName)
            else -> details
        }
        return runCatching { activity.startActivity(target) }
            .recoverCatching { activity.startActivity(details) }.isSuccess
    }
}
