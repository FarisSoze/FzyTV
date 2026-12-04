package com.fzytv.fzytv

import android.content.Context
import android.content.Intent
import android.net.wifi.WifiManager
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import androidx.mediarouter.media.MediaRouteSelector
import androidx.mediarouter.media.MediaRouter
import com.google.android.gms.cast.CastMediaControlIntent
import com.google.android.gms.cast.HlsSegmentFormat
import com.google.android.gms.cast.HlsVideoSegmentFormat
import com.google.android.gms.cast.MediaInfo
import com.google.android.gms.cast.MediaLoadRequestData
import com.google.android.gms.cast.MediaMetadata
import com.google.android.gms.cast.MediaStatus
import com.google.android.gms.cast.framework.CastContext
import com.google.android.gms.cast.framework.CastOptions
import com.google.android.gms.cast.framework.CastSession
import com.google.android.gms.cast.framework.OptionsProvider
import com.google.android.gms.cast.framework.SessionManagerListener
import com.google.android.gms.cast.framework.SessionProvider
import com.google.android.gms.cast.framework.media.RemoteMediaClient
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/** Google Cast settings: the Default Media Receiver plays HLS / MP4 URLs; no custom receiver app is needed. */
class CastOptionsProvider : OptionsProvider {
    override fun getCastOptions(context: Context): CastOptions = CastOptions.Builder()
        .setReceiverApplicationId(CastMediaControlIntent.DEFAULT_MEDIA_RECEIVER_APPLICATION_ID)
        .setStopReceiverApplicationWhenEndingSession(true)
        .build()

    override fun getAdditionalSessionProviders(context: Context): List<SessionProvider>? = null
}

/**
 * Channel `fzytv/cast` (Android phone): Google Cast discovery and control, plus the helpers DLNA needs
 * (multicast lock for SSDP, Wi-Fi lock while the phone relays the stream) and the system screen mirroring settings.
 */
class CastBridge(private val context: Context, engine: FlutterEngine) {
    private val channel = MethodChannel(engine.dartExecutor.binaryMessenger, "fzytv/cast")
    private val main = Handler(Looper.getMainLooper())
    private val cast: CastContext? = try {
        @Suppress("DEPRECATION")
        CastContext.getSharedInstance(context)
    } catch (e: Exception) {
        null // no Google Play services: Chromecast is unavailable, DLNA still works
    }
    private val router: MediaRouter? = if (cast != null) MediaRouter.getInstance(context) else null
    private val selector = MediaRouteSelector.Builder()
        .addControlCategory(CastMediaControlIntent.categoryForCast(CastMediaControlIntent.DEFAULT_MEDIA_RECEIVER_APPLICATION_ID))
        .build()
    private var discovering = false
    private var multicast: WifiManager.MulticastLock? = null
    private var receiverMulticast: WifiManager.MulticastLock? = null
    private var wifiLock: WifiManager.WifiLock? = null

    /** A load waiting for its Cast session to start. */
    private var pending: Pair<Map<String, Any?>, MethodChannel.Result>? = null
    private var pendingTimeout: Runnable? = null

    private val routes = object : MediaRouter.Callback() {
        override fun onRouteAdded(r: MediaRouter, route: MediaRouter.RouteInfo) = report(route)
        override fun onRouteChanged(r: MediaRouter, route: MediaRouter.RouteInfo) = report(route)
        override fun onRouteRemoved(r: MediaRouter, route: MediaRouter.RouteInfo) {
            channel.invokeMethod("routeRemoved", mapOf("id" to route.id))
        }
    }

