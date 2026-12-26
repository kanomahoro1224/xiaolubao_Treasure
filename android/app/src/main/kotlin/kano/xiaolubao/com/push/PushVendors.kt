package kano.xiaolubao.com.push

import android.os.Build
import android.os.Bundle
import androidx.core.content.edit
import com.google.firebase.FirebaseApp
import com.google.firebase.FirebaseOptions
import com.google.firebase.messaging.FirebaseMessaging
import com.google.firebase.messaging.FirebaseMessagingService
import com.huawei.agconnect.AGConnectInstance
import com.huawei.agconnect.AGConnectOptionsBuilder
import com.huawei.hms.aaid.HmsInstanceId
import com.huawei.hms.push.HmsMessageService
import com.huawei.hms.push.HmsMessaging
import kano.xiaolubao.com.BuildConfig
import org.json.JSONObject
import kotlin.concurrent.thread

internal fun allowsHuaweiPush(manufacturer: String): Boolean =
    manufacturer.equals("Huawei", ignoreCase = true)

internal class PushVendors(private val engine: KanoPush) {
    val huaweiAllowed = allowsHuaweiPush(Build.MANUFACTURER)
    private var firebase: FirebaseMessaging? = null
    private var huaweiReady = false

    private fun status(name: String, value: String) {
        engine.prefs.edit { putString(name, if (engine.enabled) value else "off") }
        engine.emit()
    }

    fun unconfigured() {
        status("fcmStatus", "unconfigured")
        status("hmsStatus", "unconfigured")
    }

    fun initialize() {
        if (!engine.vendorEnabled) return
        if (BuildConfig.HMS_APP_ID.isBlank()) {
            status("hmsStatus", "unconfigured")
        } else if (!huaweiAllowed) {
            status("hmsStatus", "unavailable")
        } else if (!huaweiReady) {
            try {
                val options = AGConnectOptionsBuilder().setAppId(BuildConfig.HMS_APP_ID)
                if (BuildConfig.HMS_CP_ID.isNotBlank()) options.setCPId(BuildConfig.HMS_CP_ID)
                if (BuildConfig.HMS_PROJECT.isNotBlank()) options.setCustomValue("client/project_id", BuildConfig.HMS_PROJECT)
                AGConnectInstance.initialize(engine.app, options)
                huaweiReady = true
            } catch (_: Exception) {
                status("hmsStatus", "unavailable")
            }
        }
        if (firebase != null) return
        if (listOf(BuildConfig.FCM_APP_ID, BuildConfig.FCM_API_KEY, BuildConfig.FCM_PROJECT,
                BuildConfig.FCM_SENDER).any { it.isBlank() }) {
            status("fcmStatus", "unconfigured")
            return
        }
        try {
            val app = engine.app
            if (FirebaseApp.getApps(app).none { it.name == FirebaseApp.DEFAULT_APP_NAME }) {
                FirebaseApp.initializeApp(app, FirebaseOptions.Builder()
                    .setApplicationId(BuildConfig.FCM_APP_ID)
                    .setApiKey(BuildConfig.FCM_API_KEY)
                    .setProjectId(BuildConfig.FCM_PROJECT)
                    .setGcmSenderId(BuildConfig.FCM_SENDER).build())
            }
            firebase = FirebaseMessaging.getInstance()
        } catch (_: Exception) {
            status("fcmStatus", "unavailable")
        }
    }

    fun refresh() {
        initialize()
        firebase?.let { sdk ->
            status("fcmStatus", "registering")
            try {
                sdk.isAutoInitEnabled = true
                sdk.token.addOnCompleteListener { result ->
                    if (result.isSuccessful) onToken("fcmToken", result.result)
                    else status("fcmStatus", "unavailable")
                }
            } catch (_: Exception) {
                status("fcmStatus", "unavailable")
            }
        }
        if (!huaweiReady) return
        status("hmsStatus", "registering")
        thread(name = "kano-hms-token") {
            try {
                val token = HmsInstanceId.getInstance(engine.app).getToken(BuildConfig.HMS_APP_ID, "HCM")
                // Some HMS versions deliver the token only via onNewToken.
                if (!token.isNullOrBlank()) onToken("token", token)
            } catch (_: Exception) {
                status("hmsStatus", "unavailable")
            }
        }
    }

    fun onToken(key: String, token: String?) {
        if (!engine.vendorEnabled || token.isNullOrBlank()) return
        if (key == "token" && !huaweiAllowed) return
        engine.token(key, token)
        if (key == "token") {
            huaweiNotifications(true)
        } else {
            status("fcmStatus", "ready")
        }
    }

    // Huawei can display background notifications without an app callback.
    // Also switch off that path while an offline server unsubscribe is pending.
    private fun huaweiNotifications(on: Boolean) {
        if (!huaweiReady) return
        try {
            val hms = HmsMessaging.getInstance(engine.app)
            val task = if (on) hms.turnOnPush() else hms.turnOffPush()
            task.addOnCompleteListener {
                if (on && engine.vendorEnabled) status("hmsStatus", if (it.isSuccessful) "ready" else "unavailable")
            }
        } catch (_: Exception) {
            if (on) status("hmsStatus", "unavailable")
        }
    }

    fun disable() {
        firebase?.isAutoInitEnabled = false
        huaweiNotifications(false)
        status("fcmStatus", "off")
        status("hmsStatus", "off")
    }
}

class FcmMessagingService : FirebaseMessagingService() {
    override fun onNewToken(token: String) = push.vendors.onToken("fcmToken", token)

    override fun onMessageReceived(message: com.google.firebase.messaging.RemoteMessage) {
        if (!push.vendorEnabled || !push.allowed) return
        try {
            push.receive(JSONObject(message.data))
        } catch (_: Exception) {
            push.state("retry", "delivery")
        }
    }
}

class HmsPushService : HmsMessageService() {
    override fun onNewToken(token: String?, bundle: Bundle?) = push.vendors.onToken("token", token)

    override fun onNewToken(token: String?) = push.vendors.onToken("token", token)

    override fun onMessageReceived(message: com.huawei.hms.push.RemoteMessage) {
        if (!push.vendorEnabled || !push.vendors.huaweiAllowed || !push.allowed) return
        try {
            push.receive(JSONObject(message.data))
        } catch (_: Exception) {
            push.state("retry", "delivery")
        }
    }
}
