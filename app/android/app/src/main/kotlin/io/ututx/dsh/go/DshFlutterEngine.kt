package io.ututx.dsh.go

import android.content.Context
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import io.ututx.dsh.go.files.FilesPlugin
import io.ututx.dsh.go.links.LinksPlugin
import io.ututx.dsh.go.notify.NotifyPlugin
import io.ututx.dsh.go.phone.PhonePlugin
import io.ututx.dsh.go.remote.RemoteBackgroundService
import io.ututx.dsh.go.runtime.RuntimePlugin
import io.ututx.dsh.go.share.SharePlugin
import io.ututx.dsh.go.shortcuts.ShortcutsPlugin
import io.ututx.dsh.go.update.UpdatePlugin
import io.ututx.dsh.go.voice.VoicePlugin

/** Activity and the companion service own leases on this same process engine. */
object DshFlutterEngine {
    const val ENGINE_ID = "dsh-main"

    @Synchronized
    fun getOrCreate(context: Context): FlutterEngine {
        val cache = FlutterEngineCache.getInstance()
        cache.get(ENGINE_ID)?.let { return it }
        val appContext = context.applicationContext
        return FlutterEngine(appContext).also { engine ->
            val runtime = RuntimePlugin()
            engine.plugins.add(runtime)
            engine.plugins.add(PhonePlugin())
            engine.plugins.add(NotifyPlugin())
            engine.plugins.add(FilesPlugin())
            engine.plugins.add(LinksPlugin())
            engine.plugins.add(UpdatePlugin())
            engine.plugins.add(VoicePlugin())
            engine.plugins.add(SharePlugin())
            engine.plugins.add(ShortcutsPlugin())
            engine.plugins.add(io.ututx.dsh.go.diagnostics.DiagnosticsPlugin())
            engine.plugins.add(io.ututx.dsh.go.media.MediaPlugin())
            engine.plugins.add(io.ututx.dsh.go.media.MediaVideoPlugin())
            engine.plugins.add(io.ututx.dsh.go.icons.LauncherIconPlugin())
            engine.plugins.add(io.ututx.dsh.go.theme.DynamicColorPlugin())
            engine.plugins.add(io.ututx.dsh.go.feel.FeelPlugin())
            engine.plugins.add(io.ututx.dsh.go.performance.PerformancePlugin())
            engine.plugins.add(io.ututx.dsh.go.pet.PetOverlayPlugin())
            engine.plugins.add(io.ututx.dsh.go.islands.IslandsPlugin())
            engine.plugins.add(io.ututx.dsh.go.nativemedia.NativeMediaPlugin())
            engine.plugins.add(io.ututx.dsh.go.nativefiles.NativeFilesPlugin())
            engine.plugins.add(io.ututx.dsh.go.web.WebFilesPlugin())
            engine.plugins.add(io.ututx.dsh.go.launch.LaunchPlugin())
            engine.plugins.add(io.ututx.dsh.go.launch.LaunchClipPlugin())
            engine.plugins.add(io.ututx.dsh.go.icons.PictureShortcutPlugin())
            engine.plugins.add(io.ututx.dsh.go.usage.UsagePlugin())
            engine.plugins.add(io.ututx.dsh.go.companion.CompanionVoicePlugin())
            engine.plugins.add(io.ututx.dsh.go.speech.SpeechPlugin())
            engine.plugins.add(io.ututx.dsh.go.companion.CompanionWidgetPlugin())
            engine.plugins.add(io.ututx.dsh.go.companion.CompanionReminderPlugin())
            engine.plugins.add(io.ututx.dsh.go.companion.CompanionMapPlugin())
            engine.plugins.add(io.ututx.dsh.go.companion.CompanionEmbeddingPlugin())
            engine.plugins.add(io.ututx.dsh.go.companion.CompanionNoticesPlugin())
            engine.plugins.add(io.ututx.dsh.go.companion.CompanionAlwaysOnPlugin())
            // A disconnect can arrive after MainActivity has detached from this cached engine.
            MethodChannel(
                engine.dartExecutor.binaryMessenger, "io.ututx.dsh.go/remote_background",
            ).setMethodCallHandler { call, result ->
                when (call.method) {
                    "requestRemoteLocation" -> runtime.requestRemoteLocation(result)
                    "setRemoteActive", "setRemoteWorkActive", "setRemoteAudio", "setRemoteLocation" -> {
                        val enabled = call.arguments as? Boolean
                        if (enabled == null) {
                            result.error("bad_args", "Expected a boolean", null)
                        } else {
                            when (call.method) {
                                "setRemoteActive" -> RemoteBackgroundService.setRemoteActive(appContext, enabled)
                                "setRemoteWorkActive" -> RemoteBackgroundService.setRemoteWorkActive(enabled)
                                "setRemoteAudio" -> RemoteBackgroundService.setRemoteAudio(enabled)
                                "setRemoteLocation" -> RemoteBackgroundService.setRemoteLocation(enabled)
                            }
                            result.success(null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
            engine.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
            cache.put(ENGINE_ID, engine)
        }
    }

}