    private val sessions = object : SessionManagerListener<CastSession> {
        override fun onSessionStarted(s: CastSession, id: String) = loadPending(s)
        override fun onSessionResumed(s: CastSession, wasSuspended: Boolean) = loadPending(s)
        override fun onSessionStartFailed(s: CastSession, error: Int) = failPending("تعذّر الاتصال بجهاز Chromecast (رمز $error).")
        override fun onSessionResumeFailed(s: CastSession, error: Int) = failPending("تعذّر الاتصال بجهاز Chromecast (رمز $error).")
        override fun onSessionEnded(s: CastSession, error: Int) {
            failPending("انقطع الاتصال بجهاز Chromecast.")
            channel.invokeMethod("sessionEnded", null)
        }
        override fun onSessionStarting(s: CastSession) {}
        override fun onSessionEnding(s: CastSession) {}
        override fun onSessionResuming(s: CastSession, id: String) {}
        override fun onSessionSuspended(s: CastSession, reason: Int) {}
    }

    private val mediaCallback = object : RemoteMediaClient.Callback() {
        override fun onStatusUpdated() {
            val c = client() ?: return
            val state = when (c.playerState) {
                MediaStatus.PLAYER_STATE_PLAYING -> "playing"
                MediaStatus.PLAYER_STATE_BUFFERING, MediaStatus.PLAYER_STATE_LOADING -> "buffering"
                MediaStatus.PLAYER_STATE_PAUSED -> "paused"
                MediaStatus.PLAYER_STATE_IDLE -> if (c.idleReason == MediaStatus.IDLE_REASON_ERROR) "error" else "idle"
                else -> "idle"
            }
            channel.invokeMethod("playerState", mapOf("state" to state))
        }
    }

