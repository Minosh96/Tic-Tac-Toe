package com.melowlabs.melow_tic_tac_toe

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.Ringtone
import android.media.RingtoneManager
import android.os.Build
import android.os.PowerManager
import android.os.VibrationEffect
import android.os.Vibrator
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.RemoteInput
import androidx.core.content.ContextCompat
import com.google.firebase.FirebaseApp
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.firestore.FieldValue
import com.google.firebase.firestore.FirebaseFirestore

/**
 * WhatsApp-Style Native Notification & Call Management Engine:
 * - Separate Notification Channels:
 *   1. Incoming Voice Calls (high priority, ringtone, full-screen intent, Accept / Decline)
 *   2. Ongoing Active Call (chronometer timer, Mute / Unmute, End Call, Return to Call)
 *   3. Chat Messages (Direct Reply via RemoteInput, Mark as Read, per-conversation grouping)
 *   4. Game Invitations & Tournament Alerts (separate channel so messages/invites never clobber calls)
 * - Atomic de-duplication so an incoming call or message never posts duplicate alerts.
 * - Safe lock-screen & background deep-link payload queuing (`EXTRA_NAV_ACTION`, `EXTRA_CALL_ID`,
 *   `EXTRA_CHAT_ID`, `EXTRA_FRIEND_UID`, `EXTRA_FRIEND_NAME`, `EXTRA_GROUP_ID`).
 */
object MelowNotificationHelper {
    const val NOTIF_CH_MESSAGES = "melow_messages_v3"
    const val NOTIF_CH_CALLS = "melow_calls_v3"
    const val NOTIF_CH_ACTIVE_CALL = "melow_ongoing_call_v3"
    const val NOTIF_CH_INVITES = "melow_game_invites_v3"
    const val NOTIF_CH_SERVICE = "melow_realtime_standby"

    const val ONGOING_CALL_NOTIF_ID = 299999

    const val ACTION_DECLINE_CALL = "com.melowlabs.melow_tic_tac_toe.ACTION_DECLINE_CALL"
    const val ACTION_END_ACTIVE_CALL = "com.melowlabs.melow_tic_tac_toe.ACTION_END_ACTIVE_CALL"
    const val ACTION_TOGGLE_MUTE_CALL = "com.melowlabs.melow_tic_tac_toe.ACTION_TOGGLE_MUTE_CALL"
    const val ACTION_TOGGLE_CAMERA_CALL = "com.melowlabs.melow_tic_tac_toe.ACTION_TOGGLE_CAMERA_CALL"
    const val ACTION_DIRECT_REPLY = "com.melowlabs.melow_tic_tac_toe.ACTION_DIRECT_REPLY"
    const val ACTION_MARK_CHAT_READ = "com.melowlabs.melow_tic_tac_toe.ACTION_MARK_CHAT_READ"

    const val KEY_TEXT_REPLY = "key_melow_direct_reply_text"

    const val EXTRA_NAV_ACTION = "extra_nav_action" // answer_call | view_call | open_chat | open_group | open_invites
    const val EXTRA_CALL_ID = "extra_call_id"
    const val EXTRA_CALLER_UID = "extra_caller_uid"
    const val EXTRA_CALLER_NAME = "extra_caller_name"
    const val EXTRA_CALL_TYPE = "extra_call_type" // voice | video
    const val EXTRA_CALL_SCOPE = "extra_call_scope" // individual | group
    const val EXTRA_AUTO_ANSWER_CALL_ID = "extra_auto_answer_call_id"
    const val EXTRA_CHAT_ID = "extra_chat_id"
    const val EXTRA_FRIEND_UID = "extra_friend_uid"
    const val EXTRA_FRIEND_NAME = "extra_friend_name"
    const val EXTRA_GROUP_ID = "extra_group_id"
    const val EXTRA_GROUP_NAME = "extra_group_name"
    const val EXTRA_SENDER_NAME = "extra_sender_name"

    @Volatile
    private var activeRingtone: Ringtone? = null

    @Volatile
    private var currentlyRingingCallId: String? = null

