package com.alpharide.driver

import android.media.AudioManager
import android.media.ToneGenerator
import android.os.Handler
import android.os.Looper
import android.os.SystemClock

/** One alarm owner, bounded by the server's offer expiry. Respects ring volume. */
class OfferAlarm {
    private val handler = Handler(Looper.getMainLooper())
    private var owner: String? = null
    private var deadline = 0L
    private var tone: ToneGenerator? = null
    private val pulse = object : Runnable {
        override fun run() {
            if (owner == null || SystemClock.elapsedRealtime() >= deadline) {
                stop()
                return
            }
            try {
                if (tone == null) tone = ToneGenerator(AudioManager.STREAM_RING, 100)
                tone?.startTone(ToneGenerator.TONE_CDMA_ALERT_CALL_GUARD, 1400)
            } catch (_: RuntimeException) { /* A muted/disabled audio device must not block an offer. */ }
            handler.postDelayed(this, 3000)
        }
    }
    fun start(id: String, remainingMs: Long) {
        if (owner == id) return
        stop()
        if (remainingMs <= 0) return
        owner = id
        // Offers are short lived. A bad client clock must not create an endless alarm.
        deadline = SystemClock.elapsedRealtime() + remainingMs.coerceAtMost(180000)
        handler.post(pulse)
    }
    fun stop() {
        owner = null
        handler.removeCallbacks(pulse)
        tone?.stopTone()
        tone?.release()
        tone = null
    }
}
