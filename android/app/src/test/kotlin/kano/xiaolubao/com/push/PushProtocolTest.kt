package kano.xiaolubao.com.push

import okio.Buffer
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.sql.DriverManager

class PushProtocolTest {
    @Test fun huaweiPushIsEnabledOnlyForHuaweiDevices() {
        assertTrue(allowsHuaweiPush("HUAWEI"))
        assertTrue(allowsHuaweiPush("Huawei"))
        for (manufacturer in listOf("Xiaomi", "Redmi", "POCO", "Honor", "Samsung", "unknown", "")) {
            assertFalse(manufacturer, allowsHuaweiPush(manufacturer))
        }
    }

    private fun page(end: Long, vararg seqs: Long): JSONObject {
        val events = JSONArray()
        for (seq in seqs) {
            val item = JSONObject().put("seq", seq).put("event_id", "evt-$seq")
            events.put(item.put("data", JSONObject(item.toString()).put("seq", seq.toString())))
        }
        return JSONObject().put("seq", end).put("events", events).put("resync", false)
    }

    @Test fun filteredTailIsOnlyAcknowledgedAfterEveryDelivery() {
        var since = 0L
        val received = mutableListOf<Long>()
        val response = page(8, 2, 5)
        fun process(fail: Boolean) {
            applyPushPage(response, 0L, {}, {
                if (fail && it.getLong("seq") == 5L) error("notification denied")
                since = it.getLong("seq")
                received.add(since)
            }, { end, reset -> assertFalse(reset); since = end })
        }
        assertThrows(IllegalStateException::class.java) { process(true) }
        assertEquals(2L, since)
        applyPushPage(page(8, 5), since, {}, { received.add(it.getLong("seq")) }, { end, _ -> since = end })
        assertEquals(listOf(2L, 5L), received)
        assertEquals(8L, since)
    }

    @Test fun invalidCursorOrIdentityCannotSkipMissingRows() {
        val mismatched = page(4, 3)
        mismatched.getJSONArray("events").getJSONObject(0).put("event_id", "different")
        for (response in listOf(page(0), page(3, 1), page(3, 4), mismatched)) {
            assertThrows(IllegalArgumentException::class.java) {
                applyPushPage(response, 1, {}, { fail() }, { _, _ -> fail() })
            }
        }
    }

    @Test fun resyncOnlyClearsOldIdentitiesOnServerRewind() {
        for (head in listOf(9L, 1029L)) {
            val response = page(head).put("resync", true)
            var advanced = false
            applyPushPage(response, 10L, {}, { fail() }, { end, reset ->
                assertEquals(head, end)
                assertEquals(head < 10L, reset)
                advanced = true
            })
            assertTrue(advanced)
        }
    }

    @Test fun directAndPolledCopiesShareTheSqliteLedger() {
        DriverManager.getConnection("jdbc:sqlite::memory:").use { db ->
            db.createStatement().use {
                it.execute("CREATE TABLE seen(event_id TEXT PRIMARY KEY, notify_id INTEGER, seq INTEGER)")
                it.execute("CREATE TABLE cursor(seq INTEGER NOT NULL)")
                it.execute("INSERT INTO cursor VALUES (2)")
                it.execute("INSERT INTO seen VALUES ('direct', 41, 5)")
                it.execute("INSERT INTO seen VALUES ('unsynced', 41, 0)")
            }
            fun duplicate(id: String, notify: Int, seq: Long) = db.prepareStatement(PUSH_DUPLICATE).use {
                it.setString(1, id)
                it.setString(2, notify.toString())
                it.setString(3, seq.toString())
                it.executeQuery().next()
            }
            assertTrue(duplicate("direct", 41, 5))
            assertTrue(duplicate("unsynced", 41, 0))
            assertTrue(duplicate("out-of-order", 41, 4))
            assertTrue(duplicate("already-acknowledged", 99, 1))
            assertFalse(duplicate("next", 41, 6))
            assertFalse(duplicate("unrelated", 99, 3))
            assertFalse(duplicate("queue-failure", 41, 0))
            // Launcher extras can only acknowledge an exact event_id. They
            // must never advance the poll or suppress an unrelated update.
            db.prepareStatement(PUSH_REMEMBER_TAP).use {
                for (id in listOf("opened", "opened", "direct")) {
                    it.setString(1, id)
                    it.executeUpdate()
                }
            }
            assertTrue(duplicate("opened", 99, 8))
            assertTrue(duplicate("out-of-order", 41, 4))
            assertFalse(duplicate("unrelated", 99, 7))
            db.createStatement().executeQuery("SELECT seq FROM cursor").use {
                assertTrue(it.next())
                assertEquals(2L, it.getLong(1))
            }
        }
    }

    @Test fun huaweiShadeMatchDoesNotHideOtherUpdates() {
        val data = JSONObject().put("title", "鹿乃").put("body", "配信開始")
            .put("notifyId", "12").put("event_id", "current")
        assertTrue(matchesPush(data, 12, "鹿乃", "配信開始", null))
        assertFalse(matchesPush(data, 12, "鹿乃", "先週の配信", null))
        assertFalse(matchesPush(data, 11, "鹿乃", "配信開始", null))
        assertFalse(matchesPush(data, 12, "鹿乃", "配信開始", "previous"))
        assertTrue(matchesPush(data, 12, "鹿乃", "…", "current"))
    }

    @Test fun loopbackRequestsInDebugBuildsNeverContainVendorTokens() {
        val local = "http://127.0.0.1:18462"
        assertNull(pushEndpoint(local, false))
        assertNull(pushEndpoint("http://example.invalid", true))
        assertNull(pushEndpoint("https://user@example.invalid", false))
        val body = JSONObject().put("deviceId", "device").put("token", "test").put("fcmToken", "test")
        val remote = pushEndpoint("https://example.invalid/prefix", false)!!
        val buffer = Buffer()
        val off = remote.unsubscribe("device")
        off.body!!.writeTo(buffer)
        val disabled = JSONObject(buffer.readUtf8())
        assertEquals("/prefix/api/push/device", off.url.encodedPath)
        assertEquals("device", disabled.getString("deviceId"))
        assertEquals("android", disabled.getString("platform"))
        assertFalse(disabled.getBoolean("enabled"))
        assertEquals(3, disabled.length())
        val register = remote.registration(body)
        assertEquals("/prefix/api/push/device", register.url.encodedPath)
        register.body!!.writeTo(buffer)
        assertTrue(JSONObject(buffer.readUtf8()).has("fcmToken"))
        val debug = pushEndpoint(local, true)!!
        debug.registration(body).body!!.writeTo(buffer)
        assertEquals(1, JSONObject(buffer.readUtf8()).length())
        val wait = debug.waitEvents("a&b", 3)
        assertEquals("/api/push/events", wait.url.encodedPath)
        assertEquals("a&b", wait.url.queryParameter("deviceId"))
        assertEquals("3", wait.url.queryParameter("since"))
    }
}