    fun ensureChannels(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        val msgChannel = NotificationChannel(
            NOTIF_CH_MESSAGES,
            "Chat Messages",
            NotificationManager.IMPORTANCE_HIGH
        ).apply {
            description = "Instant heads-up alerts & direct replies for 1-on-1 and group chats"
            enableVibration(true)
            vibrationPattern = longArrayOf(0, 220, 120, 220)
            setShowBadge(true)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
        }
        nm.createNotificationChannel(msgChannel)

        val ringtoneUri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
        val callAudioAttr = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()
        val callChannel = NotificationChannel(
            NOTIF_CH_CALLS,
            "Incoming Voice Calls",
            NotificationManager.IMPORTANCE_HIGH
        ).apply {
            description = "Incoming 1-on-1 and Group voice calls"
            enableVibration(true)
            vibrationPattern = longArrayOf(0, 600, 350, 600, 350, 600)
            setSound(ringtoneUri, callAudioAttr)
            setShowBadge(true)
            setBypassDnd(true)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
        }
        nm.createNotificationChannel(callChannel)

        val activeCallChannel = NotificationChannel(
            NOTIF_CH_ACTIVE_CALL,
            "Ongoing Voice Call",
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = "Controls for an active voice call in progress"
            setShowBadge(false)
            enableVibration(false)
            setSound(null, null)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
        }
        nm.createNotificationChannel(activeCallChannel)

        val inviteChannel = NotificationChannel(
            NOTIF_CH_INVITES,
            "Game Invitations & Friend Requests",
            NotificationManager.IMPORTANCE_HIGH
        ).apply {
            description = "Match challenges, tournament reminders, and friend requests"
            enableVibration(true)
            setShowBadge(true)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
        }
        nm.createNotificationChannel(inviteChannel)

        val serviceChannel = NotificationChannel(
            NOTIF_CH_SERVICE,
            "Real-Time Call & Message Standby",
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = "Keeps Melow ready to receive incoming voice calls and messages while locked"
            setShowBadge(false)
            enableVibration(false)
            setSound(null, null)
            lockscreenVisibility = Notification.VISIBILITY_SECRET
        }
        nm.createNotificationChannel(serviceChannel)
    }

    fun canPostNotifications(context: Context): Boolean {
        return Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            ContextCompat.checkSelfPermission(
                context,
                android.Manifest.permission.POST_NOTIFICATIONS
            ) == PackageManager.PERMISSION_GRANTED
    }

    fun wakeScreen(context: Context, durationMs: Long) {
        try {
            val pm = context.getSystemService(Context.POWER_SERVICE) as PowerManager
            if (!pm.isInteractive) {
                @Suppress("DEPRECATION")
                val wl = pm.newWakeLock(
                    PowerManager.SCREEN_BRIGHT_WAKE_LOCK or
                        PowerManager.ACQUIRE_CAUSES_WAKEUP or
                        PowerManager.ON_AFTER_RELEASE,
                    "melow:alert_wake"
                )
                wl.acquire(durationMs)
            }
        } catch (_: Exception) {
        }
    }

