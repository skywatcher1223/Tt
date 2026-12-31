package com.hatv.hatv_phone

import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.Signature
import android.net.ConnectivityManager
import android.net.Uri
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Bundle
import android.os.Debug
import android.net.TrafficStats
import android.provider.Settings
import android.view.WindowManager
import androidx.core.content.FileProvider
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.net.InetSocketAddress
import java.net.Socket
import java.security.KeyStore
import java.security.MessageDigest
import dalvik.system.DexClassLoader
import app.anashot.api.ChannelProvider
import java.util.concurrent.Executors

/**
 * الحماية من أدوات التجسس:
 *  - FLAG_SECURE: يمنع لقطة الشاشة وتسجيل الشاشة ويُخفي المعاينة في قائمة التطبيقات.
 *  - scan: يفحص الجهاز (روت، حقن Frida/Xposed، مصحّح أخطاء، VPN، بروكسي، شهادات يدوية،
 *    تطبيقات التقاط الشبكة، توقيع التطبيق) ويُرجع النتائج لـ Dart الذي يقرّر حسب إعداد اللوحة.
 */
class MainActivity : AudioServiceActivity() { // مطلوب للتشغيل في الخلفية (just_audio_background)
    private val channelName = "com.hatv/security"
    private var pipChannel: MethodChannel? = null
    private var pipReady = false // يضبطه Dart: true فقط أثناء مشغّل القنوات
    private var pipSuppressed = false // أثناء فتح مشغّل خارجي لا ندخل PiP
    private val yacineLock = Any()
    @Volatile private var yacineProvider: Any? = null
    @Volatile private var yacineChannels: List<app.anashot.api.Channel>? = null
    private val yacineExecutor = Executors.newSingleThreadExecutor()
    private val yacineJarSha256 = "8363e6b36a2cf6caf2d40e91c571d6689506a9a1312fd69f86074289ac6abc14"

