package io.github.zackpollard.allsorts

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Build
import androidx.annotation.RequiresApi
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** What somebody wears. A box also says that the sound is about to go elsewhere when the TV changes its picture. */
private val HEADPHONES = setOf(
    AudioDeviceInfo.TYPE_WIRED_HEADSET,
    AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
    AudioDeviceInfo.TYPE_BLUETOOTH_A2DP,
    AudioDeviceInfo.TYPE_USB_HEADSET,
    AudioDeviceInfo.TYPE_HEARING_AID,
    AudioDeviceInfo.TYPE_BLE_HEADSET,
)

/** Asks for the sound of the device, and says when another app has it. The names are those of `device_sound.dart`. */
class Sound(private val context: Context, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "client/sound")
    private val audio = context.getSystemService(AudioManager::class.java)
    private val listener = AudioManager.OnAudioFocusChangeListener(::onChange)
    private var request: AudioFocusRequest? = null
    private var isListening = false

    /** Comes before the headphones are gone. */
    private val departures = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS).any { it.type in HEADPHONES }) {
                lose()
            }
        }
    }

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "claim" -> result.success(claim(isVideo = call.arguments as Boolean))
                "giveBack" -> {
                    giveBack()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    @RequiresApi(26)
    private fun newRequest(isVideo: Boolean) = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
        .setAudioAttributes(
            AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(if (isVideo) AudioAttributes.CONTENT_TYPE_MOVIE else AudioAttributes.CONTENT_TYPE_MUSIC)
                .build(),
        )
        .setAcceptsDelayedFocusGain(true)
        .setOnAudioFocusChangeListener(listener)
        .build()

    private fun claim(isVideo: Boolean): String {
        val answer = if (Build.VERSION.SDK_INT >= 26) {
            audio.requestAudioFocus(newRequest(isVideo).also { request = it })
        } else {
            @Suppress("DEPRECATION")
            audio.requestAudioFocus(listener, AudioManager.STREAM_MUSIC, AudioManager.AUDIOFOCUS_GAIN)
        }
        if (answer == AudioManager.AUDIOFOCUS_REQUEST_FAILED) {
            return "lost"
        }

        if (!isListening) {
            isListening = true
            context.registerReceiver(departures, IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY))
        }
        return if (answer == AudioManager.AUDIOFOCUS_REQUEST_GRANTED) "ours" else "lent"
    }

    fun giveBack() {
        if (!isListening) {
            return
        }

        isListening = false
        context.unregisterReceiver(departures)
        if (Build.VERSION.SDK_INT >= 26) {
            audio.abandonAudioFocusRequest(request!!)
        } else {
            @Suppress("DEPRECATION")
            audio.abandonAudioFocus(listener)
        }
    }

    /** Where an app is only talked over, newer versions turn it down by themselves and say nothing. */
    private fun onChange(change: Int) = when (change) {
        AudioManager.AUDIOFOCUS_GAIN -> say("ours")
        AudioManager.AUDIOFOCUS_LOSS -> lose()
        else -> say("lent")
    }

    private fun lose() {
        giveBack()
        say("lost")
    }

    private fun say(claim: String) = channel.invokeMethod("change", claim)
}
