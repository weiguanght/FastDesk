package com.carriez.flutter_hbb

import android.view.Surface
import ffi.FFI
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry

class RemoteTexture(engine: FlutterEngine) {
    private data class Entry(val texture: TextureRegistry.SurfaceTextureEntry, val surface: Surface)
    private val entries = mutableMapOf<String, Entry>()
    private val channel = MethodChannel(engine.dartExecutor.binaryMessenger, "rustdesk/android_texture")

    init {
        channel.setMethodCallHandler { call, result ->
            val key = call.argument<String>("key")
            if (key == null) {
                result.error("invalid_key", "Missing texture key", null)
            } else when (call.method) {
                "create" -> {
                    val entry = entries[key] ?: run {
                        val texture = engine.renderer.createSurfaceTexture()
                        val surface = Surface(texture.surfaceTexture())
                        if (!FFI.setRemoteSurface(key, surface)) {
                            surface.release()
                            texture.release()
                            result.error("surface_failed", "Cannot register native surface", null)
                            return@setMethodCallHandler
                        }
                        texture.setOnFrameConsumedListener { FFI.onRemoteFrameConsumed(key) }
                        Entry(texture, surface).also { entries[key] = it }
                    }
                    result.success(entry.texture.id())
                }
                "close" -> {
                    close(key)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun close(key: String) {
        FFI.setRemoteSurface(key, null)
        entries.remove(key)?.let {
            it.texture.setOnFrameConsumedListener(null)
            it.surface.release()
            it.texture.release()
        }
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        entries.keys.toList().forEach { close(it) }
    }
}
