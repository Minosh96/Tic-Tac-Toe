package com.melowlabs.melow_tic_tac_toe

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.util.Rational
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.MediaRecorder
import android.media.RingtoneManager
import android.media.audiofx.AcousticEchoCanceler
import android.media.audiofx.AutomaticGainControl
import android.media.audiofx.NoiseSuppressor
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.Process
import android.util.Base64
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import kotlin.math.sqrt

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "melow/audio_call"
        private const val NOTIF_CHANNEL = "melow/notifications"
        private const val REQ_RECORD_AUDIO = 4091
        private const val REQ_POST_NOTIFICATIONS = 4092
        private const val REQ_CAMERA = 4093
        private const val SAMPLE_RATE = 8000
        private const val FRAME_SAMPLES = 160 // 20ms at 8kHz
        private const val PACKET_FRAMES = 16 // 320ms per transmitted speech packet
        private const val HANGOVER_FRAMES = 30 // 600ms tail so words are never clipped
        private const val VAD_RMS_IDLE = 300.0
        private const val VAD_RMS_WHILE_PLAYING = 650.0
        private val MAGIC_MULAW = byteArrayOf('M'.code.toByte(), 'U'.code.toByte(), '0'.code.toByte(), '8'.code.toByte())

        @Volatile
        var isInForeground: Boolean = false

        @Volatile
        var activeChatFriendUid: String? = null

        @Volatile
        private var currentInstance: MainActivity? = null

        fun dispatchNativeCallControl(method: String) {
            val inst = currentInstance ?: return
            inst.mainHandler.post {
                inst.notifChannel?.invokeMethod(method, null)
            }
        }
    }

    private var methodChannel: MethodChannel? = null
    private var notifChannel: MethodChannel? = null
    private var pendingAutoAnswerCallId: String? = null
    private var pendingNavEvent: Map<String, String?>? = null
    private var pendingMicResult: MethodChannel.Result? = null
    private var pendingNotifResult: MethodChannel.Result? = null
    private var pendingCameraResult: MethodChannel.Result? = null
    private var isVideoCallActiveForPip: Boolean = false
    private var pipEnabledForCall: Boolean = true
    private val mainHandler = Handler(Looper.getMainLooper())

    // Voice note (press-to-record / tap-to-record) state
    private val voiceNoteRecording = AtomicBoolean(false)
    private var voiceNoteRecord: AudioRecord? = null
    private var voiceNoteThread: Thread? = null
    private var voiceNoteBuffer: ByteArrayOutputStream? = null
    private var voiceNoteStartMs: Long = 0L
    private val voiceNotePlaying = AtomicBoolean(false)
    private var voiceNoteTrack: AudioTrack? = null

    // Hands-free real-time full-duplex audio engine state
    private val relayRunning = AtomicBoolean(false)
    private val relayMuted = AtomicBoolean(false)
    private val lastPlaybackMs = AtomicLong(0L)
    private var captureThread: Thread? = null
    private var playbackExecutor: ExecutorService? = null
    private var audioRecord: AudioRecord? = null
    private var audioTrack: AudioTrack? = null
    private var echoCanceler: AcousticEchoCanceler? = null
    private var noiseSuppressor: NoiseSuppressor? = null
    private var autoGainControl: AutomaticGainControl? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        methodChannel = channel
        MelowNotificationHelper.ensureChannels(this)
        handleIncomingCallAnswerIntent(intent)

        val nChan = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, NOTIF_CHANNEL)
        notifChannel = nChan
        nChan.setMethodCallHandler { call, result ->
                when (call.method) {
                    "requestNotificationPermission" -> {
                        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
                            result.success(true)
                        } else if (ContextCompat.checkSelfPermission(
                                this,
                                Manifest.permission.POST_NOTIFICATIONS
                            ) == PackageManager.PERMISSION_GRANTED
                        ) {
                            result.success(true)
                        } else {
                            pendingNotifResult?.success(false)
                            pendingNotifResult = result
                            ActivityCompat.requestPermissions(
                                this,
                                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                                REQ_POST_NOTIFICATIONS
                            )
                        }
                    }

                    "showMessageNotification" -> {
                        val notifId = call.argument<Int>("id") ?: 1001
                        val title = call.argument<String>("title") ?: "New Message"
                        val body = call.argument<String>("body") ?: ""
                        val count = call.argument<Int>("count") ?: 1
                        val chatId = call.argument<String>("chatId")
                        val friendUid = call.argument<String>("friendUid")
                        val friendName = call.argument<String>("friendName")
                        val groupId = call.argument<String>("groupId")
                        val isInvite = call.argument<Boolean>("isInvite") ?: false
                        MelowNotificationHelper.showMessageNotification(
                            this,
                            notifId,
                            title,
                            body,
                            count,
                            chatId = chatId,
                            friendUid = friendUid,
                            friendName = friendName,
                            groupId = groupId,
                            isInvite = isInvite
                        )
                        result.success(true)
                    }

                    "showCallNotification" -> {
                        val callId = call.argument<String>("callId") ?: "call"
                        val callerUid = call.argument<String>("callerUid")
                        val callerName = call.argument<String>("callerName") ?: "Friend"
                        val isGroupCall = call.argument<Boolean>("isGroupCall") ?: false
                        val groupName = call.argument<String>("groupName")
                        val groupId = call.argument<String>("groupId")
                        val isVideoCall = call.argument<Boolean>("isVideoCall") ?: false
                        MelowNotificationHelper.showCallNotification(
                            this,
                            callId,
                            callerName,
                            isGroupCall,
                            groupName,
                            groupId,
                            isVideoCall,
                            callerUid
                        )
                        result.success(true)
                    }

                    "showOngoingCallNotification" -> {
                        val callId = call.argument<String>("callId") ?: "call"
                        val participantName = call.argument<String>("participantName") ?: "Friend"
                        val isMuted = call.argument<Boolean>("isMuted") ?: false
                        val connectedAtMs = call.argument<Number>("connectedAtMs")?.toLong()
                            ?: System.currentTimeMillis()
                        val isGroupCall = call.argument<Boolean>("isGroupCall") ?: false
                        val groupId = call.argument<String>("groupId")
                        val isVideoCall = call.argument<Boolean>("isVideoCall") ?: false
                        val isCameraOff = call.argument<Boolean>("isCameraOff") ?: false
                        MelowNotificationHelper.showOngoingCallNotification(
                            this,
                            callId,
                            participantName,
                            isMuted,
                            connectedAtMs,
                            isGroupCall,
                            groupId,
                            isVideoCall,
                            isCameraOff
                        )
                        result.success(true)
                    }

                    "cancelOngoingCallNotification" -> {
                        MelowNotificationHelper.cancelOngoingCallNotification(this)
                        result.success(true)
                    }

                    "cancelCallNotification" -> {
                        val callId = call.argument<String>("callId") ?: "call"
                        MelowNotificationHelper.cancelCallNotification(this, callId)
                        result.success(true)
                    }

                    "cancelMessageNotification" -> {
                        val notifId = call.argument<Int>("id") ?: 1001
                        NotificationManagerCompat.from(this).cancel(notifId)
                        result.success(true)
                    }

                    "startBackgroundKeepAlive" -> {
                        val uid = call.argument<String>("uid")
                        MelowRealtimeAlertService.start(this, uid)
                        result.success(true)
                    }

                    "stopBackgroundKeepAlive" -> {
                        MelowRealtimeAlertService.stop(this)
                        result.success(true)
                    }

                    "setActiveChatFriendUid" -> {
                        activeChatFriendUid = call.argument<String>("friendUid")
                        result.success(true)
                    }

                    "consumePendingAutoAnswerCallId" -> {
                        val id = pendingAutoAnswerCallId
                        pendingAutoAnswerCallId = null
                        result.success(id)
                    }

                    "consumePendingNavigationEvent" -> {
                        val ev = pendingNavEvent
                        pendingNavEvent = null
                        result.success(ev)
                    }

                    else -> result.notImplemented()
                }
            }

        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "requestMicrophonePermission" -> {
                    if (ContextCompat.checkSelfPermission(
                            this,
                            Manifest.permission.RECORD_AUDIO
                        ) == PackageManager.PERMISSION_GRANTED
                    ) {
                        result.success(true)
                    } else {
                        pendingMicResult?.success(false)
                        pendingMicResult = result
                        ActivityCompat.requestPermissions(
                            this,
                            arrayOf(Manifest.permission.RECORD_AUDIO),
                            REQ_RECORD_AUDIO
                        )
                    }
                }

                "requestCameraPermission" -> {
                    if (ContextCompat.checkSelfPermission(
                            this,
                            Manifest.permission.CAMERA
                        ) == PackageManager.PERMISSION_GRANTED
                    ) {
                        result.success(true)
                    } else {
                        pendingCameraResult?.success(false)
                        pendingCameraResult = result
                        ActivityCompat.requestPermissions(
                            this,
                            arrayOf(Manifest.permission.CAMERA),
                            REQ_CAMERA
                        )
                    }
                }

                "isPictureInPictureSupported" -> {
                    val supported = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                        packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
                    result.success(supported)
                }

                "setVideoCallPipState" -> {
                    isVideoCallActiveForPip = call.argument<Boolean>("active") ?: false
                    pipEnabledForCall = call.argument<Boolean>("enabled") ?: true
                    result.success(true)
                }

                "enterPictureInPictureMode" -> {
                    result.success(tryEnterPipMode())
                }

                "setCommunicationAudio" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    val speaker = call.argument<Boolean>("speaker") ?: false
                    val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                    if (enabled) {
                        am.mode = AudioManager.MODE_IN_COMMUNICATION
                        am.isMicrophoneMute = false
                        applySpeakerRouting(am, speaker)
                    } else {
                        stopFullDuplexEngine()
                        clearSpeakerRouting(am)
                        am.mode = AudioManager.MODE_NORMAL
                    }
                    result.success(true)
                }

                "setSpeakerphone" -> {
                    val speaker = call.argument<Boolean>("speaker") ?: false
                    val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                    am.mode = AudioManager.MODE_IN_COMMUNICATION
                    applySpeakerRouting(am, speaker)
                    result.success(true)
                }

                "startFullDuplexRelay" -> {
                    val speaker = call.argument<Boolean>("speaker") ?: false
                    val muted = call.argument<Boolean>("muted") ?: false
                    try {
                        startFullDuplexEngine(speaker, muted)
                        result.success(true)
                    } catch (e: Exception) {
                        stopFullDuplexEngine()
                        result.error("RELAY_START_ERR", e.message, null)
                    }
                }

                "setFullDuplexMuted" -> {
                    val muted = call.argument<Boolean>("muted") ?: false
                    relayMuted.set(muted)
                    result.success(true)
                }

                "playFullDuplexFrame" -> {
                    val b64 = call.argument<String>("audioBase64")
                    if (!b64.isNullOrEmpty() && relayRunning.get()) {
                        enqueueIncomingFrame(b64)
                    }
                    result.success(true)
                }

                "stopFullDuplexRelay" -> {
                    stopFullDuplexEngine()
                    result.success(true)
                }

                "setAudioRoute" -> {
                    val route = call.argument<String>("route") ?: "speaker"
                    val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                    am.mode = AudioManager.MODE_IN_COMMUNICATION
                    applyAudioRoute(am, route)
                    result.success(true)
                }

                "getAvailableAudioRoutes" -> {
                    val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                    result.success(queryAvailableAudioRoutes(am))
                }

                "startVoiceNoteRecording" -> {
                    if (relayRunning.get()) {
                        result.error(
                            "CALL_ACTIVE",
                            "Cannot record a voice message during an active voice call.",
                            null
                        )
                    } else {
                        try {
                            startVoiceNoteRecorder()
                            result.success(true)
                        } catch (e: Exception) {
                            stopVoiceNoteRecorder(cancel = true)
                            result.error("REC_ERR", e.message, null)
                        }
                    }
                }

                "stopVoiceNoteRecording" -> {
                    val cancel = call.argument<Boolean>("cancel") ?: false
                    val payload = stopVoiceNoteRecorder(cancel = cancel)
                    result.success(payload)
                }

                "playVoiceNote" -> {
                    val b64 = call.argument<String>("audioBase64") ?: ""
                    val speed = (call.argument<Number>("speed")?.toDouble() ?: 1.0).coerceIn(0.75, 2.0)
                    playVoiceNoteAudio(b64, speed)
                    result.success(true)
                }

                "stopVoiceNotePlayback" -> {
                    stopVoiceNoteAudio()
                    result.success(true)
                }

                else -> result.notImplemented()
            }
        }
    }

    private fun applySpeakerRouting(am: AudioManager, speaker: Boolean) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            try {
                val targetType = if (speaker) {
                    AudioDeviceInfo.TYPE_BUILTIN_SPEAKER
                } else {
                    AudioDeviceInfo.TYPE_BUILTIN_EARPIECE
                }
                val device = am.availableCommunicationDevices.firstOrNull { it.type == targetType }
                if (device != null) {
                    am.setCommunicationDevice(device)
                } else if (!speaker) {
                    am.clearCommunicationDevice()
                }
            } catch (_: Exception) {
            }
        }
        @Suppress("DEPRECATION")
        am.isSpeakerphoneOn = speaker
    }

    private fun clearSpeakerRouting(am: AudioManager) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            try {
                am.clearCommunicationDevice()
            } catch (_: Exception) {
            }
        }
        @Suppress("DEPRECATION")
        am.isSpeakerphoneOn = false
    }

    private fun startFullDuplexEngine(speaker: Boolean, muted: Boolean) {
        stopFullDuplexEngine()

        if (ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.RECORD_AUDIO
            ) != PackageManager.PERMISSION_GRANTED
        ) {
            throw SecurityException("Microphone permission not granted")
        }

        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        am.mode = AudioManager.MODE_IN_COMMUNICATION
        am.isMicrophoneMute = false
        applySpeakerRouting(am, speaker)

        val minRecBuf = AudioRecord.getMinBufferSize(
            SAMPLE_RATE,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT
        ).coerceAtLeast(FRAME_SAMPLES * 8)

        val rec = AudioRecord(
            MediaRecorder.AudioSource.VOICE_COMMUNICATION,
            SAMPLE_RATE,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT,
            minRecBuf * 2
        )
        if (rec.state != AudioRecord.STATE_INITIALIZED) {
            rec.release()
            throw IllegalStateException("AudioRecord failed to initialize")
        }

        val sessionId = rec.audioSessionId
        try {
            if (AcousticEchoCanceler.isAvailable()) {
                echoCanceler = AcousticEchoCanceler.create(sessionId)?.apply { enabled = true }
            }
        } catch (_: Exception) {
        }
        try {
            if (NoiseSuppressor.isAvailable()) {
                noiseSuppressor = NoiseSuppressor.create(sessionId)?.apply { enabled = true }
            }
        } catch (_: Exception) {
        }
        try {
            if (AutomaticGainControl.isAvailable()) {
                autoGainControl = AutomaticGainControl.create(sessionId)?.apply { enabled = true }
            }
        } catch (_: Exception) {
        }

        val minPlayBuf = AudioTrack.getMinBufferSize(
            SAMPLE_RATE,
            AudioFormat.CHANNEL_OUT_MONO,
            AudioFormat.ENCODING_PCM_16BIT
        ).coerceAtLeast(FRAME_SAMPLES * 8)

        val track = AudioTrack.Builder()
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build()
            )
            .setAudioFormat(
                AudioFormat.Builder()
                    .setSampleRate(SAMPLE_RATE)
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                    .build()
            )
            .setBufferSizeInBytes(minPlayBuf * 3)
            .setTransferMode(AudioTrack.MODE_STREAM)
            .build()

        audioRecord = rec
        audioTrack = track
        relayMuted.set(muted)
        relayRunning.set(true)
        playbackExecutor = Executors.newSingleThreadExecutor()

        track.play()
        rec.startRecording()

        captureThread = Thread({
            Process.setThreadPriority(Process.THREAD_PRIORITY_AUDIO)
            val pcmFrame = ShortArray(FRAME_SAMPLES)
            val packetOut = ByteArrayOutputStream(FRAME_SAMPLES * PACKET_FRAMES + 8)
            var framesInPacket = 0
            var hangoverLeft = 0
            var wasSpeaking = false

            fun resetPacket() {
                packetOut.reset()
                packetOut.write(MAGIC_MULAW)
                framesInPacket = 0
            }

            fun flushPacket() {
                if (framesInPacket <= 0) return
                val bytes = packetOut.toByteArray()
                val durMs = framesInPacket * 20
                resetPacket()
                val b64 = Base64.encodeToString(bytes, Base64.NO_WRAP)
                mainHandler.post {
                    if (relayRunning.get()) {
                        methodChannel?.invokeMethod(
                            "onFullDuplexFrame",
                            mapOf("audioBase64" to b64, "durationMs" to durMs)
                        )
                    }
                }
            }

            fun notifySpeaking(speaking: Boolean) {
                if (speaking == wasSpeaking) return
                wasSpeaking = speaking
                mainHandler.post {
                    if (relayRunning.get()) {
                        methodChannel?.invokeMethod("onLocalSpeaking", speaking)
                    }
                }
            }

            resetPacket()

            while (relayRunning.get()) {
                val read = try {
                    rec.read(pcmFrame, 0, FRAME_SAMPLES)
                } catch (_: Exception) {
                    -1
                }
                if (read <= 0) continue

                if (relayMuted.get()) {
                    hangoverLeft = 0
                    resetPacket()
                    notifySpeaking(false)
                    continue
                }

                var sumSq = 0.0
                for (i in 0 until read) {
                    val v = pcmFrame[i].toDouble()
                    sumSq += v * v
                }
                val rms = sqrt(sumSq / read)
                val remoteRecentlyActive =
                    (System.currentTimeMillis() - lastPlaybackMs.get()) < 350L
                val threshold = if (remoteRecentlyActive) VAD_RMS_WHILE_PLAYING else VAD_RMS_IDLE

                if (rms >= threshold) {
                    hangoverLeft = HANGOVER_FRAMES
                }

                if (hangoverLeft > 0) {
                    hangoverLeft--
                    notifySpeaking(true)
                    for (i in 0 until read) {
                        packetOut.write(linearToMuLaw(pcmFrame[i]).toInt() and 0xFF)
                    }
                    framesInPacket++
                    if (framesInPacket >= PACKET_FRAMES) {
                        flushPacket()
                    }
                } else {
                    if (framesInPacket >= 3) {
                        flushPacket()
                    } else if (framesInPacket > 0) {
                        resetPacket()
                    }
                    notifySpeaking(false)
                }
            }
        }, "MelowVoiceCapture").apply { start() }
    }

    private fun enqueueIncomingFrame(b64: String) {
        val exec = playbackExecutor ?: return
        val track = audioTrack ?: return
        exec.execute {
            if (!relayRunning.get()) return@execute
            try {
                val raw = Base64.decode(b64, Base64.DEFAULT)
                if (raw.size <= 4) return@execute
                // Verify MU08 8kHz G.711 u-law magic header
                if (raw[0] != MAGIC_MULAW[0] ||
                    raw[1] != MAGIC_MULAW[1] ||
                    raw[2] != MAGIC_MULAW[2] ||
                    raw[3] != MAGIC_MULAW[3]
                ) {
                    return@execute
                }
                val sampleCount = raw.size - 4
                val pcm = ShortArray(sampleCount)
                for (i in 0 until sampleCount) {
                    pcm[i] = muLawToLinear(raw[i + 4])
                }
                lastPlaybackMs.set(System.currentTimeMillis())
                track.write(pcm, 0, pcm.size)
                lastPlaybackMs.set(System.currentTimeMillis())
            } catch (_: Exception) {
            }
        }
    }

    private fun stopFullDuplexEngine() {
        relayRunning.set(false)
        try {
            captureThread?.join(250)
        } catch (_: Exception) {
        }
        captureThread = null

        try {
            playbackExecutor?.shutdownNow()
        } catch (_: Exception) {
        }
        playbackExecutor = null

        try {
            echoCanceler?.release()
        } catch (_: Exception) {
        }
        echoCanceler = null

        try {
            noiseSuppressor?.release()
        } catch (_: Exception) {
        }
        noiseSuppressor = null

        try {
            autoGainControl?.release()
        } catch (_: Exception) {
        }
        autoGainControl = null

        try {
            audioRecord?.stop()
        } catch (_: Exception) {
        }
        try {
            audioRecord?.release()
        } catch (_: Exception) {
        }
        audioRecord = null

        try {
            audioTrack?.pause()
            audioTrack?.flush()
            audioTrack?.stop()
        } catch (_: Exception) {
        }
        try {
            audioTrack?.release()
        } catch (_: Exception) {
        }
        audioTrack = null
    }

    // Standard ITU-T G.711 u-law encoder (16-bit signed linear PCM -> 8-bit u-law)
    private fun linearToMuLaw(sample: Short): Byte {
        var pcm = sample.toInt()
        val mask: Int
        if (pcm < 0) {
            pcm = -pcm
            mask = 0x7F
        } else {
            mask = 0xFF
        }
        if (pcm > 32635) pcm = 32635
        pcm += 132

        var seg = 0
        var shifted = pcm shr 7
        while (shifted > 1 && seg < 7) {
            shifted = shifted shr 1
            seg++
        }
        val mantissa = (pcm shr (seg + 3)) and 0x0F
        val uval = (seg shl 4) or mantissa
        return (uval xor mask).toByte()
    }

    // Standard ITU-T G.711 u-law decoder (8-bit u-law -> 16-bit signed linear PCM)
    private fun muLawToLinear(uByte: Byte): Short {
        val u = uByte.toInt().inv() and 0xFF
        val sign = u and 0x80
        val exponent = (u shr 4) and 0x07
        val mantissa = u and 0x0F
        var sample = ((mantissa shl 3) + 132) shl exponent
        sample -= 132
        return (if (sign != 0) -sample else sample).toShort()
    }

    override fun onResume() {
        super.onResume()
        currentInstance = this
        isInForeground = true
    }

    override fun onPause() {
        isInForeground = false
        super.onPause()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIncomingCallAnswerIntent(intent)
    }

    private fun handleIncomingCallAnswerIntent(intent: Intent?) {
        if (intent == null) return
        val navAction = intent.getStringExtra(MelowNotificationHelper.EXTRA_NAV_ACTION)
        if (!navAction.isNullOrEmpty()) {
            val callId = intent.getStringExtra(MelowNotificationHelper.EXTRA_CALL_ID)
            if (navAction == "answer_call" && !callId.isNullOrEmpty()) {
                MelowNotificationHelper.cancelCallNotification(this, callId)
            }
            val ev = mapOf(
                "action" to navAction,
                "callId" to callId,
                "callerUid" to intent.getStringExtra(MelowNotificationHelper.EXTRA_CALLER_UID),
                "callerName" to intent.getStringExtra(MelowNotificationHelper.EXTRA_CALLER_NAME),
                "callType" to intent.getStringExtra(MelowNotificationHelper.EXTRA_CALL_TYPE),
                "callScope" to intent.getStringExtra(MelowNotificationHelper.EXTRA_CALL_SCOPE),
                "chatId" to intent.getStringExtra(MelowNotificationHelper.EXTRA_CHAT_ID),
                "friendUid" to intent.getStringExtra(MelowNotificationHelper.EXTRA_FRIEND_UID),
                "friendName" to intent.getStringExtra(MelowNotificationHelper.EXTRA_FRIEND_NAME),
                "groupId" to intent.getStringExtra(MelowNotificationHelper.EXTRA_GROUP_ID),
                "groupName" to intent.getStringExtra(MelowNotificationHelper.EXTRA_GROUP_NAME)
            )
            intent.removeExtra(MelowNotificationHelper.EXTRA_NAV_ACTION)
            intent.removeExtra(MelowNotificationHelper.EXTRA_AUTO_ANSWER_CALL_ID)
            pendingNavEvent = ev
            mainHandler.post {
                notifChannel?.invokeMethod("onNotificationNavigation", ev)
            }
            return
        }

        // Legacy fallback when only EXTRA_AUTO_ANSWER_CALL_ID is present
        val callId = intent.getStringExtra(MelowNotificationHelper.EXTRA_AUTO_ANSWER_CALL_ID)
        if (!callId.isNullOrEmpty()) {
            intent.removeExtra(MelowNotificationHelper.EXTRA_AUTO_ANSWER_CALL_ID)
            MelowNotificationHelper.cancelCallNotification(this, callId)
            pendingAutoAnswerCallId = callId
            mainHandler.post {
                notifChannel?.invokeMethod("onAnswerCallFromNotification", callId)
            }
        }
    }

    private fun tryEnterPipMode(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        if (!packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)) return false
        return try {
            val builder = PictureInPictureParams.Builder()
                .setAspectRatio(Rational(9, 16))
            enterPictureInPictureMode(builder.build())
            true
        } catch (_: Exception) {
            false
        }
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (isVideoCallActiveForPip && pipEnabledForCall) {
            tryEnterPipMode()
        }
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        mainHandler.post {
            notifChannel?.invokeMethod("onPipModeChanged", isInPictureInPictureMode)
        }
    }

    private fun queryAvailableAudioRoutes(am: AudioManager): List<String> {
        val routes = mutableListOf("speaker", "earpiece")
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val hasBt = am.availableCommunicationDevices.any {
                    it.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO ||
                        it.type == AudioDeviceInfo.TYPE_BLE_HEADSET
                }
                if (hasBt) routes.add("bluetooth")
            } else {
                @Suppress("DEPRECATION")
                if (am.isBluetoothScoAvailableOffCall) {
                    routes.add("bluetooth")
                }
            }
        } catch (_: Exception) {
        }
        return routes
    }

    private fun applyAudioRoute(am: AudioManager, route: String) {
        when (route) {
            "bluetooth" -> {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    try {
                        val btDev = am.availableCommunicationDevices.firstOrNull {
                            it.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO ||
                                it.type == AudioDeviceInfo.TYPE_BLE_HEADSET
                        }
                        if (btDev != null) {
                            am.setCommunicationDevice(btDev)
                            return
                        }
                    } catch (_: Exception) {
                    }
                }
                @Suppress("DEPRECATION")
                try {
                    am.isSpeakerphoneOn = false
                    am.startBluetoothSco()
                    am.isBluetoothScoOn = true
                } catch (_: Exception) {
                }
            }
            "earpiece" -> {
                applySpeakerRouting(am, false)
            }
            else -> {
                applySpeakerRouting(am, true)
            }
        }
    }

    private fun startVoiceNoteRecorder() {
        stopVoiceNoteRecorder(cancel = true)
        if (ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.RECORD_AUDIO
            ) != PackageManager.PERMISSION_GRANTED
        ) {
            throw SecurityException("Microphone permission is required to record voice messages.")
        }

        val minBuf = AudioRecord.getMinBufferSize(
            SAMPLE_RATE,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT
        ).coerceAtLeast(FRAME_SAMPLES * 8)

        val rec = AudioRecord(
            MediaRecorder.AudioSource.MIC,
            SAMPLE_RATE,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT,
            minBuf * 2
        )
        if (rec.state != AudioRecord.STATE_INITIALIZED) {
            rec.release()
            throw IllegalStateException("Could not initialize microphone for voice message.")
        }

        val out = ByteArrayOutputStream(SAMPLE_RATE * 15)
        out.write(MAGIC_MULAW)
        voiceNoteBuffer = out
        voiceNoteRecord = rec
        voiceNoteStartMs = System.currentTimeMillis()
        voiceNoteRecording.set(true)
        rec.startRecording()

        voiceNoteThread = Thread({
            Process.setThreadPriority(Process.THREAD_PRIORITY_AUDIO)
            val pcm = ShortArray(FRAME_SAMPLES)
            var tick = 0
            while (voiceNoteRecording.get()) {
                val read = try {
                    rec.read(pcm, 0, FRAME_SAMPLES)
                } catch (_: Exception) {
                    -1
                }
                if (read <= 0) continue

                var sumSq = 0.0
                for (i in 0 until read) {
                    val s = pcm[i]
                    sumSq += s.toDouble() * s.toDouble()
                    out.write(linearToMuLaw(s).toInt() and 0xFF)
                }
                tick++
                if (tick % 4 == 0) {
                    val rms = (sqrt(sumSq / read) / 8000.0).coerceIn(0.05, 1.0)
                    val elapsedMs = System.currentTimeMillis() - voiceNoteStartMs
                    mainHandler.post {
                        if (voiceNoteRecording.get()) {
                            methodChannel?.invokeMethod(
                                "onVoiceNoteWaveform",
                                mapOf("amplitude" to rms, "elapsedMs" to elapsedMs)
                            )
                        }
                    }
                    // Auto-stop at 40 seconds so base64 stays well within Firestore 320 KB message limit
                    if (elapsedMs >= 40_000L) {
                        break
                    }
                }
            }
        }, "MelowVoiceNoteRecorder").apply { start() }
    }

    private fun stopVoiceNoteRecorder(cancel: Boolean): Map<String, Any>? {
        val wasRecording = voiceNoteRecording.getAndSet(false)
        try {
            voiceNoteThread?.join(250)
        } catch (_: Exception) {
        }
        voiceNoteThread = null

        try {
            voiceNoteRecord?.stop()
        } catch (_: Exception) {
        }
        try {
            voiceNoteRecord?.release()
        } catch (_: Exception) {
        }
        voiceNoteRecord = null

        val out = voiceNoteBuffer
        voiceNoteBuffer = null
        if (!wasRecording || cancel || out == null) return null

        val bytes = out.toByteArray()
        if (bytes.size <= 160) return null
        val durationMs = ((bytes.size - 4) * 1000L / SAMPLE_RATE).coerceAtLeast(500L)
        val b64 = Base64.encodeToString(bytes, Base64.NO_WRAP)
        return mapOf(
            "audioBase64" to b64,
            "durationMs" to durationMs
        )
    }

    private fun playVoiceNoteAudio(b64: String, speed: Double) {
        stopVoiceNoteAudio()
        if (b64.isEmpty()) return
        voiceNotePlaying.set(true)
        Thread({
            try {
                val raw = Base64.decode(b64, Base64.DEFAULT)
                if (raw.size <= 4) return@Thread
                val hasHeader = raw[0] == MAGIC_MULAW[0] &&
                    raw[1] == MAGIC_MULAW[1] &&
                    raw[2] == MAGIC_MULAW[2] &&
                    raw[3] == MAGIC_MULAW[3]
                val offset = if (hasHeader) 4 else 0
                val sampleCount = raw.size - offset
                val pcm = ShortArray(sampleCount)
                for (i in 0 until sampleCount) {
                    pcm[i] = muLawToLinear(raw[i + offset])
                }

                val effectiveRate = (SAMPLE_RATE * speed).toInt().coerceIn(6000, 16000)
                val minBuf = AudioTrack.getMinBufferSize(
                    effectiveRate,
                    AudioFormat.CHANNEL_OUT_MONO,
                    AudioFormat.ENCODING_PCM_16BIT
                ).coerceAtLeast(FRAME_SAMPLES * 4)

                val track = AudioTrack.Builder()
                    .setAudioAttributes(
                        AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_MEDIA)
                            .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                            .build()
                    )
                    .setAudioFormat(
                        AudioFormat.Builder()
                            .setSampleRate(effectiveRate)
                            .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                            .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                            .build()
                    )
                    .setBufferSizeInBytes(minBuf * 2)
                    .setTransferMode(AudioTrack.MODE_STREAM)
                    .build()

                voiceNoteTrack = track
                track.play()

                var pos = 0
                val chunk = 320
                while (voiceNotePlaying.get() && pos < pcm.size) {
                    val toWrite = (pcm.size - pos).coerceAtMost(chunk)
                    track.write(pcm, pos, toWrite)
                    pos += toWrite
                    val prog = pos.toDouble() / pcm.size.toDouble()
                    mainHandler.post {
                        methodChannel?.invokeMethod("onVoiceNoteProgress", prog)
                    }
                }
                mainHandler.post {
                    methodChannel?.invokeMethod("onVoiceNoteCompleted", true)
                }
            } catch (_: Exception) {
            } finally {
                stopVoiceNoteAudio()
            }
        }, "MelowVoiceNotePlayer").start()
    }

    private fun stopVoiceNoteAudio() {
        voiceNotePlaying.set(false)
        try {
            voiceNoteTrack?.pause()
            voiceNoteTrack?.flush()
            voiceNoteTrack?.stop()
        } catch (_: Exception) {
        }
        try {
            voiceNoteTrack?.release()
        } catch (_: Exception) {
        }
        voiceNoteTrack = null
    }

    override fun onDestroy() {
        if (currentInstance === this) {
            currentInstance = null
        }
        isInForeground = false
        stopVoiceNoteRecorder(cancel = true)
        stopVoiceNoteAudio()
        stopFullDuplexEngine()
        super.onDestroy()
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_RECORD_AUDIO) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingMicResult?.success(granted)
            pendingMicResult = null
        } else if (requestCode == REQ_POST_NOTIFICATIONS) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingNotifResult?.success(granted)
            pendingNotifResult = null
        } else if (requestCode == REQ_CAMERA) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingCameraResult?.success(granted)
            pendingCameraResult = null
        }
    }
}