    fun createOpenAppPendingIntent(
        context: Context,
        reqCode: Int,
        autoAnswerCallId: String? = null,
        navAction: String? = null,
        callId: String? = null,
        callerUid: String? = null,
        callerName: String? = null,
        callType: String? = null,
        callScope: String? = null,
        chatId: String? = null,
        friendUid: String? = null,
        friendName: String? = null,
        groupId: String? = null,
        groupName: String? = null
    ): PendingIntent {
        val intent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_CLEAR_TOP
            if (!autoAnswerCallId.isNullOrEmpty()) {
                putExtra(EXTRA_AUTO_ANSWER_CALL_ID, autoAnswerCallId)
            }
            if (!navAction.isNullOrEmpty()) {
                putExtra(EXTRA_NAV_ACTION, navAction)
            }
            if (!callId.isNullOrEmpty()) {
                putExtra(EXTRA_CALL_ID, callId)
            }
            if (!callerUid.isNullOrEmpty()) {
                putExtra(EXTRA_CALLER_UID, callerUid)
            }
            if (!callerName.isNullOrEmpty()) {
                putExtra(EXTRA_CALLER_NAME, callerName)
            }
            if (!callType.isNullOrEmpty()) {
                putExtra(EXTRA_CALL_TYPE, callType)
            }
            if (!callScope.isNullOrEmpty()) {
                putExtra(EXTRA_CALL_SCOPE, callScope)
            }
            if (!chatId.isNullOrEmpty()) {
                putExtra(EXTRA_CHAT_ID, chatId)
            }
            if (!friendUid.isNullOrEmpty()) {
                putExtra(EXTRA_FRIEND_UID, friendUid)
            }
            if (!friendName.isNullOrEmpty()) {
                putExtra(EXTRA_FRIEND_NAME, friendName)
            }
            if (!groupId.isNullOrEmpty()) {
                putExtra(EXTRA_GROUP_ID, groupId)
            }
            if (!groupName.isNullOrEmpty()) {
                putExtra(EXTRA_GROUP_NAME, groupName)
            }
        }
        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        return PendingIntent.getActivity(context, reqCode, intent, flags)
    }

    private fun createDeclineCallPendingIntent(context: Context, callId: String): PendingIntent {
        val intent = Intent(context, MelowNotificationActionReceiver::class.java).apply {
            action = ACTION_DECLINE_CALL
            putExtra(EXTRA_CALL_ID, callId)
        }
        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        return PendingIntent.getBroadcast(context, callNotificationId(callId) + 1, intent, flags)
    }

    private fun createDirectReplyPendingIntent(
        context: Context,
        notifId: Int,
        chatId: String,
        friendUid: String,
        groupId: String?
    ): PendingIntent {
        val intent = Intent(context, MelowNotificationActionReceiver::class.java).apply {
            action = ACTION_DIRECT_REPLY
            putExtra("notif_id", notifId)
            putExtra(EXTRA_CHAT_ID, chatId)
            putExtra(EXTRA_FRIEND_UID, friendUid)
            if (!groupId.isNullOrEmpty()) {
                putExtra(EXTRA_GROUP_ID, groupId)
            }
        }
        // Direct Reply with RemoteInput MUST use FLAG_MUTABLE on Android 12+ (API 31+)
        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        return PendingIntent.getBroadcast(context, notifId + 10, intent, flags)
    }

    private fun createMarkReadPendingIntent(
        context: Context,
        notifId: Int,
        chatId: String,
        groupId: String?
    ): PendingIntent {
        val intent = Intent(context, MelowNotificationActionReceiver::class.java).apply {
            action = ACTION_MARK_CHAT_READ
            putExtra("notif_id", notifId)
            putExtra(EXTRA_CHAT_ID, chatId)
            if (!groupId.isNullOrEmpty()) {
                putExtra(EXTRA_GROUP_ID, groupId)
            }
        }
        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        return PendingIntent.getBroadcast(context, notifId + 20, intent, flags)
    }

    fun messageNotificationId(chatId: String): Int =
        100000 + (chatId.hashCode() and 0x7FFF)

    fun inviteNotificationId(inviteKey: String): Int =
        150000 + (inviteKey.hashCode() and 0x7FFF)

    fun callNotificationId(callId: String): Int =
        200000 + (callId.hashCode() and 0x7FFF)

    /**
     * Shows a WhatsApp-style Message Notification with Direct Reply (`RemoteInput`),
     * `Mark as Read` action, conversation grouping, and deep-link navigation to the exact chat.
     */
    fun showMessageNotification(
        context: Context,
        notifId: Int,
        title: String,
        body: String,
        count: Int,
        chatId: String? = null,
        friendUid: String? = null,
        friendName: String? = null,
        groupId: String? = null,
        isInvite: Boolean = false
    ) {
        if (!canPostNotifications(context)) return
        ensureChannels(context)
        wakeScreen(context, 4000L)

        val navAction = when {
            !groupId.isNullOrEmpty() -> "open_group"
            !friendUid.isNullOrEmpty() || !chatId.isNullOrEmpty() -> "open_chat"
            isInvite -> "open_invites"
            else -> "open_chat"
        }

        val openPending = createOpenAppPendingIntent(
            context = context,
            reqCode = notifId,
            navAction = navAction,
            chatId = chatId,
            friendUid = friendUid,
            friendName = friendName ?: title,
            groupId = groupId
        )

        val channelId = if (isInvite) NOTIF_CH_INVITES else NOTIF_CH_MESSAGES
        val builder = NotificationCompat.Builder(context, channelId)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setCategory(if (isInvite) NotificationCompat.CATEGORY_SOCIAL else NotificationCompat.CATEGORY_MESSAGE)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setDefaults(NotificationCompat.DEFAULT_ALL)
            .setAutoCancel(true)
            .setNumber(count)
            .setGroup(if (isInvite) "melow_group_invites" else "melow_group_chat_${chatId ?: groupId ?: notifId}")
            .setContentIntent(openPending)

        // Attach Direct Reply & Mark as Read actions for 1-on-1 and Group chat messages!
        if (!isInvite && (!chatId.isNullOrEmpty() || !groupId.isNullOrEmpty())) {
            val remoteInput = RemoteInput.Builder(KEY_TEXT_REPLY)
                .setLabel("Reply…")
                .build()
            val replyPending = createDirectReplyPendingIntent(
                context = context,
                notifId = notifId,
                chatId = chatId ?: "",
                friendUid = friendUid ?: "",
                groupId = groupId
            )
            val replyAction = NotificationCompat.Action.Builder(
                android.R.drawable.ic_menu_send,
                "Reply",
                replyPending
            )
                .addRemoteInput(remoteInput)
                .setAllowGeneratedReplies(true)
                .build()

            val markReadPending = createMarkReadPendingIntent(
                context = context,
                notifId = notifId,
                chatId = chatId ?: "",
                groupId = groupId
            )
            val markReadAction = NotificationCompat.Action.Builder(
                android.R.drawable.ic_menu_view,
                "Mark as Read",
                markReadPending
            ).build()

            builder.addAction(replyAction)
            builder.addAction(markReadAction)
        }

        try {
            NotificationManagerCompat.from(context).notify(notifId, builder.build())
        } catch (_: SecurityException) {
        }
    }

    /**
     * Shows a WhatsApp-style Incoming Voice Call notification with de-duplication,
     * lock-screen full-screen intent, continuous ringtone, and Accept / Decline buttons.
     * Tapping the notification body opens the incoming call screen; tapping Accept answers directly.
     */
    fun showCallNotification(
        context: Context,
        callId: String,
        callerName: String,
        isGroupCall: Boolean = false,
        groupName: String? = null,
        groupId: String? = null,
        isVideoCall: Boolean = false,
        callerUid: String? = null
    ) {
        if (!canPostNotifications(context)) return
        // De-duplicate so we don't restart the ringtone or re-post for the same ringing callId
        if (currentlyRingingCallId == callId) return
        currentlyRingingCallId = callId

        ensureChannels(context)
        wakeScreen(context, 15000L)
        startRingingTone(context)

        val id = callNotificationId(callId)
        val callTypeStr = if (isVideoCall) "video" else "voice"
        val callScopeStr = if (isGroupCall) "group" else "individual"
        val viewCallPending = createOpenAppPendingIntent(
            context = context,
            reqCode = id,
            navAction = "view_call",
            callId = callId,
            callerUid = callerUid,
            callerName = callerName,
            callType = callTypeStr,
            callScope = callScopeStr,
            groupId = groupId,
            groupName = groupName
        )
        val acceptCallPending = createOpenAppPendingIntent(
            context = context,
            reqCode = id + 2,
            navAction = "answer_call",
            callId = callId,
            callerUid = callerUid,
            callerName = callerName,
            callType = callTypeStr,
            callScope = callScopeStr,
            groupId = groupId,
            groupName = groupName
        )
        val declinePending = createDeclineCallPendingIntent(context, callId)

        val title = when {
            isGroupCall && isVideoCall -> "📹 Incoming Group Video Call (${groupName ?: "Group"})"
            isGroupCall -> "📞 Incoming Group Voice Call (${groupName ?: "Group"})"
            isVideoCall -> "📹 Incoming Video Call"
            else -> "📞 Incoming Voice Call"
        }
        val body = when {
            isGroupCall && isVideoCall -> "$callerName started a Group Video Call • Tap Accept to join!"
            isGroupCall -> "$callerName started a Group Voice Call • Tap Accept to join!"
            isVideoCall -> "$callerName is inviting you to a Video Call on Melow"
            else -> "$callerName is calling you on Melow Tic Tac Toe"
        }

        val builder = NotificationCompat.Builder(context, NOTIF_CH_CALLS)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setFullScreenIntent(viewCallPending, true)
            .setAutoCancel(false)
            .setOngoing(true)
            .setDefaults(NotificationCompat.DEFAULT_VIBRATE)
            .setContentIntent(viewCallPending)
            .addAction(
                android.R.drawable.ic_menu_close_clear_cancel,
                "Decline",
                declinePending
            )
            .addAction(
                android.R.drawable.ic_menu_call,
                "Accept",
                acceptCallPending
            )

        val notification = builder.build().apply {
            flags = flags or Notification.FLAG_INSISTENT
        }
        try {
            NotificationManagerCompat.from(context).notify(id, notification)
        } catch (_: SecurityException) {
        }
    }

    /**
     * Shows an ongoing Active Voice Call notification in the Android notification shade
     * with live chronometer duration, Return to Call, Mute/Unmute, and End Call actions.
     * Uses a distinct notification ID (`ONGOING_CALL_NOTIF_ID`) so incoming messages never replace it!
     */
    fun showOngoingCallNotification(
        context: Context,
        callId: String,
        participantName: String,
        isMuted: Boolean,
        connectedAtEpochMs: Long,
        isGroupCall: Boolean = false,
        groupId: String? = null,
        isVideoCall: Boolean = false,
        isCameraOff: Boolean = false
    ) {
        if (!canPostNotifications(context)) return
        ensureChannels(context)
        stopRingingTone()
        if (currentlyRingingCallId == callId) {
            currentlyRingingCallId = null
        }
        NotificationManagerCompat.from(context).cancel(callNotificationId(callId))

        val returnPending = createOpenAppPendingIntent(
            context = context,
            reqCode = ONGOING_CALL_NOTIF_ID,
            navAction = "view_call",
            callId = callId,
            callType = if (isVideoCall) "video" else "voice",
            callScope = if (isGroupCall) "group" else "individual",
            groupId = groupId
        )

        val muteIntent = Intent(context, MelowNotificationActionReceiver::class.java).apply {
            action = ACTION_TOGGLE_MUTE_CALL
            putExtra(EXTRA_CALL_ID, callId)
        }
        val cameraIntent = Intent(context, MelowNotificationActionReceiver::class.java).apply {
            action = ACTION_TOGGLE_CAMERA_CALL
            putExtra(EXTRA_CALL_ID, callId)
        }
        val endIntent = Intent(context, MelowNotificationActionReceiver::class.java).apply {
            action = ACTION_END_ACTIVE_CALL
            putExtra(EXTRA_CALL_ID, callId)
            if (!groupId.isNullOrEmpty()) {
                putExtra(EXTRA_GROUP_ID, groupId)
            }
        }
        val piFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        val mutePending = PendingIntent.getBroadcast(context, ONGOING_CALL_NOTIF_ID + 1, muteIntent, piFlags)
        val endPending = PendingIntent.getBroadcast(context, ONGOING_CALL_NOTIF_ID + 2, endIntent, piFlags)
        val cameraPending = PendingIntent.getBroadcast(context, ONGOING_CALL_NOTIF_ID + 3, cameraIntent, piFlags)

        val title = when {
            isGroupCall && isVideoCall -> "📹 Group Video Call • $participantName"
            isGroupCall -> "🎙️ Active Group Voice Call • $participantName"
            isVideoCall -> "📹 Ongoing Video Call • $participantName"
            else -> "🎙️ Ongoing Voice Call • $participantName"
        }
        val sub = when {
            isVideoCall && isCameraOff && isMuted -> "Camera off & muted • Tap to return to call"
            isVideoCall && isCameraOff -> "Camera off • Tap to return to video call"
            isVideoCall && isMuted -> "Microphone muted • Tap to return to video call"
            isVideoCall -> "Video call in progress • Tap to return"
            isMuted -> "Microphone muted • Tap to return to call"
            else -> "Voice call in progress • Tap to return to call"
        }

        val builder = NotificationCompat.Builder(context, NOTIF_CH_ACTIVE_CALL)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText(sub)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setOngoing(true)
            .setAutoCancel(false)
            .setUsesChronometer(true)
            .setWhen(if (connectedAtEpochMs > 0L) connectedAtEpochMs else System.currentTimeMillis())
            .setContentIntent(returnPending)
            .addAction(
                android.R.drawable.ic_btn_speak_now,
                if (isMuted) "Unmute" else "Mute",
                mutePending
            )

        if (isVideoCall) {
            builder.addAction(
                android.R.drawable.ic_menu_camera,
                if (isCameraOff) "Camera On" else "Camera Off",
                cameraPending
            )
        }

        builder.addAction(
            android.R.drawable.ic_menu_close_clear_cancel,
            "End Call",
            endPending
        )

        try {
            NotificationManagerCompat.from(context).notify(ONGOING_CALL_NOTIF_ID, builder.build())
        } catch (_: SecurityException) {
        }
    }

    fun cancelOngoingCallNotification(context: Context) {
        NotificationManagerCompat.from(context).cancel(ONGOING_CALL_NOTIF_ID)
    }

    fun cancelCallNotification(context: Context, callId: String) {
        if (currentlyRingingCallId == callId || callId.isEmpty()) {
            currentlyRingingCallId = null
            stopRingingTone()
        }
        if (callId.isNotEmpty()) {
            NotificationManagerCompat.from(context).cancel(callNotificationId(callId))
        }
    }

    private fun startRingingTone(context: Context) {
        try {
            stopRingingTone()
            val uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
            val r = RingtoneManager.getRingtone(context.applicationContext, uri)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                r?.isLooping = true
            }
            r?.play()
            activeRingtone = r

            val vib = context.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
            if (vib != null && vib.hasVibrator()) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    vib.vibrate(
                        VibrationEffect.createWaveform(
                            longArrayOf(0, 600, 400, 600, 400, 600),
                            -1
                        )
                    )
                } else {
                    @Suppress("DEPRECATION")
                    vib.vibrate(longArrayOf(0, 600, 400, 600, 400, 600), -1)
                }
            }
        } catch (_: Exception) {
        }
    }

    fun stopRingingTone() {
        try {
            activeRingtone?.stop()
        } catch (_: Exception) {
        }
        activeRingtone = null
    }
}