    init {
        cast?.sessionManager?.addSessionManagerListener(sessions, CastSession::class.java)
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "startDiscovery" -> { startDiscovery(); result.success(cast != null) }
                "stopDiscovery" -> { stopDiscovery(); result.success(null) }
                "load" -> load(call.arguments as Map<String, Any?>, result)
                "play" -> { client()?.play(); result.success(null) }
                "pause" -> { client()?.pause(); result.success(null) }
                "disconnect" -> {
                    client()?.stop()
                    cast?.sessionManager?.endCurrentSession(true)
                    router?.unselect(MediaRouter.UNSELECT_REASON_STOPPED)
                    result.success(null)
                }
                "multicastLock" -> { setMulticast(call.arguments == true); result.success(null) }
                "receiverLock" -> { setReceiverMulticast(call.arguments == true); result.success(null) }
                "keepAwake" -> { setWifiLock(call.arguments == true); result.success(null) }
                "openMirroring" -> result.success(openMirroring())
                else -> result.notImplemented()
            }
        }
    }

    private fun report(route: MediaRouter.RouteInfo) {
        if (route.isDefaultOrBluetooth || !route.matchesSelector(selector) || !route.isEnabled) return
        channel.invokeMethod("routeAdded", mapOf("id" to route.id, "name" to route.name, "description" to (route.description ?: "Google Cast")))
    }

    private fun startDiscovery() {
        val r = router ?: return
        if (!discovering) {
            r.addCallback(selector, routes, MediaRouter.CALLBACK_FLAG_REQUEST_DISCOVERY or MediaRouter.CALLBACK_FLAG_PERFORM_ACTIVE_SCAN)
            discovering = true
        }
        r.routes.forEach { report(it) }
    }

    private fun stopDiscovery() {
        if (!discovering) return
        router?.removeCallback(routes)
        discovering = false
    }

    private fun client(): RemoteMediaClient? = cast?.sessionManager?.currentCastSession?.remoteMediaClient

    private fun load(args: Map<String, Any?>, result: MethodChannel.Result) {
        val r = router
        if (cast == null || r == null) {
            result.error("unavailable", "خدمات Google Play غير متوفرة على هذا الجوال، فلا يعمل Chromecast.", null)
            return
        }
        val route = r.routes.firstOrNull { it.id == args["routeId"] }
        if (route == null) {
            result.error("gone", "الجهاز لم يعد ظاهرًا على الشبكة.", null)
            return
        }
        failPending("أُلغي الطلب السابق.")
        pending = args to result
        val session = cast.sessionManager.currentCastSession
        if (session != null && session.isConnected && r.selectedRoute.id == route.id) {
            loadPending(session)
            return
        }
        pendingTimeout = Runnable { failPending("انتهت مهلة الاتصال بجهاز Chromecast.") }.also { main.postDelayed(it, 25000) }
        r.selectRoute(route)
    }

    private fun failPending(message: String) {
        val p = pending ?: return
        pending = null
        pendingTimeout?.let { main.removeCallbacks(it) }
        p.second.error("cast", message, null)
    }

    private fun loadPending(session: CastSession) {
        val (args, result) = pending ?: return
        pending = null
        pendingTimeout?.let { main.removeCallbacks(it) }
        val c = session.remoteMediaClient
        if (c == null) {
            result.error("cast", "جهاز Chromecast لا يقبل تشغيل الوسائط.", null)
            return
        }
        c.unregisterCallback(mediaCallback)
        c.registerCallback(mediaCallback)
        val type = args["contentType"] as String
        val live = args["live"] == true
        val meta = MediaMetadata(MediaMetadata.MEDIA_TYPE_MOVIE).apply { putString(MediaMetadata.KEY_TITLE, args["title"] as String? ?: "FzyTV") }
        val info = MediaInfo.Builder(args["url"] as String)
            .setStreamType(if (live) MediaInfo.STREAM_TYPE_LIVE else MediaInfo.STREAM_TYPE_BUFFERED)
            .setContentType(type)
            .setMetadata(meta)
            .apply {
                if (type == "application/x-mpegURL") {
                    // IPTV HLS is MPEG-TS segments; the receiver would otherwise guess (and often guess wrong).
                    setHlsSegmentFormat(HlsSegmentFormat.TS)
                    setHlsVideoSegmentFormat(HlsVideoSegmentFormat.MPEG2_TS)
                }
            }
            .build()
        c.load(MediaLoadRequestData.Builder().setMediaInfo(info).setAutoplay(true).build()).setResultCallback { res ->
            if (res.status.isSuccess) result.success(null)
            else result.error("load", "التلفاز رفض البث (رمز ${res.status.statusCode}). قد لا يدعم Chromecast صيغة هذا البث.", null)
        }
    }

    private fun setMulticast(on: Boolean) {
        val wifi = context.applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager ?: return
        if (on) {
            if (multicast == null) multicast = wifi.createMulticastLock("fzytv-cast").apply { setReferenceCounted(false) }
            multicast?.acquire()
        } else {
            multicast?.takeIf { it.isHeld }?.release()
        }
    }

    /** Receiver mode (tablet): its own lock, so the phone-side search releasing its lock does not deafen the receiver. */
    private fun setReceiverMulticast(on: Boolean) {
        val wifi = context.applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager ?: return
        if (on) {
            if (receiverMulticast == null) receiverMulticast = wifi.createMulticastLock("fzytv-receiver").apply { setReferenceCounted(false) }
            receiverMulticast?.acquire()
        } else {
            receiverMulticast?.takeIf { it.isHeld }?.release()
        }
    }

    @Suppress("DEPRECATION")
    private fun setWifiLock(on: Boolean) {
        val wifi = context.applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager ?: return
        if (on) {
            if (wifiLock == null) wifiLock = wifi.createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "fzytv-cast").apply { setReferenceCounted(false) }
            wifiLock?.acquire()
        } else {
            wifiLock?.takeIf { it.isHeld }?.release()
        }
    }

    /** Android's Cast screen (screen mirroring); falls back to the Wi-Fi / display settings on phones without it. */
    private fun openMirroring(): Boolean {
        for (action in listOf(Settings.ACTION_CAST_SETTINGS, Settings.ACTION_DISPLAY_SETTINGS, Settings.ACTION_WIRELESS_SETTINGS)) {
            val i = Intent(action).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            try {
                context.startActivity(i)
                return true
            } catch (_: Exception) {}
        }
        return false
    }
}
