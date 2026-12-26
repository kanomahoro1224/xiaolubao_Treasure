package kano.xiaolubao.com.push

import android.app.Application
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.UserManager
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.edit
import io.flutter.plugin.common.EventChannel
import kano.xiaolubao.com.BuildConfig
import okhttp3.Call
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONObject
import java.io.IOException
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.Future
import java.util.concurrent.TimeUnit

class KanoApplication : Application() {
    internal val push by lazy { KanoPush(this) }

    override fun onCreate() {
        super.onCreate()
        if (Build.VERSION.SDK_INT >= 28 && getProcessName() != packageName) return
        if (!getSystemService(UserManager::class.java).isUserUnlocked) return
        // A vendor may start the process without an Activity or Flutter engine.
        if (push.vendorEnabled) push.vendors.initialize()
    }
}

internal val Context.push: KanoPush
    get() = (applicationContext as KanoApplication).push

internal class KanoPush(val app: Context) {
    val prefs = app.getSharedPreferences("kano_push", Context.MODE_PRIVATE)
    val vendors by lazy { PushVendors(this) }
    private val inbox by lazy { PushInbox(app) }
    private val main = Handler(Looper.getMainLooper())
    private val uploader = Executors.newSingleThreadExecutor()
    private val opening = ConcurrentHashMap.newKeySet<String>()
    private var upload: Future<*>? = null
    private val network = OkHttpClient.Builder()
        .followRedirects(false).followSslRedirects(false)
        .connectTimeout(10, TimeUnit.SECONDS)
        .readTimeout(35, TimeUnit.SECONDS)
        .callTimeout(45, TimeUnit.SECONDS)
        .build()

    val enabled get() = prefs.getBoolean("enabled", false)
    val vendorEnabled get() = enabled && prefs.getString("base", "")!!.startsWith("https://")
    val pending get() = prefs.getBoolean("pending", false)
    private val stops get() = prefs.getStringSet("stops", null).orEmpty()
    val unsubscribing get() = stops.isNotEmpty()
    val allowed get() = enabled && app.channelEnabled(CONTENT_CHANNEL)
    @Volatile var running = false
    @Volatile var foreground = false
    @Volatile private var current: Call? = null
    private var generation = 0
    var events: EventChannel.EventSink? = null

    fun status(): Map<String, Any> = buildMap {
        put("enabled", enabled)
        put("pending", pending)
        put("unsubscribing", unsubscribing)
        val state = prefs.getString("pushState", "starting")!!
        put("pushState", when {
            !enabled -> "off"
            !running && state == "connected" -> "stopped"
            else -> state
        })
        put("pushConnectedAt", prefs.getLong("pushConnectedAt", 0))
        put("pushLastEventAt", prefs.getLong("pushLastEventAt", 0))
        put("pushLastError", prefs.getString("pushLastError", "").orEmpty())
        put("fcmStatus", prefs.getString("fcmStatus", "off").orEmpty())
        put("hmsStatus", prefs.getString("hmsStatus", "off").orEmpty())
        put("batteryUnrestricted", app.getSystemService(PowerManager::class.java)
            .isIgnoringBatteryOptimizations(app.packageName))
        put("notifications", NotificationManagerCompat.from(app).areNotificationsEnabled())
        put("contentChannel", app.channelEnabled(CONTENT_CHANNEL))
        put("serviceChannel", app.channelEnabled(SERVICE_CHANNEL))
        put("manufacturer", Build.MANUFACTURER)
        for (name in categories) put(name, prefs.getBoolean(name, true))
    }

    fun emit() {
        main.post { events?.success(status()) }
    }

    fun state(value: String, error: String = "") {
        prefs.edit {
            putString("pushState", value)
            putString("pushLastError", error)
            if (value == "connected" && prefs.getString("pushState", "") != value) {
                putLong("pushConnectedAt", System.currentTimeMillis())
            }
        }
        emit()
    }

    private fun endpoint() = pushEndpoint(prefs.getString("base", "").orEmpty(), BuildConfig.DEBUG)

    @Synchronized
    fun configure(args: Map<*, *>): Boolean {
        val on = args["enabled"] == true
        if (!on && !enabled) return true
        val base = prefs.getString("base", "").orEmpty()
        val proposed = if (on) args["base"] as? String ?: return false else base
        val url = pushEndpoint(proposed, BuildConfig.DEBUG) ?: return false
        if (on && (!enabled || base != proposed) && args["consent"] != true) return false
        if (on && !app.channelEnabled(CONTENT_CHANNEL)) return false

        val first = !enabled && on
        val languageChanged = args["locale"] != prefs.getString("locale", null)
        if (on && base != proposed && base.isNotEmpty()) inbox.moveTo(0, reset = true)
        prefs.edit {
            putBoolean("enabled", on)
            putString("base", proposed)
            if (base.isNotEmpty() && (!on || proposed != base)) putStringSet("stops", stops + base)
            if (on) {
                if (!prefs.contains("deviceId")) putString("deviceId", UUID.randomUUID().toString())
                // A startup refresh may race a newer settings page from the poll.
                if (args["refresh"] != true) {
                    for (name in categories) putBoolean(name, args[name] == true)
                }
                putString("locale", args["locale"] as String)
            }
            putBoolean("pending", on)
        }
        changed()
        if (unsubscribing) PushHealthJob.retryWhenOnline(app)
        if (on) {
            app.createPushChannels()
            if (running && languageChanged) {
                app.getSystemService(NotificationManager::class.java).notify(SERVICE_ID, app.serviceNotification())
            }
            if (first || args["refresh"] == true) {
                if (url.isHttps) vendors.refresh()
                else vendors.unconfigured()
            }
            PushKeepAliveReceiver.schedule(app)
            PushReceiverService.start(app)
        } else {
            app.stopService(Intent(app, PushReceiverService::class.java))
            PushKeepAliveReceiver.cancel(app)
            app.remindToReconnect(false)
            vendors.disable()
            state("off")
        }
        return true
    }

