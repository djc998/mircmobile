package com.djc998.irc_client

import android.content.Intent
import android.net.Uri
import android.provider.Settings
import com.google.mlkit.common.MlKit
import com.google.mlkit.nl.languageid.LanguageIdentification
import com.google.mlkit.nl.languageid.LanguageIdentificationOptions
import com.google.mlkit.nl.translate.TranslateLanguage
import com.google.mlkit.nl.translate.Translation
import com.google.mlkit.nl.translate.TranslatorOptions
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private companion object {
        // Once per process: Android can recreate the activity.
        var mlKitReady = false
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Opens this app's page in Settings, where people allow the camera
        // and microphone for calls.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "irc_client/settings")
            .setMethodCallHandler { call, result ->
                if (call.method == "openAppSettings") {
                    try {
                        startActivity(
                            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
                                .setData(Uri.fromParts("package", packageName, null))
                                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        )
                        result.success(true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                } else {
                    result.notImplemented()
                }
            }
        // Translating one message on the device (docs/features/translate.md).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "irc_client/translate")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "engine" -> result.success("google")
                    "languages" -> result.success(TranslateLanguage.getAllLanguages())
                    "translate" -> translate(
                        call.argument<String>("text") ?: "",
                        call.argument<String>("to") ?: "en",
                        call.argument<String>("from"),
                        result,
                    )
                    else -> result.notImplemented()
                }
            }
    }

    private fun translate(text: String, to: String, from: String?, result: MethodChannel.Result) {
        val target = TranslateLanguage.fromLanguageTag(to)
        if (target == null) {
            result.error("unsupported", null, null)
            return
        }
        // Only now, after the person agreed: nothing of ML Kit runs before
        // (its start-up provider is removed in AndroidManifest.xml).
        if (!mlKitReady) {
            MlKit.initialize(applicationContext)
            mlKitReady = true
        }
        // What the person writes in (`from`) counts unless the text is
        // clearly something else.
        val identifier = LanguageIdentification.getClient(
            LanguageIdentificationOptions.Builder()
                .setConfidenceThreshold(if (from == null) 0.5f else 0.9f)
                .build()
        )
        identifier.identifyLanguage(text)
            .addOnSuccessListener { found ->
                val tag = if (found == "und" && from != null) from else found
                val source = TranslateLanguage.fromLanguageTag(tag)
                when {
                    tag == "und" -> result.error("unknown-language", null, null)
                    source == null -> result.error("unsupported", null, null)
                    source == target -> result.error("same-language", null, null)
                    else -> {
                        val translator = Translation.getClient(
                            TranslatorOptions.Builder()
                                .setSourceLanguage(source)
                                .setTargetLanguage(target)
                                .build()
                        )
                        translator.downloadModelIfNeeded()
                            .onSuccessTask { translator.translate(text) }
                            .addOnSuccessListener {
                                result.success(mapOf("text" to it, "from" to source))
                            }
                            .addOnFailureListener {
                                result.error("failed", it.message, null)
                            }
                            .addOnCompleteListener { translator.close() }
                    }
                }
            }
            .addOnFailureListener { result.error("failed", it.message, null) }
            .addOnCompleteListener { identifier.close() }
    }
}
