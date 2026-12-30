package com.nexoraai.app

import android.os.Bundle
import android.content.ContentValues
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.speech.tts.Voice
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.Locale

class MainActivity : FlutterActivity() {
    private var textToSpeech: TextToSpeech? = null
    private var ttsReady = false
    private var pendingSpeech: String? = null
    private var pendingResult: MethodChannel.Result? = null

    private fun containsUrdu(text: String): Boolean {
        return Regex("[\\u0600-\\u06FF\\u0750-\\u077F]").containsMatchIn(text)
    }

    private fun configureVoice(engine: TextToSpeech, text: String, result: MethodChannel.Result): Boolean {
        val wantsUrdu = containsUrdu(text)
        val requestedLocale = if (wantsUrdu) Locale.forLanguageTag("ur-PK") else Locale.US
        var languageStatus = engine.isLanguageAvailable(requestedLocale)
        var selectedLocale = requestedLocale

        if (wantsUrdu && languageStatus < TextToSpeech.LANG_AVAILABLE) {
            selectedLocale = Locale("ur")
            languageStatus = engine.isLanguageAvailable(selectedLocale)
        }

        if (languageStatus < TextToSpeech.LANG_AVAILABLE) {
            result.error(
                if (wantsUrdu) "urdu_voice_unavailable" else "tts_language_unavailable",
                if (wantsUrdu) {
                    "Urdu voice data is not installed or supported by this device's speech engine. Install an Urdu voice in Android Text-to-speech settings, then try again."
                } else {
                    "An English voice is not available in the device speech engine."
                },
                null
            )
            return false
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
            return false
        }

        if (wantsUrdu) {
            val urduVoice: Voice? = engine.voices
                ?.filter { it.locale.language == "ur" }
                ?.sortedByDescending { it.locale.country.equals("PK", ignoreCase = true) }
                ?.firstOrNull()
            if (urduVoice != null) engine.voice = urduVoice
            engine.setSpeechRate(0.90f)
        } else {
            engine.setSpeechRate(0.96f)
        }
        engine.setPitch(1.0f)
        return true
    }

    private fun speak(text: String, result: MethodChannel.Result) {
        val engine = textToSpeech
        if (!ttsReady || engine == null) {
            result.error("tts_not_ready", "The device speech engine is not ready.", null)
            return
        }
        if (!configureVoice(engine, text, result)) return

        val chunks = text.chunked((TextToSpeech.getMaxSpeechInputLength() - 100).coerceAtLeast(500))
        chunks.forEachIndexed { index, chunk ->
            val queueMode = if (index == 0) TextToSpeech.QUEUE_FLUSH else TextToSpeech.QUEUE_ADD
            val status = engine.speak(chunk, queueMode, null, "nexora-ai-utterance-$index")
            if (status != TextToSpeech.SUCCESS) {
                result.error("tts_speak_failed", "The device could not speak this text.", null)
                return
            }
        }
        result.success(true)
    }

