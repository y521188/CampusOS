package org.campusos.campusos

import android.Manifest.permission.RECORD_AUDIO
import android.app.Activity
import android.app.AlertDialog
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * One foreground input gesture. The native recognizer owns the microphone.
 * No recording files, web bridge, model access, retries or audio handoff.
 */
internal class Dictation(private val activity: Activity) {
    private val main = Handler(Looper.getMainLooper())
    private lateinit var channel: MethodChannel
    private var active: Capture? = null
    private var dialog: AlertDialog? = null
    private var localFailed = false
    private var approvedUntil = 0L

    fun bind(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, "org.campusos/dictation")
        channel.setMethodCallHandler { call, reply ->
            val id = call.arguments as? Int
            if (id == null || id <= 0) return@setMethodCallHandler reply.error("invalid", null, null)
            when (call.method) {
                "begin" -> start(id, reply)
                "cancel", "finish" -> {
                    active?.takeIf { it.id == id }?.let {
                        if (call.method == "cancel") it.close("cancelled") else it.finish()
                    }
                    reply.success(null)
                }
                else -> reply.notImplemented()
            }
        }
    }

    fun pause() {
        approvedUntil = 0
        dialog?.dismiss()
        dialog = null
        active?.close("cancelled")
    }

    private fun start(id: Int, reply: MethodChannel.Result) {
        fun fail(status: String) = reply.success(mapOf("status" to status))
        if (activity.isFinishing || activity.isDestroyed || !activity.hasWindowFocus() ||
            dialog != null || active != null) return fail("busy")
        val approved = SystemClock.elapsedRealtime() < approvedUntil
        approvedUntil = 0
        val local = !localFailed && Build.VERSION.SDK_INT >= 31 &&
            runCatching { SpeechRecognizer.isOnDeviceRecognitionAvailable(activity) }.getOrDefault(false)
        if (!local && !runCatching { SpeechRecognizer.isRecognitionAvailable(activity) }.getOrDefault(false))
            return fail("unavailable")
        if (activity.checkSelfPermission(RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            runCatching { activity.requestPermissions(arrayOf(RECORD_AUDIO), 5196) }
            // The gesture ends here. A permission callback never starts a recording.
            return fail("permission")
        }
        if (!local && !approved) {
            dialog = AlertDialog.Builder(activity, android.R.style.Theme_DeviceDefault_Light_Dialog_Alert)
                .setTitle("使用系统语音识别？")
                .setMessage("设备端识别不可用。系统语音服务可能将声音发送到服务器。\n\n允许后，请在 30 秒内再次按住说话。仅限一次，松开后只填入草稿。")
                .setNegativeButton("取消", null)
                .setPositiveButton("允许一次") { _, _ ->
                    if (dialog != null) approvedUntil = SystemClock.elapsedRealtime() + 30_000
                }
                .setOnDismissListener { dialog = null }
                .create()
            runCatching { dialog?.show() }.onFailure { dialog = null }
            return fail(if (dialog == null) "unavailable" else "confirm")
        }
        val recognizer = runCatching {
            if (local && Build.VERSION.SDK_INT >= 31) SpeechRecognizer.createOnDeviceSpeechRecognizer(activity)
            else SpeechRecognizer.createSpeechRecognizer(activity)
        }.getOrNull()
        if (recognizer == null) {
            if (local) localFailed = true
            return fail(if (local) "localFailed" else "unavailable")
        }
        val capture = Capture(id, recognizer, local, reply)
        active = capture
        capture.begin()
    }

    private inner class Capture(
        val id: Int, val engine: SpeechRecognizer, val local: Boolean, val reply: MethodChannel.Result
    ) : RecognitionListener {
        private val timeout = Runnable { close("timeout") }
        private var ending = false
        private var lastLevel = 0L

        fun begin() {
            main.postDelayed(timeout, 60_000)
            try {
                engine.setRecognitionListener(this)
                engine.startListening(Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                    putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                    putExtra(RecognizerIntent.EXTRA_LANGUAGE, "zh-CN")
                    putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                    putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
                    if (local) putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
                })
            } catch (_: Exception) {
                if (local) localFailed = true
                close(if (local) "localFailed" else "unavailable")
            }
        }

        fun finish() {
            if (ending) return
            waitForText()
            runCatching { engine.stopListening() }.onFailure { close("failed") }
        }

        private fun waitForText() {
            if (active !== this || ending) return
            ending = true
            main.removeCallbacks(timeout)
            main.postDelayed(timeout, 8_000)
        }

        fun close(status: String, text: String? = null) {
            if (active !== this) return
            active = null
            main.removeCallbacks(timeout)
            runCatching { engine.cancel() }
            runCatching { engine.destroy() }
            reply.success(mapOf("status" to status, "text" to text))
        }

        private fun words(results: Bundle?) = results
            ?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
            ?.firstOrNull()?.trim()?.takeIf { it.length in 1..8000 }

        private fun event(kind: String, value: Any) {
            if (active === this && !ending)
                channel.invokeMethod(kind, mapOf("id" to id, "value" to value))
        }

        override fun onReadyForSpeech(params: Bundle?) = event("ready", local)
        override fun onRmsChanged(rmsdB: Float) {
            val now = SystemClock.elapsedRealtime()
            if (now - lastLevel < 90 || !rmsdB.isFinite()) return
            lastLevel = now
            event("level", (rmsdB / 10.0).coerceIn(0.0, 1.0))
        }
        override fun onPartialResults(partialResults: Bundle?) {
            words(partialResults)?.let { event("partial", it) }
        }
        override fun onResults(results: Bundle?) {
            val text = words(results)
            if (text == null) close("empty") else close("ok", text)
        }
        override fun onError(error: Int) {
            if (active !== this) return
            close(when (error) {
                SpeechRecognizer.ERROR_NO_MATCH, SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> "empty"
                SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> "permission"
                SpeechRecognizer.ERROR_RECOGNIZER_BUSY -> "busy"
                SpeechRecognizer.ERROR_AUDIO -> "audio"
                else -> if (local) {
                    localFailed = true
                    "localFailed"
                } else "failed"
            })
        }
        override fun onEndOfSpeech() = waitForText()
        override fun onBeginningOfSpeech() {}
        override fun onBufferReceived(buffer: ByteArray?) {}
        override fun onEvent(eventType: Int, params: Bundle?) {}
    }
}
