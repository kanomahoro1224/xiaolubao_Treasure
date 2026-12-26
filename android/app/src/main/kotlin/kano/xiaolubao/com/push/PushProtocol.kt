package kano.xiaolubao.com.push

import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONObject

internal val categories = listOf("live", "video", "post")

// Huawei may display a notification without starting the app. Some versions
// expose only the notification ID and rendered text to the owning package.
internal fun matchesPush(
    data: JSONObject, id: Int, title: String?, body: String?, eventId: String?,
): Boolean {
    if (data.getInt("notifyId") != id) return false
    if (eventId != null) return eventId == data.getString("event_id")
    return title == data.getString("title") && body == data.getString("body")
}

// A debug build can talk to a loopback test server. Never send vendor
// credentials over that channel, or carry them in a redirect.
internal fun pushEndpoint(raw: String, debug: Boolean): HttpUrl? = raw.toHttpUrlOrNull()?.takeIf {
    it.username.isEmpty() && it.password.isEmpty() && it.query == null && it.fragment == null &&
        (it.isHttps || (debug && it.host == "127.0.0.1"))
}

internal fun HttpUrl.registration(body: JSONObject): Request {
    if (!isHttps) {
        body.remove("token")
        body.remove("fcmToken")
    }
    return Request.Builder().url(newBuilder().addPathSegments("api/push/device").build())
        .post(body.toString().toRequestBody("application/json".toMediaType())).build()
}

internal fun HttpUrl.unsubscribe(device: String): Request = registration(
    JSONObject().put("deviceId", device).put("platform", "android").put("enabled", false),
)

internal fun HttpUrl.waitEvents(device: String, since: Long): Request = Request.Builder()
    .url(newBuilder().addPathSegments("api/push/events")
        .addQueryParameter("deviceId", device)
        .addQueryParameter("since", since.toString()).build()).build()

// The server may filter rows between deliveries. Each accepted item is
// acknowledged by deliver(), never by a direct vendor callback. A failure
// stops traversal before the trailing, filtered cursor can be recorded.
internal fun applyPushPage(
    page: JSONObject,
    since: Long,
    settings: (Map<String, Boolean>) -> Unit,
    deliver: (JSONObject) -> Unit,
    moveTo: (Long, Boolean) -> Unit,
) {
    val end = page.getLong("seq")
    require(end >= 0)
    val resync = page.getBoolean("resync")
    require(resync || end >= since)
    val events = page.getJSONArray("events")
    page.optJSONObject("settings")?.let { values ->
        settings(categories.associateWith { values.getBoolean(it) })
    }
    if (resync) {
        require(events.length() == 0)
        moveTo(end, end < since)
        return
    }
    var cursor = since
    for (i in 0 until events.length()) {
        val item = events.getJSONObject(i)
        val data = item.getJSONObject("data")
        val seq = item.getLong("seq")
        require(seq > cursor && seq <= end && seq == data.getLong("seq"))
        require(item.getString("event_id") == data.getString("event_id"))
        deliver(data)
        cursor = seq
    }
    if (end > cursor) moveTo(end, false)
}