    @Synchronized
    fun token(key: String, value: String) {
        if (!vendorEnabled || value.isBlank() || prefs.getString(key, null) == value) return
        prefs.edit {
            putString(key, value)
            putBoolean("pending", true)
        }
        changed()
    }

    private fun changed() {
        generation++
        upload = null
        cancelPoll()
        emit()
        retryRegistration()
    }

    // The UI, token callbacks and poll worker can request the same upload.
    // Only the worker waits for it, and only newer preferences supersede it.
    @Synchronized
    fun retryRegistration(): Future<*>? {
        if (!pending && !unsubscribing) return null
        upload?.takeUnless { it.isDone }?.let { return it }
        val revision = generation
        return uploader.submit {
            try {
                if (pending) register(revision)
            } catch (_: Exception) {
                synchronized(this) {
                    if (revision == generation && enabled) state("retry", "registration")
                }
            }
            // Failed stops belong to their original hosts. Never include the
            // current installation's new tokens or preferences in a retry.
            for (base in stops) {
                if (enabled && base == prefs.getString("base", "")) continue
                runCatching { unsubscribe(base) }
            }
        }.also { upload = it }
    }

    private fun unsubscribe(base: String) {
        val url = pushEndpoint(base, BuildConfig.DEBUG) ?: return
        sendRegistration(url.unsubscribe(prefs.getString("deviceId", "").orEmpty()))
        synchronized(this) { prefs.edit { putStringSet("stops", stops - base) } }
        emit()
    }

    // Serial uploads ensure a slow old token cannot overwrite its replacement.
    private fun register(revision: Int) {
        val server = prefs.getString("base", "").orEmpty()
        // If the same host is enabled again, finish the prior stop first so
        // the server starts at the new subscription boundary.
        if (server in stops) unsubscribe(server)
        val request = synchronized(this) {
            if (revision != generation || !enabled) return
            val base = endpoint() ?: return
            val body = JSONObject()
                .put("deviceId", prefs.getString("deviceId", ""))
                .put("platform", "android").put("appVersion", BuildConfig.VERSION_NAME)
                .put("locale", prefs.getString("locale", "en"))
                .put("enabled", true)
            for (name in categories) body.put(name, prefs.getBoolean(name, true))
            for (key in listOf("token", "fcmToken")) body.put(key, prefs.getString(key, null))
            base.registration(body)
        }
        sendRegistration(request)
        synchronized(this) {
            if (revision != generation) return
            prefs.edit { putBoolean("pending", false) }
            if (enabled && running) state("starting") else emit()
        }
    }

    private fun sendRegistration(request: Request) {
        val call = network.newCall(request)
        call.timeout().timeout(15, TimeUnit.SECONDS)
        call.execute().use { response ->
            if (!response.isSuccessful || !response.json().optBoolean("ok")) throw IOException()
        }
    }

    fun cancelPoll() = current?.cancel()

    // Cover the cold-start race with the first poll without opening SQLite
    // on the UI thread. The database survives the next process restart.
    fun huaweiOpened(id: String) {
        if (!vendorEnabled || id.length !in 1..128 || !opening.add(id)) return
        uploader.execute {
            try {
                inbox.rememberTap(id)
                prefs.edit { putLong("pushLastEventAt", System.currentTimeMillis()) }
                emit()
            } catch (_: Exception) {
                state("retry", "delivery")
            } finally {
                opening.remove(id)
            }
        }
    }

    fun poll() {
        val (revision, call) = synchronized(this) {
            if (!allowed || pending) return
            val base = endpoint() ?: throw IOException()
            val call = network.newCall(base.waitEvents(prefs.getString("deviceId", "").orEmpty(), inbox.since))
            current = call
            generation to call
        }
        try {
            call.execute().use { response ->
                if (response.code == 404 && response.json().optString("error") == "device_unavailable") {
                    synchronized(this) {
                        if (revision == generation) prefs.edit { putBoolean("pending", true) }
                    }
                }
                if (!response.isSuccessful) throw IOException()
                val page = response.json()
                synchronized(this) {
                    if (!allowed || revision != generation || call.isCanceled()) return
                    applyPushPage(page, inbox.since, settings = { values ->
                        prefs.edit { for ((key, value) in values) putBoolean(key, value) }
                    }, deliver = { receive(it, fromPoll = true) }, moveTo = inbox::moveTo)
                    state("connected")
                }
            }
        } catch (e: IOException) {
            if (!call.isCanceled()) throw e
        } finally {
            if (current === call) current = null
        }
    }

    private fun okhttp3.Response.json(): JSONObject {
        val source = body?.source() ?: throw IOException()
        if (source.request(1_048_577)) throw IOException()
        return JSONObject(source.readUtf8())
    }

    @Synchronized
    fun receive(data: JSONObject, fromPoll: Boolean = false) {
        if (!enabled) return
        val category = data.getString("category")
        require(category in categories)
        if (!prefs.getBoolean(category, true)) {
            if (fromPoll) inbox.moveTo(data.getLong("seq"))
            return
        }
        if (inbox.deliver(data, fromPoll, data.getString("event_id") in opening)) {
            prefs.edit { putLong("pushLastEventAt", System.currentTimeMillis()) }
            emit()
        }
    }
}
