package com.mkx.google_music

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import org.json.JSONArray
import java.io.BufferedReader
import java.io.InputStreamReader
import java.net.HttpURLConnection
import java.net.URL
import kotlin.concurrent.thread

/**
 * Background JobService that periodically queries the public GitHub Releases API
 * to discover new Google Music APK releases and displays an actionable system push notification.
 */
class UpdateCheckJobService : JobService() {
    companion object {
        const val JOB_ID = 8801
        const val UPDATE_CHANNEL_ID = "google_music_updates"
        const val NOTIFICATION_ID = 8802
        const val PREFS_NAME = "google_music_update_prefs"
        const val KEY_INCLUDE_BETA = "include_beta_channel"
        const val KEY_LAST_NOTIFIED = "last_notified_version"
        const val ACTION_APP_UPDATE_DOWNLOAD = "com.mkx.google_music.ACTION_APP_UPDATE_DOWNLOAD"

        /**
         * Saves whether the user accepts beta channel update notifications alongside stable releases.
         */
        fun saveIncludeBetaPreference(context: Context, includeBeta: Boolean) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val prev = if (prefs.contains(KEY_INCLUDE_BETA)) prefs.getBoolean(KEY_INCLUDE_BETA, false) else null
            prefs.edit().putBoolean(KEY_INCLUDE_BETA, includeBeta).apply()
            if (prev != null && prev != includeBeta) {
                prefs.edit().remove(KEY_LAST_NOTIFIED).apply()
            }
        }

        /**
         * Schedules a periodic background check (runs every ~12 hours when device has network).
         */
        fun schedulePeriodicCheck(context: Context) {
            val scheduler = context.getSystemService(Context.JOB_SCHEDULER_SERVICE) as? JobScheduler ?: return
            val component = ComponentName(context, UpdateCheckJobService::class.java)

            val builder = JobInfo.Builder(JOB_ID, component)
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .setPeriodic(12 * 60 * 60 * 1000L) // 12 hours
                .setPersisted(true)

            try {
                scheduler.schedule(builder.build())
            } catch (_: Exception) {
                // If setPersisted is rejected due to boot permission, schedule non-persisted
                val fallback = JobInfo.Builder(JOB_ID, component)
                    .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                    .setPeriodic(12 * 60 * 60 * 1000L)
                scheduler.schedule(fallback.build())
            }
        }

        /**
         * Displays an actionable system update notification with expandable What's Changed notes.
         */
        fun showNotificationDirect(
            context: Context,
            version: String,
            title: String,
            changelog: String = ""
        ) {
            val notificationManager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val channel = NotificationChannel(
                    UPDATE_CHANNEL_ID,
                    "App Updates",
                    NotificationManager.IMPORTANCE_HIGH
                ).apply {
                    description = "Notifications when a new Google Music version is released"
                    setShowBadge(true)
                    enableVibration(true)
                }
                notificationManager.createNotificationChannel(channel)
            }

            val pendingFlags = PendingIntent.FLAG_UPDATE_CURRENT or
                (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0)

            val contentIntent = Intent(context, MainActivity::class.java).apply {
                action = Intent.ACTION_VIEW
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                putExtra("route", "app_update")
                putExtra("update_version", version)
            }

            val pendingIntent = PendingIntent.getActivity(
                context,
                NOTIFICATION_ID,
                contentIntent,
                pendingFlags
            )

            val downloadIntent = Intent(context, MainActivity::class.java).apply {
                action = ACTION_APP_UPDATE_DOWNLOAD
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                putExtra("route", "app_update_download")
                putExtra("update_version", version)
            }

            val downloadPendingIntent = PendingIntent.getActivity(
                context,
                NOTIFICATION_ID + 1,
                downloadIntent,
                pendingFlags
            )

            val cleanVer = version.replace(Regex("^[vV]"), "")
            val formattedNotes = formatChangelogForNotification(changelog)
            val builder = NotificationCompat.Builder(context, UPDATE_CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_download_notification)
                .setColor(0xFFFF4E4E.toInt())
                .setContentTitle("Update Available")
                .setContentText("Google Music $cleanVer is now available")
                .setAutoCancel(true)
                .setOnlyAlertOnce(true)
                .setContentIntent(pendingIntent)
                .addAction(0, "DOWNLOAD", downloadPendingIntent)
                .setPriority(NotificationCompat.PRIORITY_HIGH)

            if (formattedNotes.isNotEmpty()) {
                builder.setStyle(
                    NotificationCompat.BigTextStyle()
                        .setBigContentTitle("What's Changed • $cleanVer")
                        .bigText(formattedNotes)
                        .setSummaryText("Google Music $cleanVer")
                )
            }