    // تطبيقات التقاط الشبكة/الاعتراض المعروفة (يجب أن تكون مذكورة أيضاً في <queries> داخل AndroidManifest.xml)
    private val captureApps = arrayOf(
        "com.guoshi.httpcanary",
        "com.guoshi.httpcanary.premium",
        "app.greyshirts.sslcapture",
        "com.minhui.networkcapture",
        "com.emanuelef.remote_capture",
        "com.reqable.android",
        "com.network.proxy",
        "com.httptoolkit.android",
        "org.sandroproxy.drony",
        "com.topjohnwu.magisk",
        "org.lsposed.manager",
        "de.robv.android.xposed.installer"
    )

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setSecure(true) // الافتراضي: الحماية مفعّلة، ويغيّرها Dart حسب إعداد اللوحة
    }

    private fun setSecure(enabled: Boolean) {
        if (enabled) {
            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        pipChannel = ch
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "resolveYacine" -> {
                    val id = call.argument<String>("id")?.trim().orEmpty()
                    if (id.isBlank() || !id.matches(Regex("[A-Za-z0-9_:-]{1,220}"))) {
                        result.error("YACINE_BAD_ID", "معرّف قناة Yacine غير صالح", null)
                    } else {
                        yacineExecutor.execute {
                            try {
                                val name = call.argument<String>("name")?.trim().orEmpty()
                                val streams = resolveYacineStreams(id, name)
                                runOnUiThread { result.success(streams) }
                            } catch (e: Throwable) {
                                runOnUiThread { result.error("YACINE_RESOLVE_FAILED", e.message ?: "تعذّر تشغيل قناة Yacine", null) }
                            }
                        }
                    }
                }
                "setPipReady" -> {
                    pipReady = call.argument<Boolean>("ready") ?: false
                    result.success(true)
                }
                "enterPip" -> result.success(enterPip())
                "openExternal" -> result.success(openExternal(call.argument<String>("url"), call.argument<String>("title")))
                "setSecure" -> {
                    setSecure(call.argument<Boolean>("enabled") ?: true)
                    result.success(true)
                }
                "requestNotifications" -> {
                    // أندرويد 13+: إذن إشعار التحكم بالتشغيل في الخلفية
                    if (Build.VERSION.SDK_INT >= 33) {
                        requestPermissions(arrayOf("android.permission.POST_NOTIFICATIONS"), 1001)
                    }
                    result.success(true)
                }
                "isMobileData" -> result.success(isMobileData())
                "rxBytes" -> result.success(TrafficStats.getUidRxBytes(applicationInfo.uid))
                "installApk" -> result.success(installApk(call.argument<String>("path")))
                "scan" -> {
                    // الفحص يتصل بمنفذ محلي ويقرأ ملفات، فنجريه خارج خيط الواجهة
                    Thread {
                        val r: Map<String, Any?> = try {
                            scan()
                        } catch (e: Throwable) {
                            mapOf("error" to (e.message ?: "scan"))
                        }
                        runOnUiThread { result.success(r) }
                    }.start()
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun resolveYacineStreams(channelRef: String, channelName: String): List<Map<String, Any?>> {
        val provider = synchronized(yacineLock) {
            yacineProvider ?: run {
                val jar = File(noBackupFilesDir, "providers/yacine.jar")
                jar.parentFile?.mkdirs()
                if (!jar.isFile || sha256(jar) != yacineJarSha256) {
                    assets.open("yacine/yacine.jar").use { input -> jar.outputStream().use { output -> input.copyTo(output) } }
                }
                require(sha256(jar) == yacineJarSha256) { "فشل التحقق من مكتبة Yacine" }
                val optimized = File(codeCacheDir, "yacine-dex").apply { mkdirs() }
                val loader = DexClassLoader(jar.absolutePath, optimized.absolutePath, null, classLoader)
                val instance = loader.loadClass("adapters.Yacine").getDeclaredConstructor().newInstance()
                val id = instance.javaClass.getMethod("getId").invoke(instance)?.toString()
                require(id == "yacine") { "هوية Yacine Provider غير صحيحة" }
                val initStorage = instance.javaClass.methods.firstOrNull { it.name == "initStorage" && it.parameterTypes.size == 1 }
                initStorage?.invoke(instance, File(noBackupFilesDir, "yacine-state").apply { mkdirs() })
                instance.javaClass.getMethod("selfTest").invoke(instance)
                yacineProvider = instance
                instance
            }
        }

        val resolve = provider.javaClass.getMethod("resolve", String::class.java)
        // ChannelProvider is the AnaShot channel-only contract. Prefer its opaque channel ref
        // instead of guessing whether the backend ID is an event or a channel identifier.
        val listed = runCatching {
            yacineChannels ?: (provider as? ChannelProvider)?.listChannels()?.also { yacineChannels = it }
        }.getOrNull().orEmpty()
        val normalizedName = channelName.trim().lowercase().replace(Regex("\\s+"), " ")
        val matched = listed.firstOrNull { it.ref == channelRef }
            ?: listed.firstOrNull { it.ref.substringAfterLast(':').substringAfterLast('/') == channelRef }
            ?: if (normalizedName.isNotEmpty()) listed.firstOrNull {
                it.name.trim().lowercase().replace(Regex("\\s+"), " ") == normalizedName
            } else null
        val preferredRef = matched?.ref ?: channelRef
        val candidates = if (preferredRef.startsWith("channel:") || preferredRef.startsWith("event:")) listOf(preferredRef)
            else listOf(preferredRef, "channel:$preferredRef", "event:$preferredRef")
        var lastError: Throwable? = null
        for (ref in candidates.distinct()) {
            try {
                val value = resolve.invoke(provider, ref) as? List<*> ?: emptyList<Any>()
                val streams = value.mapNotNull { stream ->
                    if (stream == null) return@mapNotNull null
                    val type = stream.javaClass
                    val url = type.getMethod("getUrl").invoke(stream)?.toString().orEmpty()
                    if (!url.startsWith("http://") && !url.startsWith("https://")) return@mapNotNull null
                    @Suppress("UNCHECKED_CAST")
                    val headers = (type.getMethod("getHeaders").invoke(stream) as? Map<Any?, Any?>)
                        ?.entries?.associate { it.key.toString() to it.value.toString() } ?: emptyMap()
                    val format = type.getMethod("getFormat").invoke(stream)?.toString() ?: "AUTO"
                    val quality = runCatching { type.getMethod("getQuality").invoke(stream)?.toString() }.getOrNull()
                    val expires = runCatching { type.getMethod("getExpiresUtc").invoke(stream) as? Long }.getOrNull()
                    mapOf("url" to url, "headers" to headers, "format" to format, "quality" to quality, "expiresUtc" to expires)
                }
                if (streams.isNotEmpty()) return streams
            } catch (e: Throwable) {
                lastError = e.cause ?: e
            }
        }
        throw IllegalStateException(lastError?.message ?: "Yacine Provider لم يرجع رابط بث لهذه القناة")
    }

    private fun sha256(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input ->
            val buffer = ByteArray(8192)
            while (true) {
                val count = input.read(buffer)
                if (count <= 0) break
                digest.update(buffer, 0, count)
            }
        }
        return digest.digest().joinToString("") { "%02x".format(it) }
    }

    /** يفتح الرابط في مشغّل خارجي (يظهر للمستخدم اختيار التطبيق). */
    private fun openExternal(url: String?, title: String?): Boolean {
        if (url.isNullOrBlank()) return false
        return try {
            val i = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(Uri.parse(url), "video/*")
                putExtra("title", title ?: "")
            }
            pipSuppressed = true
            val chooser = Intent.createChooser(i, title ?: "")
            chooser.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            startActivity(chooser)
            true
        } catch (e: Throwable) {
            false
        }
    }

    /** عند ضغط زر الرئيسية أثناء تشغيل قناة: يدخل PiP النظام (أندرويد 8+). */
    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (pipReady && !pipSuppressed && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            try {
                val params = android.app.PictureInPictureParams.Builder()
                    .setAspectRatio(android.util.Rational(16, 9))
                    .build()
                enterPictureInPictureMode(params)
            } catch (e: Throwable) {
                // الجهاز لا يدعم PiP: نتجاهل
            }
        }
    }

    /** دخول PiP عند ضغط زر العائمة، وليس فقط عند ضغط زر الرئيسية. */
    private fun enterPip(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || !pipReady) return false
        return try {
            val params = android.app.PictureInPictureParams.Builder()
                .setAspectRatio(android.util.Rational(16, 9))
                .build()
            enterPictureInPictureMode(params)
        } catch (e: Throwable) {
            false
        }
    }

    override fun onResume() {
        super.onResume()
        pipSuppressed = false
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: android.content.res.Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        pipChannel?.invokeMethod("pipMode", isInPictureInPictureMode)
    }

    private fun scan(): Map<String, Any?> = mapOf(
        "root" to isRooted(),
        "debugger" to (Debug.isDebuggerConnected() || Debug.waitingForDebugger()),
        "hook" to hookDetected(),
        "emulator" to isEmulator(),
        "vpn" to vpnActive(),
        "proxy" to proxyActive(),
        "userCa" to userCaInstalled(),
        "capture" to installedCapture(),
        "cert" to certSha256()
    )

    private fun exists(path: String): Boolean = try {
        File(path).exists()
    } catch (e: Throwable) {
        false
    }

    private fun isRooted(): Boolean {
        val paths = arrayOf(
            "/system/bin/su", "/system/xbin/su", "/sbin/su", "/system/su", "/data/local/xbin/su",
            "/data/local/bin/su", "/su/bin/su", "/system/sd/xbin/su", "/data/adb/magisk", "/sbin/.magisk",
            "/system/app/Superuser.apk"
        )
        return paths.any { exists(it) }
    }

    private fun hookDetected(): Boolean {
        try {
            File("/proc/self/maps").bufferedReader().use { r ->
                var line = r.readLine()
                while (line != null) {
                    val l = line.lowercase()
                    if (l.contains("frida") || l.contains("gum-js") || l.contains("libsubstrate") ||
                        l.contains("xposed") || l.contains("lsposed")
                    ) return true
                    line = r.readLine()
                }
            }
        } catch (e: Throwable) {
            // لا نستطيع قراءة الملف: نتابع بباقي الفحوص
        }
        if (exists("/data/local/tmp/frida-server") || exists("/data/local/tmp/re.frida.server")) return true
        try {
            Class.forName("de.robv.android.xposed.XposedBridge")
            return true
        } catch (e: Throwable) {
            // غير موجود: طبيعي
        }
        try {
            Socket().use { s ->
                s.connect(InetSocketAddress("127.0.0.1", 27042), 150) // منفذ Frida الافتراضي
                return true
            }
        } catch (e: Throwable) {
            // المنفذ مغلق: طبيعي
        }
        return false
    }

    private fun isEmulator(): Boolean {
        val fp = Build.FINGERPRINT ?: ""
        val model = Build.MODEL ?: ""
        val hw = Build.HARDWARE ?: ""
        val prod = Build.PRODUCT ?: ""
        return fp.startsWith("generic") || fp.contains("emulator") || model.contains("Emulator") ||
            model.contains("Android SDK built for") || hw.contains("goldfish") || hw.contains("ranchu") ||
            prod.contains("sdk_gphone") || prod == "google_sdk"
    }

    private fun vpnActive(): Boolean {
        if (Build.VERSION.SDK_INT < 23) return false
        return try {
            val cm = getSystemService(CONNECTIVITY_SERVICE) as ConnectivityManager
            val net = cm.activeNetwork ?: return false
            val caps = cm.getNetworkCapabilities(net) ?: return false
            caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)
        } catch (e: Throwable) {
            false
        }
    }

    /** يفتح مثبّت أندرويد لملف APK نزّله التطبيق. يرجع: ok | needs_permission | missing | error */
    private fun installApk(path: String?): String {
        return try {
            if (path == null) return "error"
            val file = File(path)
            if (!file.exists()) return "missing"
            if (Build.VERSION.SDK_INT >= 26 && !packageManager.canRequestPackageInstalls()) {
                // أول مرة: يوجّه المستخدم لإعداد «السماح من هذا المصدر»
                startActivity(
                    Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName"))
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                )
                return "needs_permission"
            }
            val uri = FileProvider.getUriForFile(this, "$packageName.updates", file)
            startActivity(
                Intent(Intent.ACTION_VIEW)
                    .setDataAndType(uri, "application/vnd.android.package-archive")
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            )
            "ok"
        } catch (e: Throwable) {
            "error"
        }
    }

    /** هل الاتصال الحالي ببيانات الهاتف (لا Wi‑Fi)؟ يُستعمل لتنبيه المستخدم قبل التشغيل. */
    private fun isMobileData(): Boolean {
        if (Build.VERSION.SDK_INT < 23) return false
        return try {
            val cm = getSystemService(CONNECTIVITY_SERVICE) as ConnectivityManager
            val net = cm.activeNetwork ?: return false
            val caps = cm.getNetworkCapabilities(net) ?: return false
            caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) && !caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)
        } catch (e: Throwable) {
            false
        }
    }

    private fun proxyActive(): Boolean {
        val host = System.getProperty("http.proxyHost")
        val port = System.getProperty("http.proxyPort")
        return !host.isNullOrEmpty() && !port.isNullOrEmpty() && port != "-1"
    }

    private fun userCaInstalled(): Boolean = try {
        val ks = KeyStore.getInstance("AndroidCAStore")
        ks.load(null, null)
        val aliases = ks.aliases()
        var found = false
        while (aliases.hasMoreElements()) {
            if (aliases.nextElement().startsWith("user:")) {
                found = true
                break
            }
        }
        found
    } catch (e: Throwable) {
        false
    }

    @Suppress("DEPRECATION")
    private fun installedCapture(): List<String> {
        val out = ArrayList<String>()
        for (p in captureApps) {
            try {
                packageManager.getPackageInfo(p, 0)
                out.add(p)
            } catch (e: Throwable) {
                // غير مثبّت
            }
        }
        return out
    }

    @Suppress("DEPRECATION")
    private fun certSha256(): String {
        return try {
            val sigs: Array<Signature>? = if (Build.VERSION.SDK_INT >= 28) {
                val pi = packageManager.getPackageInfo(packageName, PackageManager.GET_SIGNING_CERTIFICATES)
                pi.signingInfo?.apkContentsSigners
            } else {
                packageManager.getPackageInfo(packageName, PackageManager.GET_SIGNATURES).signatures
            }
            val first = sigs?.firstOrNull() ?: return ""
            val digest = MessageDigest.getInstance("SHA-256").digest(first.toByteArray())
            digest.joinToString("") { "%02X".format(it) }
        } catch (e: Throwable) {
            ""
        }
    }
}