/**
 * Handles background notification actions without requiring the user to manually open Melow:
 * - Decline Incoming Call
 * - End Active Call
 * - Toggle Mute on Active Call
 * - Direct Reply from Message Notification (`RemoteInput`)
 * - Mark Conversation as Read from Message Notification
 * - Boot / Package Replaced restart of `MelowRealtimeAlertService`
 */
class MelowNotificationActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        val action = intent?.action ?: return
        when (action) {
            MelowNotificationHelper.ACTION_DECLINE_CALL -> {
                val callId = intent.getStringExtra(MelowNotificationHelper.EXTRA_CALL_ID) ?: return
                MelowNotificationHelper.cancelCallNotification(context, callId)
                try {
                    if (FirebaseApp.getApps(context).isEmpty()) {
                        FirebaseApp.initializeApp(context)
                    }
                    val db = FirebaseFirestore.getInstance(FirebaseApp.getInstance(), "melow-game")
                    db.collection("calls").document(callId).update(
                        mapOf(
                            "status" to "declined",
                            "updatedAt" to FieldValue.serverTimestamp()
                        )
                    )
                } catch (_: Exception) {
                }
            }

            MelowNotificationHelper.ACTION_END_ACTIVE_CALL -> {
                val callId = intent.getStringExtra(MelowNotificationHelper.EXTRA_CALL_ID) ?: ""
                MelowNotificationHelper.cancelOngoingCallNotification(context)
                MelowNotificationHelper.cancelCallNotification(context, callId)
                MainActivity.dispatchNativeCallControl("endActiveCallFromNotification")
                if (callId.isNotEmpty()) {
                    try {
                        if (FirebaseApp.getApps(context).isEmpty()) {
                            FirebaseApp.initializeApp(context)
                        }
                        val db = FirebaseFirestore.getInstance(FirebaseApp.getInstance(), "melow-game")
                        db.collection("calls").document(callId).update(
                            mapOf(
                                "status" to "ended",
                                "updatedAt" to FieldValue.serverTimestamp()
                            )
                        )
                    } catch (_: Exception) {
                    }
                }
            }

            MelowNotificationHelper.ACTION_TOGGLE_MUTE_CALL -> {
                MainActivity.dispatchNativeCallControl("toggleMuteFromNotification")
            }

            MelowNotificationHelper.ACTION_TOGGLE_CAMERA_CALL -> {
                MainActivity.dispatchNativeCallControl("toggleCameraFromNotification")
            }

            MelowNotificationHelper.ACTION_MARK_CHAT_READ -> {
                val notifId = intent.getIntExtra("notif_id", 0)
                val chatId = intent.getStringExtra(MelowNotificationHelper.EXTRA_CHAT_ID) ?: ""
                if (notifId != 0) {
                    NotificationManagerCompat.from(context).cancel(notifId)
                }
                if (chatId.isNotEmpty()) {
                    try {
                        if (FirebaseApp.getApps(context).isEmpty()) {
                            FirebaseApp.initializeApp(context)
                        }
                        val uid = FirebaseAuth.getInstance().currentUser?.uid ?: return
                        val db = FirebaseFirestore.getInstance(FirebaseApp.getInstance(), "melow-game")
                        db.collection("chats").document(chatId).update(
                            mapOf(
                                "unreadBy" to FieldValue.arrayRemove(uid),
                                "unreadCounts.$uid" to 0
                            )
                        )
                    } catch (_: Exception) {
                    }
                }
            }

            MelowNotificationHelper.ACTION_DIRECT_REPLY -> {
                val remoteInput = RemoteInput.getResultsFromIntent(intent) ?: return
                val replyText = remoteInput.getCharSequence(MelowNotificationHelper.KEY_TEXT_REPLY)
                    ?.toString()?.trim() ?: return
                if (replyText.isEmpty()) return

                val notifId = intent.getIntExtra("notif_id", 0)
                val chatId = intent.getStringExtra(MelowNotificationHelper.EXTRA_CHAT_ID) ?: ""
                val friendUid = intent.getStringExtra(MelowNotificationHelper.EXTRA_FRIEND_UID) ?: ""
                val groupId = intent.getStringExtra(MelowNotificationHelper.EXTRA_GROUP_ID) ?: ""

                try {
                    if (FirebaseApp.getApps(context).isEmpty()) {
                        FirebaseApp.initializeApp(context)
                    }
                    val uid = FirebaseAuth.getInstance().currentUser?.uid ?: return
                    val db = FirebaseFirestore.getInstance(FirebaseApp.getInstance(), "melow-game")

                    db.collection("users").document(uid).get().addOnSuccessListener { userSnap ->
                        val myName = userSnap.getString("nickname")?.takeIf { it.isNotBlank() } ?: "Player"
                        val safeText = if (replyText.length > 500) replyText.substring(0, 500) else replyText

                        if (groupId.isNotEmpty()) {
                            val groupRef = db.collection("groups").document(groupId)
                            val batch = db.batch()
                            batch.set(
                                groupRef.collection("messages").document(),
                                mapOf(
                                    "senderUid" to uid,
                                    "senderName" to myName,
                                    "text" to safeText,
                                    "msgType" to "text",
                                    "createdAt" to FieldValue.serverTimestamp()
                                )
                            )
                            batch.update(
                                groupRef,
                                mapOf(
                                    "lastMessage" to safeText.take(120),
                                    "lastSenderUid" to uid,
                                    "lastSenderName" to myName,
                                    "lastMessageAt" to FieldValue.serverTimestamp(),
                                    "updatedAt" to FieldValue.serverTimestamp()
                                )
                            )
                            batch.commit()
                        } else if (chatId.isNotEmpty()) {
                            val chatRef = db.collection("chats").document(chatId)
                            val batch = db.batch()
                            batch.set(
                                chatRef.collection("messages").document(),
                                mapOf(
                                    "senderUid" to uid,
                                    "senderName" to myName,
                                    "text" to safeText,
                                    "msgType" to "text",
                                    "createdAt" to FieldValue.serverTimestamp()
                                )
                            )
                            val updates = mutableMapOf<String, Any>(
                                "lastMessage" to safeText.take(120),
                                "lastSenderUid" to uid,
                                "lastSenderName" to myName,
                                "lastMessageAt" to FieldValue.serverTimestamp(),
                                "unreadBy" to FieldValue.arrayRemove(uid),
                                "unreadCounts.$uid" to 0,
                                "updatedAt" to FieldValue.serverTimestamp()
                            )
                            if (friendUid.isNotEmpty()) {
                                updates["unreadCounts.$friendUid"] = FieldValue.increment(1)
                            }
                            batch.update(chatRef, updates)
                            batch.commit()
                        }
                    }
                } catch (_: Exception) {
                }

                if (notifId != 0) {
                    NotificationManagerCompat.from(context).cancel(notifId)
                }
            }

            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_MY_PACKAGE_REPLACED -> {
                MelowRealtimeAlertService.startIfLoggedIn(context)
            }
        }
    }
}
