package com.xhd2005.puretone.v3.widget

import android.content.Context
import android.graphics.Bitmap

/**
 * M1 clean lifecycle hook for EchoPlaybackService home-screen widget sync.
 */
object PureToneWidgetProvider {
    fun updateAll(
        context: Context,
        title: String,
        artist: String,
        isPlaying: Boolean,
        artwork: Bitmap?,
        accentColor: Int,
        isFavorite: Boolean,
    ) {}
}