            notificationManager.notify(NOTIFICATION_ID, builder.build())
        }

        private fun formatChangelogForNotification(raw: String): String {
            if (raw.isBlank()) return ""
            return raw
                .lineSequence()
                .map { line ->
                    var cleaned = line.trim()
                    cleaned = cleaned.replace(Regex("^#{1,6}\\s*"), "")
                    cleaned = cleaned.replace(Regex("^[-*]\\s+"), "• ")
                    cleaned = cleaned.replace("**", "").replace("__", "").replace("`", "")
                    cleaned = cleaned.trim()
                    if (cleaned.length > 72) {
                        val colonIdx = cleaned.indexOf(':')
                        if (colonIdx in 4..45) {
                            cleaned = cleaned.substring(0, colonIdx).trim()
                        } else {
                            cleaned = cleaned.substring(0, 69).trimEnd() + "..."
                        }
                    }
                    cleaned
                }
                .filter { it.isNotEmpty() && !it.equals("what's changed", ignoreCase = true) }
                .take(6)
                .joinToString("\n")
        }
    }

    override fun onStartJob(params: JobParameters?): Boolean {
        thread {
            try {
                checkForNewRelease(applicationContext)
            } catch (_: Exception) {
                // Ignore transient network errors
            } finally {
                jobFinished(params, false)
            }
        }
        return true
    }

    override fun onStopJob(params: JobParameters?): Boolean {
        return true
    }

    private fun checkForNewRelease(context: Context) {
        val currentVersion = try {
            val pInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                context.packageManager.getPackageInfo(context.packageName, PackageManager.PackageInfoFlags.of(0))
            } else {
                @Suppress("DEPRECATION")
                context.packageManager.getPackageInfo(context.packageName, 0)
            }
            pInfo.versionName ?: "1.0.0"
        } catch (_: Exception) {
            "1.0.0"
        }

        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val defaultBeta = currentVersion.lowercase().contains("beta")
        val includeBeta = prefs.getBoolean(KEY_INCLUDE_BETA, defaultBeta)

        val url = URL("https://api.github.com/repos/Manikants98/google_music/releases")
        val conn = url.openConnection() as HttpURLConnection
        conn.requestMethod = "GET"
        conn.setRequestProperty("Accept", "application/vnd.github.v3+json")
        conn.setRequestProperty("User-Agent", "GoogleMusic-UpdateChecker")
        conn.connectTimeout = 10000
        conn.readTimeout = 10000

        if (conn.responseCode == 200) {
            val reader = BufferedReader(InputStreamReader(conn.inputStream))
            val sb = StringBuilder()
            var line: String? = reader.readLine()
            while (line != null) {
                sb.append(line)
                line = reader.readLine()
            }
            reader.close()

            val releases = JSONArray(sb.toString())
            var bestTag: String? = null
            var bestTitle: String = ""
            var bestBody: String = ""

            for (i in 0 until releases.length()) {
                val rel = releases.getJSONObject(i)
                val tagName = rel.optString("tag_name", "")
                if (tagName.isEmpty()) continue

                val isPrerelease = rel.optBoolean("prerelease", false) ||
                    tagName.lowercase().contains("beta")

                if (!includeBeta && isPrerelease) {
                    continue
                }

                val assets = rel.optJSONArray("assets") ?: JSONArray()
                var hasApk = false
                for (j in 0 until assets.length()) {
                    val asset = assets.getJSONObject(j)
                    val name = asset.optString("name", "").lowercase()
                    if (name.endsWith(".apk")) {
                        hasApk = true
                        break
                    }
                }

                if (hasApk && isNewerVersion(tagName, bestTag ?: currentVersion)) {
                    bestTag = tagName
                    bestTitle = rel.optString("name", tagName)
                    bestBody = rel.optString("body", "")
                }
            }

            if (bestTag != null) {
                val lastNotified = prefs.getString(KEY_LAST_NOTIFIED, null)
                if (lastNotified != bestTag) {
                    showNotificationDirect(context, bestTag, bestTitle, bestBody)
                    prefs.edit().putString(KEY_LAST_NOTIFIED, bestTag).apply()
                }
            }
        }
    }

    private fun isNewerVersion(newTag: String, currentVer: String): Boolean {
        val clean1 = newTag.replace(Regex("^[vV]"), "").split("+").first().trim()
        val clean2 = currentVer.replace(Regex("^[vV]"), "").split("+").first().trim()

        val base1 = clean1.split("-").first()
        val base2 = clean2.split("-").first()

        val p1 = base1.split(".").map { it.toIntOrNull() ?: 0 }
        val p2 = base2.split(".").map { it.toIntOrNull() ?: 0 }

        val maxLen = maxOf(p1.size, p2.size)
        for (i in 0 until maxLen) {
            val v1 = if (i < p1.size) p1[i] else 0
            val v2 = if (i < p2.size) p2[i] else 0
            if (v1 > v2) return true
            if (v1 < v2) return false
        }

        if (clean1 != clean2) {
            val hasPre1 = clean1.contains("-")
            val hasPre2 = clean2.contains("-")
            if (!hasPre1 && hasPre2) return true
            if (hasPre1 && !hasPre2) return false

            val pre1Parts = clean1.substringAfter("-", "").split(".")
            val pre2Parts = clean2.substringAfter("-", "").split(".")
            val maxPreLen = maxOf(pre1Parts.size, pre2Parts.size)
            for (i in 0 until maxPreLen) {
                val s1 = pre1Parts.getOrNull(i) ?: ""
                val s2 = pre2Parts.getOrNull(i) ?: ""
                val n1 = s1.toIntOrNull()
                val n2 = s2.toIntOrNull()
                if (n1 != null && n2 != null) {
                    if (n1 != n2) return n1 > n2
                } else {
                    val cmp = s1.compareTo(s2)
                    if (cmp != 0) return cmp > 0
                }
            }
        }
        return false
    }
}
