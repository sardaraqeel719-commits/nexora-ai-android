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
                        textToSpeech?.speak(
                            text,
                            TextToSpeech.QUEUE_FLUSH,
                            null,
                            "nexora-ai-utterance"
                        )
                        result.success(true)
                    } else {
                        pendingSpeech = text
                        pendingResult = result
                        if (textToSpeech == null) {
                            textToSpeech = TextToSpeech(this) { status ->
                                if (status == TextToSpeech.SUCCESS) {
                                    ttsReady = true
                                    textToSpeech?.language = Locale.getDefault()
                                    pendingSpeech?.let { pending ->
                                        textToSpeech?.speak(
                                            pending,
                                            TextToSpeech.QUEUE_FLUSH,
                                            null,
                                            "nexora-ai-utterance"
                                        )
                                    }
                                    pendingResult?.success(true)
                                } else {
                                    pendingResult?.error(
                                        "tts_initialization_failed",
                                        "The device speech engine could not start.",
                                        null
                                    )
                                }
                                pendingSpeech = null
                                pendingResult = null
                            }
                        }
                    }
                }
                "stop" -> {
                    textToSpeech?.stop()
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
        textToSpeech?.stop()
        textToSpeech?.shutdown()
        textToSpeech = null
        super.onDestroy()
    }
}
