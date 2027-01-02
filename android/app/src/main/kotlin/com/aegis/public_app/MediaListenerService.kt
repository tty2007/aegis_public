package com.aegis.public_app

import android.content.ComponentName
import android.content.Context
import android.media.MediaMetadata
import android.media.session.MediaController
import android.media.session.MediaSessionManager
import android.media.session.PlaybackState
import android.provider.Settings
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification

/**
 * 轻量媒体会话监听服务：
 * 严格白名单仅读取 QQ音乐 / 网易云音乐 / 汽水音乐 的正在播放曲目与状态，
 * 不读取、不上报任何其他应用通知内容。
 */
class MediaListenerService : NotificationListenerService() {

    companion object {
        private val ALLOWED_PACKAGES = mapOf(
            "com.tencent.qqmusic" to "QQ音乐",
            "com.netease.cloudmusic" to "网易云音乐",
            "com.luna.music" to "汽水音乐",
        )

        @Volatile
        private var instance: MediaListenerService? = null

        @Volatile
        private var lastSignature: String = ""

        @Volatile
        var onTrackChanged: ((Map<String, Any?>?) -> Unit)? = null

        fun isPermissionGranted(context: Context): Boolean {
            val flat = Settings.Secure.getString(
                context.contentResolver,
                "enabled_notification_listeners"
            ) ?: return false
            val target = ComponentName(context, MediaListenerService::class.java).flattenToString()
            return flat.split(":").any { it.equals(target, ignoreCase = true) }
        }

        fun queryCurrentTrack(context: Context): Map<String, Any?>? {
            if (!isPermissionGranted(context)) return null
            return try {
                val manager = context.getSystemService(Context.MEDIA_SESSION_SERVICE) as MediaSessionManager
                val component = ComponentName(context, MediaListenerService::class.java)
                val controllers = manager.getActiveSessions(component)
                pickBestTrack(controllers)
            } catch (_: SecurityException) {
                null
            } catch (_: Exception) {
                null
            }
        }

        private fun pickBestTrack(controllers: List<MediaController>): Map<String, Any?>? {
            var fallbackPaused: Map<String, Any?>? = null
            for (c in controllers) {
                val pkg = c.packageName ?: continue
                val appName = ALLOWED_PACKAGES[pkg] ?: continue
                val meta = c.metadata ?: continue
                val title = (meta.getString(MediaMetadata.METADATA_KEY_TITLE)
                    ?: meta.getString(MediaMetadata.METADATA_KEY_DISPLAY_TITLE)
                    ?: "").trim()
                if (title.isEmpty()) continue
                val artist = (meta.getString(MediaMetadata.METADATA_KEY_ARTIST)
                    ?: meta.getString(MediaMetadata.METADATA_KEY_ALBUM_ARTIST)
                    ?: meta.getString(MediaMetadata.METADATA_KEY_AUTHOR)
                    ?: "").trim()
                val state = c.playbackState?.state
                val isPlaying = state == PlaybackState.STATE_PLAYING ||
                    state == PlaybackState.STATE_BUFFERING

                val track = mapOf<String, Any?>(
                    "title" to title,
                    "artist" to artist,
                    "appName" to appName,
                    "packageName" to pkg,
                    "isPlaying" to isPlaying,
                    "updatedAt" to System.currentTimeMillis(),
                )
                if (isPlaying) return track
                if (fallbackPaused == null) fallbackPaused = track
            }
            return fallbackPaused
        }

        fun refreshAndEmit(context: Context) {
            val track = queryCurrentTrack(context)
            val sig = if (track == null) {
                ""
            } else {
                "${track["packageName"]}|${track["title"]}|${track["artist"]}|${track["isPlaying"]}"
            }
            if (sig != lastSignature) {
                lastSignature = sig
                onTrackChanged?.invoke(track)
            }
        }
    }

    private var sessionManager: MediaSessionManager? = null
    private val sessionsListener =
        MediaSessionManager.OnActiveSessionsChangedListener { controllers ->
            registerControllerCallbacks(controllers ?: emptyList())
            emitFromControllers(controllers ?: emptyList())
        }

    private val activeCallbacks = mutableMapOf<MediaController, MediaController.Callback>()

    override fun onListenerConnected() {
        super.onListenerConnected()
        instance = this
        try {
            val component = ComponentName(this, MediaListenerService::class.java)
            sessionManager = getSystemService(Context.MEDIA_SESSION_SERVICE) as MediaSessionManager
            sessionManager?.addOnActiveSessionsChangedListener(sessionsListener, component)
            val current = sessionManager?.getActiveSessions(component) ?: emptyList()
            registerControllerCallbacks(current)
            emitFromControllers(current)
        } catch (_: Exception) {
        }
    }

    override fun onListenerDisconnected() {
        clearCallbacks()
        try {
            sessionManager?.removeOnActiveSessionsChangedListener(sessionsListener)
        } catch (_: Exception) {
        }
        sessionManager = null
        if (instance === this) instance = null
        super.onListenerDisconnected()
    }

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        val pkg = sbn?.packageName ?: return
        if (ALLOWED_PACKAGES.containsKey(pkg)) {
            refreshAndEmit(this)
        }
    }

    override fun onNotificationRemoved(sbn: StatusBarNotification?) {
        val pkg = sbn?.packageName ?: return
        if (ALLOWED_PACKAGES.containsKey(pkg)) {
            refreshAndEmit(this)
        }
    }

    private fun registerControllerCallbacks(controllers: List<MediaController>) {
        clearCallbacks()
        for (c in controllers) {
            if (!ALLOWED_PACKAGES.containsKey(c.packageName)) continue
            val cb = object : MediaController.Callback() {
                override fun onMetadataChanged(metadata: MediaMetadata?) {
                    refreshAndEmit(this@MediaListenerService)
                }

                override fun onPlaybackStateChanged(state: PlaybackState?) {
                    refreshAndEmit(this@MediaListenerService)
                }
            }
            try {
                c.registerCallback(cb)
                activeCallbacks[c] = cb
            } catch (_: Exception) {
            }
        }
    }

    private fun clearCallbacks() {
        for ((controller, cb) in activeCallbacks) {
            try {
                controller.unregisterCallback(cb)
            } catch (_: Exception) {
            }
        }
        activeCallbacks.clear()
    }

    private fun emitFromControllers(controllers: List<MediaController>) {
        val track = pickBestTrack(controllers)
        val sig = if (track == null) {
            ""
        } else {
            "${track["packageName"]}|${track["title"]}|${track["artist"]}|${track["isPlaying"]}"
        }
        if (sig != lastSignature) {
            lastSignature = sig
            onTrackChanged?.invoke(track)
        }
    }
}
