package dev.pocketrig.pocket_rig.widget

import android.content.Context
import androidx.glance.appwidget.updateAll
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.TimeUnit

/**
 * SPEC requirement 7: with the app closed, fetch every host's /api/provider/status about every
 * 15 minutes and write usage_rings_v1 exactly as Flutter would. A host that fails is skipped;
 * when every host fails the stored blob is left alone and the stale rule greys it.
 */
class UsageFetchWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result {
        val prefs = applicationContext.getSharedPreferences(UsageRings.PREFS, Context.MODE_PRIVATE)
        val hosts = UsageRings.parseHosts(prefs.getString(UsageRings.HOSTS_KEY, null))
        if (hosts.isEmpty()) return Result.success()
        val fetched = withContext(Dispatchers.IO) {
            coroutineScope { hosts.map { async { fetch(it) } }.awaitAll() }
        }
        // success, not retry: retry() puts the period on exponential backoff (up to 5 h), so an
        // hour off Tailscale would lag refreshes for hours; the next 15-min period tries again.
        if (fetched.all { it == null }) return Result.success()
        val readings = hosts.zip(fetched) { h, rows -> h to (rows ?: JSONArray()) }
        val json = UsageRings.reduce(readings, System.currentTimeMillis()).toString()
        prefs.edit().putString(UsageRings.KEY, json).commit()
        UsageRingsGlanceWidget().updateAll(applicationContext)
        return Result.success()
    }

    /**
     * The rows [UsageRings.reduce] reads, from one /api/provider/status body: the current login's usage[] windows per provider (what
     * the app's account lines show; mirrors Dart accountReadings), else that provider's own-host hostUsage rows (the last seat to speak).
     */
    private fun currentLoginRows(status: JSONObject): JSONArray {
        val mins = mapOf(300 to "five_hour", 10080 to "weekly")
        val plain = (0 until (status.optJSONArray("hostUsage")?.length() ?: 0))
            .mapNotNull { status.optJSONArray("hostUsage")?.optJSONObject(it) }
            .filter { it.optString("host", "local") == "local" }
        val usage = status.optJSONArray("usage")
        val current = (0 until (usage?.length() ?: 0)).mapNotNull { usage?.optJSONObject(it) }
            .filter { it.optBoolean("latestFromSource", false) && it.optJSONObject("identity") != null && it.optJSONObject("source")?.optString("kind") != "claude_token_probe" }
            .sortedBy { if (it.optJSONObject("identity")?.optString("limitId") == "codex") 0 else 1 }
        val named = LinkedHashMap<String, JSONObject>()
        for (r in current) {
            val provider = r.optString("provider", "")
            if (provider.isEmpty() || named.containsKey(provider)) continue
            val ws = JSONArray()
            val rows = r.optJSONArray("windows")
            for (i in 0 until (rows?.length() ?: 0)) {
                val w = rows!!.optJSONObject(i) ?: continue
                val name = mins[w.optInt("durationMins", -1)] ?: continue
                val used = w.opt("usedPercent") as? Number ?: continue
                val resetsAt = w.optString("resetsAt", ""); val observed = w.optString("observedAt", "")
                try { UsageRings.parseIso(resetsAt); UsageRings.parseIso(observed) } catch (e: Exception) { continue }
                ws.put(JSONObject().put("window", name).put("usedPercent", used).put("resetsAt", resetsAt).put("asOf", observed))
            }
            if (ws.length() > 0) named[provider] = JSONObject().put("host", "local").put("provider", provider).put("windows", ws)
        }
        val out = JSONArray()
        plain.filter { !named.containsKey(it.optString("provider")) }.forEach { out.put(it) }
        named.values.forEach { out.put(it) }
        return out
    }

    /** The daemon's hostUsage[] or null when the host did not answer in time. */
    private fun fetch(host: FetchHost): JSONArray? = try {
        val conn = URL("${host.daemonBase.trimEnd('/')}/api/provider/status").openConnection() as HttpURLConnection
        conn.connectTimeout = TIMEOUT_MS
        conn.readTimeout = TIMEOUT_MS
        try {
            if (conn.responseCode >= 400) null
            else currentLoginRows(JSONObject(conn.inputStream.bufferedReader().readText()))
        } finally {
            conn.disconnect()
        }
    } catch (e: Exception) {
        null
    }

    companion object {
        private const val NAME = "usage_rings_fetch"
        private const val TIMEOUT_MS = 8_000

        /** Idempotent: KEEP leaves an already scheduled request in place. */
        fun enqueue(context: Context) {
            val request = PeriodicWorkRequestBuilder<UsageFetchWorker>(15, TimeUnit.MINUTES)
                .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
                .build()
            WorkManager.getInstance(context).enqueueUniquePeriodicWork(NAME, ExistingPeriodicWorkPolicy.KEEP, request)
        }

        fun cancel(context: Context) {
            WorkManager.getInstance(context).cancelUniqueWork(NAME)
        }
    }
}
