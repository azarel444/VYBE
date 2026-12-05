package com.conjure.now_playing

import android.app.Activity
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Independent GATT sessions; the proven single-controller transport is unchanged. */
class AmbientLightHub(private val activity: Activity) {
    private val sessions = mutableMapOf<Int, AmbientLights>()
    private fun session(zone: Int) = sessions.getOrPut(zone) { AmbientLights(activity) }
    fun handle(call: MethodCall, result: MethodChannel.Result) {
        val zone = call.argument<Int>("zone") ?: 0
        if (zone !in 0..3) { result.error("ambient_zone", "Invalid lighting zone", null); return }
        when (call.method) {
            "disconnectAll" -> {
                close()
                result.success(emptyMap<String, Any>())
            }
            "removeZone" -> {
                sessions.remove(zone)?.close()
                result.success(emptyMap<String, Any>())
            }
            else -> session(zone).handle(call, result)
        }
    }
    fun close() {
        sessions.values.forEach { it.close() }
        sessions.clear()
    }
}
