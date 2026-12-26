package com.nexoraai.app

import android.speech.tts.TextToSpeech
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

class MainActivity : FlutterActivity() {
    private var textToSpeech: TextToSpeech? = null
    private var ttsReady = false
    private var pendingSpeech: String? = null
    private var pendingResult: MethodChannel.Result? = null

    private fun speak(text: String, result: MethodChannel.Result) {
        val engine = textToSpeech
        if (!ttsReady || engine == null) {
            result.error("tts_not_ready", "The device speech engine is not ready.", null)
            return
        }
        val status = engine.speak(
            text,
            TextToSpeech.QUEUE_FLUSH,
            null,
            "nexora-ai-utterance"
        )
        if (status == TextToSpeech.SUCCESS) {
            result.success(true)
        } else {
            result.error("tts_speak_failed", "The device could not speak this response.", null)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.nexoraai.app/tts"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "speak" -> {
                    val text = call.argument<String>("text")?.trim()
                    if (text.isNullOrEmpty()) {
                        result.error("empty_text", "Text to speak cannot be empty.", null)
                    } else if (ttsReady) {
                        speak(text, result)
                    } else {
                        pendingResult?.error(
                            "speech_replaced",
                            "A newer speech request replaced this request.",
                            null
                        )
                        pendingSpeech = text
                        pendingResult = result
                        if (textToSpeech == null) {
                            textToSpeech = TextToSpeech(this) { status ->
                                if (status == TextToSpeech.SUCCESS) {
                                    ttsReady = true
                                    val languageStatus = textToSpeech?.setLanguage(Locale.getDefault())
                                    val pending = pendingSpeech
                                    val pendingCall = pendingResult
                                    pendingSpeech = null
                                    pendingResult = null
                                    if (pending != null && pendingCall != null) {
                                        if (languageStatus == TextToSpeech.LANG_MISSING_DATA ||
                                            languageStatus == TextToSpeech.LANG_NOT_SUPPORTED) {
                                            pendingCall.error(
                                                "tts_language_unavailable",
                                                "The device does not support its current language setting.",
                                                null
                                            )
                                        } else {
                                            speak(pending, pendingCall)
                                        }
                                    }
                                } else {
                                    ttsReady = false
                                    textToSpeech?.shutdown()
                                    textToSpeech = null
                                    pendingResult?.error(
                                        "tts_initialization_failed",
                                        "The device speech engine could not start.",
                                        null
                                    )
                                    pendingSpeech = null
                                    pendingResult = null
                                }
                            }
                        }
                    }
                }
                "stop" -> {
                    textToSpeech?.stop()
                    pendingResult?.error(
                        "speech_stopped",
                        "Speech was stopped before the request started.",
                        null
                    )
                    pendingSpeech = null
                    pendingResult = null
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onDestroy() {
        pendingResult?.error(
            "activity_destroyed",
            "The app closed before speech could start.",
            null
        )
        pendingSpeech = null
        pendingResult = null
        textToSpeech?.stop()
        textToSpeech?.shutdown()
        textToSpeech = null
        ttsReady = false
        super.onDestroy()
    }
}