    private fun synthesizeToFile(text: String, result: MethodChannel.Result) {
        val engine = textToSpeech
        if (!ttsReady || engine == null) {
            result.error("tts_not_ready", "The device speech engine is not ready. Please try again.", null)
            return
        }
        if (text.length > 3500) {
            result.error("text_too_long", "Please use up to 3,500 characters for one audio export.", null)
            return
        }
        if (!configureVoice(engine, text, result)) return

        val output = File(cacheDir, "nexora-voice-${System.currentTimeMillis()}.wav")
        val utteranceId = "nexora-export-${System.currentTimeMillis()}"
        engine.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
            override fun onStart(id: String?) {}

            override fun onDone(id: String?) {
                if (id == utteranceId) {
                    runOnUiThread {
                        if (output.exists() && output.length() > 44) {
                            result.success(output.absolutePath)
                        } else {
                            result.error("tts_empty_audio", "The speech engine created an empty audio file.", null)
                        }
                    }
                }
            }

            override fun onError(id: String?) {
                if (id == utteranceId) {
                    runOnUiThread {
                        result.error("tts_export_failed", "The device could not create the audio file.", null)
                    }
                }
            }
        })
        val status = engine.synthesizeToFile(text, Bundle(), output, utteranceId)
        if (status != TextToSpeech.SUCCESS) {
            result.error("tts_export_failed", "The device could not start audio generation.", null)
        }
    }

    private fun speakOrQueue(text: String, result: MethodChannel.Result) {
        if (ttsReady) {
            speak(text, result)
            return
        }

        pendingResult?.error("speech_replaced", "A newer speech request replaced this request.", null)
        pendingSpeech = text
        pendingResult = result

        if (textToSpeech == null) {
            textToSpeech = TextToSpeech(this) { status ->
                if (status == TextToSpeech.SUCCESS) {
                    ttsReady = true
                    textToSpeech?.setLanguage(Locale.US)
                    val pending = pendingSpeech
                    val pendingCall = pendingResult
                    pendingSpeech = null
                    pendingResult = null
                    if (pending != null && pendingCall != null) speak(pending, pendingCall)
                } else {
                    ttsReady = false
                    textToSpeech?.shutdown()
                    textToSpeech = null
                    pendingResult?.error("tts_initialization_failed", "The device speech engine could not start.", null)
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
            "com.nexoraai.app/notifications"
        ).setMethodCallHandler { call, result ->
            if (call.method == "openSettings") {
                try {
                    val intent = android.content.Intent(
                        android.provider.Settings.ACTION_APP_NOTIFICATION_SETTINGS
                    ).apply {
                        putExtra(android.provider.Settings.EXTRA_APP_PACKAGE, packageName)
                        addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    startActivity(intent)
                    result.success(true)
                } catch (error: Exception) {
                    result.error("settings_unavailable", "Could not open notification settings.", null)
                }
            } else {
                result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.nexoraai.app/gallery"
        ).setMethodCallHandler { call, result ->
            if (call.method != "saveImage") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val bytes = call.argument<ByteArray>("bytes")
            val mimeType = call.argument<String>("mimeType")
            val fileName = call.argument<String>("fileName")
            if (bytes == null || bytes.isEmpty() ||
                (mimeType != "image/png" && mimeType != "image/jpeg") ||
                fileName.isNullOrBlank()) {
                result.error("invalid_image", "The generated image data is invalid.", null)
                return@setMethodCallHandler
            }
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                result.error("gallery_unsupported", "Direct Gallery saving requires Android 10 or newer.", null)
                return@setMethodCallHandler
            }
            try {
                val values = ContentValues().apply {
                    put(MediaStore.Images.Media.DISPLAY_NAME, fileName)
                    put(MediaStore.Images.Media.MIME_TYPE, mimeType)
                    put(MediaStore.Images.Media.RELATIVE_PATH, Environment.DIRECTORY_PICTURES + "/NEXORA AI")
                    put(MediaStore.Images.Media.IS_PENDING, 1)
                }
                val uri = contentResolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
                    ?: throw IOException("Android could not create the Gallery image.")
                try {
                    contentResolver.openOutputStream(uri)?.use { stream ->
                        stream.write(bytes)
                        stream.flush()
                    } ?: throw IOException("Android could not write the Gallery image.")
                    val completed = ContentValues().apply {
                        put(MediaStore.Images.Media.IS_PENDING, 0)
                    }
                    contentResolver.update(uri, completed, null, null)
                    result.success(uri.toString())
                } catch (error: Exception) {
                    contentResolver.delete(uri, null, null)
                    throw error
                }
            } catch (error: Exception) {
                result.error("gallery_save_failed", error.message ?: "Could not save the image to Gallery.", null)
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.nexoraai.app/tts"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "initialize" -> {
                    if (ttsReady) {
                        result.success(true)
                    } else if (textToSpeech != null) {
                        result.error("tts_initializing", "The speech engine is still starting. Please try again.", null)
                    } else {
                        textToSpeech = TextToSpeech(this) { status ->
                            if (status == TextToSpeech.SUCCESS) {
                                ttsReady = true
                                textToSpeech?.setLanguage(Locale.US)
                                result.success(true)
                            } else {
                                ttsReady = false
                                textToSpeech?.shutdown()
                                textToSpeech = null
                                result.error("tts_initialization_failed", "The device speech engine could not start.", null)
                            }
                        }
                    }
                }
                "speak" -> {
                    val text = call.argument<String>("text")?.trim()
                    if (text.isNullOrEmpty()) {
                        result.error("empty_text", "Text to speak cannot be empty.", null)
                    } else {
                        speakOrQueue(text, result)
                    }
                }
                "synthesizeToFile" -> {
                    val text = call.argument<String>("text")?.trim()
                    if (text.isNullOrEmpty()) {
                        result.error("empty_text", "Text to convert cannot be empty.", null)
                    } else {
                        synthesizeToFile(text, result)
                    }
                }
                "stop" -> {
                    textToSpeech?.stop()
                    pendingResult?.error("speech_stopped", "Speech was stopped before the request started.", null)
                    pendingSpeech = null
                    pendingResult = null
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onDestroy() {
        pendingResult?.error("activity_destroyed", "The app closed before speech could start.", null)
        pendingSpeech = null
        pendingResult = null
        textToSpeech?.stop()
        textToSpeech?.shutdown()
        textToSpeech = null
        ttsReady = false
        super.onDestroy()
    }
}
