package com.nexoraai.app

import android.speech.tts.TextToSpeech
import android.speech.tts.Voice
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

class MainActivity : FlutterActivity() {
    private var textToSpeech: TextToSpeech? = null
    private var ttsReady = false
    private var pendingSpeech: String? = null
    private var pendingResult: MethodChannel.Result? = null

    private fun containsUrdu(text: String): Boolean {
        return Regex("[\\u0600-\\u06FF\\u0750-\\u077F]").containsMatchIn(text)
    }

    private fun speak(text: String, result: MethodChannel.Result) {
        val engine = textToSpeech
        if (!ttsReady || engine == null) {
            result.error("tts_not_ready", "The device speech engine is not ready.", null)
            return
        }

        val wantsUrdu = containsUrdu(text)
        val requestedLocale = if (wantsUrdu) {
            Locale.forLanguageTag("ur-PK")
        } else {
            Locale.US
        }

        var languageStatus = engine.isLanguageAvailable(requestedLocale)
        var selectedLocale = requestedLocale

        // Some engines provide Urdu without a Pakistan-specific locale.
        if (wantsUrdu && languageStatus < TextToSpeech.LANG_AVAILABLE) {
            selectedLocale = Locale("ur")
            languageStatus = engine.isLanguageAvailable(selectedLocale)
        }

        if (languageStatus < TextToSpeech.LANG_AVAILABLE) {
            if (wantsUrdu) {
                result.error(
                    "urdu_voice_unavailable",
                    "Urdu voice data is not installed or supported by this device's speech engine. Install an Urdu voice in Android Text-to-speech settings, then try again.",
                    null
                )
            } else {
                result.error(
                    "tts_language_unavailable",
                    "An English voice is not available in the device speech engine.",
                    null
                )
            }
            return
        }

        val setLanguageStatus = engine.setLanguage(selectedLocale)
        if (setLanguageStatus == TextToSpeech.LANG_MISSING_DATA ||
            setLanguageStatus == TextToSpeech.LANG_NOT_SUPPORTED) {
            result.error(
                if (wantsUrdu) "urdu_voice_unavailable" else "tts_language_unavailable",
                if (wantsUrdu) {
                    "Urdu voice data is missing. Install an Urdu voice in Android Text-to-speech settings."
                } else {
                    "The selected language is not supported by the device speech engine."
                },
                null
            )
            return
        }

        // Prefer a Pakistan Urdu voice when the engine exposes one.
        if (wantsUrdu) {
            val urduVoice: Voice? = engine.voices
                ?.filter { it.locale.language == "ur" }
                ?.sortedByDescending { it.locale.country.equals("PK", ignoreCase = true) }
                ?.firstOrNull()
            if (urduVoice != null) {
                engine.voice = urduVoice
            }
            engine.setSpeechRate(0.90f)
            engine.setPitch(1.0f)
        } else {
            engine.setSpeechRate(0.96f)
            engine.setPitch(1.0f)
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

    private fun speakOrQueue(text: String, result: MethodChannel.Result) {
        if (ttsReady) {
            speak(text, result)
            return
        }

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
                    // The language is selected separately for each response in speak().
                    textToSpeech?.setLanguage(Locale.US)
                    val pending = pendingSpeech
                    val pendingCall = pendingResult
                    pendingSpeech = null
                    pendingResult = null
                    if (pending != null && pendingCall != null) {
                        speak(pending, pendingCall)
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
                    } else {
                        speakOrQueue(text, result)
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
