package com.vitaair.vita_air_manager

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothSocket
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.util.Base64
import android.media.AudioAttributes
import android.media.RingtoneManager
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.embedding.android.FlutterActivity
import java.io.BufferedReader
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.InputStreamReader
import java.util.zip.GZIPInputStream
import java.util.zip.GZIPOutputStream
import java.util.UUID
import java.util.concurrent.Executors
import kotlin.concurrent.thread

class MainActivity : FlutterActivity() {
    // Keep the status bar; allow edge swipe to restore navigation temporarily.
    private fun hideNavigationButtons() {
        window.decorView.post {
            WindowCompat.getInsetsController(window, window.decorView).apply {
                systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
                isAppearanceLightStatusBars = true
                hide(WindowInsetsCompat.Type.navigationBars())
            }
        }
    }
    override fun onPostResume() {
        super.onPostResume()
        hideNavigationButtons()
    }
    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) hideNavigationButtons()
    }
    private val methodName = "vita_air/spp"
    private val eventName = "vita_air/spp_events"
    private val notificationMethodName = "vita_air/notifications"
    private val notificationChannelId = "mask_alerts"
    private val sppUuid: UUID = UUID.fromString("00001101-0000-1000-8000-00805F9B34FB")
    private val mainHandler = Handler(Looper.getMainLooper())
    private var eventSink: EventChannel.EventSink? = null
    private var socket: BluetoothSocket? = null
    private var reader: Thread? = null
    private var pendingPermissionResult: MethodChannel.Result? = null
    private var pendingPermissionAction: (() -> Unit)? = null
    private val permissionRequest = 4206
    private val notificationPermissionRequest = 4207
    private var pendingNotificationPermissionResult: MethodChannel.Result? = null
    private val journalExecutor = Executors.newSingleThreadExecutor()
    private val sppWriterExecutor = Executors.newSingleThreadExecutor()

    private val adapter: BluetoothAdapter?
        get() = (getSystemService(BLUETOOTH_SERVICE) as BluetoothManager).adapter

    override fun configureFlutterEngine(flutterEngine: io.flutter.embedding.engine.FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vita_air/journal").setMethodCallHandler { call, result ->
            when (call.method) {
                "read" -> journalExecutor.execute {
                    try {
                        val stored = getSharedPreferences("vita_air_journal", MODE_PRIVATE).getString("entries_v1", null)
                        val value = when {
                            stored == null -> null
                            !stored.startsWith("gzip1:") -> stored // Read older uncompressed history once, then migrate on save.
                            else -> GZIPInputStream(
                                ByteArrayInputStream(Base64.decode(stored.removePrefix("gzip1:"), Base64.NO_WRAP)),
                            ).bufferedReader(Charsets.UTF_8).use { it.readText() }
                        }
                        mainHandler.post { result.success(value) }
                    } catch (error: Exception) {
                        mainHandler.post { result.error("journal_read", "無法讀取事件記錄", null) }
                    }
                }
                "write" -> {
                    val value = call.argument<String>("value")
                    if (value == null || value.length > 3_000_000) {
                        result.error("journal_value", "事件記錄格式無效或過大", null)
                    } else journalExecutor.execute {
                        try {
                            val compressed = ByteArrayOutputStream().use { bytes ->
                                GZIPOutputStream(bytes).bufferedWriter(Charsets.UTF_8).use { it.write(value) }
                                "gzip1:" + Base64.encodeToString(bytes.toByteArray(), Base64.NO_WRAP)
                            }
                            val saved = getSharedPreferences("vita_air_journal", MODE_PRIVATE)
                                .edit().putString("entries_v1", compressed).commit()
                            mainHandler.post {
                                if (saved) result.success(null)
                                else result.error("journal_write", "無法儲存事件記錄", null)
                            }
                        } catch (error: Exception) {
                            mainHandler.post { result.error("journal_write", "無法儲存事件記錄", null) }
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, notificationMethodName).setMethodCallHandler { call, result ->
            when (call.method) {
                "requestPermission" -> requestNotificationPermission(result)
                "showAlert" -> showAlertNotification(call, result)
                "getAlertsEnabled" -> result.success(alertsEnabled())
                "setAlertsEnabled" -> {
                    val enabled = call.argument<Boolean>("enabled")
                    if (enabled == null) result.error("notification_setting", "通知設定無效", null)
                    else {
                        getSharedPreferences("vita_air_notifications", MODE_PRIVATE)
                            .edit().putBoolean("alerts_enabled", enabled).apply()
                        result.success(true)
                    }
                }
                "openNotificationSettings" -> {
                    try {
                        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                                .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                        } else {
                            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
                                .setData(android.net.Uri.parse("package:$packageName"))
                        }
                        startActivity(intent)
                        result.success(null)
                    } catch (error: Exception) {
                        result.error("notification_settings", "無法開啟通知設定", null)
                    }
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, methodName).setMethodCallHandler { call, result ->
            when (call.method) {
                "bondedDevices" -> withBluetoothPermission(result) {
                    try {
                        val rows = adapter?.bondedDevices.orEmpty().map {
                            mapOf("name" to (it.name ?: "Bluetooth device"), "address" to it.address)
                        }
                        result.success(rows)
                    } catch (error: SecurityException) {
                        result.error("permission", error.message, null)
                    }
                }
                "connect" -> {
                    val address = call.argument<String>("address")
                    if (address.isNullOrBlank()) result.error("address", "Missing Bluetooth address", null)
                    else withBluetoothPermission(result) { connectSpp(address, result) }
                }
                "sendCommand" -> {
                    val line = call.argument<String>("line")
                    val validUnpair = line?.matches(Regex("UNPAIR [0-9]{1,2} [0-9]{1,10}")) == true
                    val validAlertGet = line == "ALERTGET"
                    val alertDuration = "(?:[1-9][0-9]{3}|10000)"
                    val validAlertConfig = line?.matches(Regex("ALERTCFG [01] [01] [01] $alertDuration")) == true
                    val validAlertConfigV2 = line?.matches(Regex("ALERTCFG2 [01] [01] [01] [01] $alertDuration [123]")) == true
                    val validAlertTest = line?.matches(Regex("ALERTTEST [123]")) == true
                    val validAlertFrequency = line?.matches(Regex("ALERTFREQ (?:[7-9][0-9]{2}|[1-5][0-9]{3}|6000)")) == true
                    val validAlertDuty = line?.matches(Regex("ALERTDUTY (?:25|50)")) == true
                    val validHistory = line == "HISTGET"
                    val validClock = line?.matches(Regex("TIME [0-9]{10}")) == true
                    if (line.isNullOrBlank() || !(validUnpair || validAlertGet || validAlertConfig || validAlertConfigV2 || validAlertTest || validAlertFrequency || validAlertDuty || validHistory || validClock)) {
                        result.error("command", "管理器指令格式不正確，請重新連線後再試", null)
                    } else withBluetoothPermission(result) { sendSppCommand(line, result) }
                }
                "disconnect" -> { closeSocket(); result.success(null) }
                "openBluetoothSettings" -> {
                    startActivity(Intent(Settings.ACTION_BLUETOOTH_SETTINGS))
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, eventName).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, sink: EventChannel.EventSink?) { eventSink = sink }
            override fun onCancel(arguments: Any?) { eventSink = null }
        })
    }

    private fun withBluetoothPermission(result: MethodChannel.Result, action: () -> Unit) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
            ContextCompat.checkSelfPermission(this, Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED) {
            action()
            return
        }
        pendingPermissionResult = result
        pendingPermissionAction = action
        ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.BLUETOOTH_CONNECT), permissionRequest)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == notificationPermissionRequest) {
            val granted = grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED
            pendingNotificationPermissionResult?.success(granted)
            pendingNotificationPermissionResult = null
            return
        }
        if (requestCode != permissionRequest) return
        val result = pendingPermissionResult
        pendingPermissionResult = null
        if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) {
            pendingPermissionAction?.invoke()
        } else {
            result?.error("permission", "請允許附近裝置／藍牙連線權限", null)
        }
        pendingPermissionAction = null
    }

    private fun requestNotificationPermission(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            result.success(NotificationManagerCompat.from(this).areNotificationsEnabled())
            return
        }
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) {
            result.success(true)
            return
        }
        val preferences = getSharedPreferences("vita_air_notifications", MODE_PRIVATE)
        if (preferences.getBoolean("permission_requested", false)) {
            result.success(false)
            return
        }
        if (pendingNotificationPermissionResult != null) {
            result.error("permission_pending", "通知權限請求仍在處理", null)
            return
        }
        preferences.edit().putBoolean("permission_requested", true).apply()
        pendingNotificationPermissionResult = result
        ActivityCompat.requestPermissions(
            this,
            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
            notificationPermissionRequest,
        )
    }

    private fun alertsEnabled(): Boolean =
        getSharedPreferences("vita_air_notifications", MODE_PRIVATE)
            .getBoolean("alerts_enabled", true)

    private fun ensureAlertChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val channel = NotificationChannel(
            notificationChannelId,
            "面罩警示",
            NotificationManager.IMPORTANCE_HIGH,
        ).apply {
            description = "面罩燈號轉為黃色或紅色時通知"
            enableVibration(true)
            setSound(
                RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION),
                AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION).build(),
            )
        }
        getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
    }

    private fun showAlertNotification(call: MethodCall, result: MethodChannel.Result) {
        val slot = call.argument<Int>("slot")
        val title = call.argument<String>("title")?.take(120)
        val body = call.argument<String>("body")?.take(240)
        if (slot == null || slot !in 0..11 || title.isNullOrBlank() || body.isNullOrBlank()) {
            result.error("notification_data", "警示通知內容無效", null)
            return
        }
        if (!alertsEnabled()) {
            result.success(false)
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            result.success(false)
            return
        }
        if (!NotificationManagerCompat.from(this).areNotificationsEnabled()) {
            result.success(false)
            return
        }

        try {
            ensureAlertChannel()
            val notificationId = 2400 + slot
            val launchIntent = packageManager.getLaunchIntentForPackage(packageName)
            val contentIntent = launchIntent?.let {
                val flags = PendingIntent.FLAG_UPDATE_CURRENT or
                    (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0)
                PendingIntent.getActivity(this, notificationId, it, flags)
            }
            val notification = NotificationCompat.Builder(this, notificationChannelId)
                .setSmallIcon(com.vitaair.vita_air_manager.R.drawable.ic_stat_vita_air)
                .setContentTitle(title)
                .setContentText(body)
                .setStyle(NotificationCompat.BigTextStyle().bigText(body))
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setCategory(NotificationCompat.CATEGORY_STATUS)
                .setAutoCancel(true)
                .setDefaults(NotificationCompat.DEFAULT_ALL)
                .setOnlyAlertOnce(false)
                .apply { if (contentIntent != null) setContentIntent(contentIntent) }
                .build()
            NotificationManagerCompat.from(this).notify(notificationId, notification)
            result.success(true)
        } catch (error: SecurityException) {
            result.success(false)
        } catch (error: Exception) {
            result.error("notification_failed", error.message ?: "無法顯示警示通知", null)
        }
    }

    private fun connectSpp(address: String, result: MethodChannel.Result) {
        closeSocket()
        val remote = try { adapter?.getRemoteDevice(address) } catch (error: Exception) {
            result.error("device", error.message, null)
            return
        }
        if (remote == null) { result.error("adapter", "手機藍牙不可用", null); return }
        result.success(null)
        reader = thread(name = "VitaAir-SPP-reader") {
            var active: BluetoothSocket? = null
            try {
                if (ActivityCompat.checkSelfPermission(this, Manifest.permission.BLUETOOTH_CONNECT) != PackageManager.PERMISSION_GRANTED && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    emit(mapOf("type" to "status", "connected" to false, "message" to "缺少藍牙連線權限"))
                    return@thread
                }
                active = remote.createRfcommSocketToServiceRecord(sppUuid)
                active.connect()
                synchronized(this) { socket = active }
                emit(mapOf("type" to "status", "connected" to true, "message" to "SPP 已連線"))
                val input = BufferedReader(InputStreamReader(active.inputStream, Charsets.UTF_8))
                while (!Thread.currentThread().isInterrupted) {
                    val line = input.readLine() ?: break
                    if (line.length <= 4096) emit(line)
                }
                emit(mapOf("type" to "status", "connected" to false, "message" to "SPP 已中斷"))
            } catch (error: Exception) {
                emit(mapOf("type" to "status", "connected" to false, "message" to (error.message ?: "藍牙連線失敗")))
            } finally {
                try { active?.close() } catch (_: Exception) { }
                synchronized(this) { if (socket === active) socket = null }
            }
        }
    }

    private fun sendSppCommand(line: String, result: MethodChannel.Result) {
        sppWriterExecutor.execute {
            try {
                val active = synchronized(this) { socket }
                if (active == null || !active.isConnected) {
                    mainHandler.post { result.error("disconnected", "管理器藍牙尚未連線", null) }
                    return@execute
                }
                active.outputStream.write((line + "\n").toByteArray(Charsets.UTF_8))
                active.outputStream.flush()
                mainHandler.post { result.success(null) }
            } catch (error: Exception) {
                mainHandler.post { result.error("write", error.message ?: "藍牙命令傳送失敗", null) }
            }
        }
    }

    private fun emit(value: Any) {
        mainHandler.post { eventSink?.success(value) }
    }

    private fun closeSocket() {
        try { socket?.close() } catch (_: Exception) { }
        socket = null
        reader?.interrupt()
        reader = null
        emit(mapOf("type" to "status", "connected" to false, "message" to "已中斷連線"))
    }

    override fun onDestroy() {
        closeSocket()
        journalExecutor.shutdown()
        sppWriterExecutor.shutdown()
        super.onDestroy()
    }
}
