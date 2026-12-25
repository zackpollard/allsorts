package org.everyfin

import android.app.Activity
import android.content.Context
import android.content.Intent
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.view.TextureRegistry

/** What there is only on a device that people hold. A TV is not even asked for it. */
class Hand(
    app: Context,
    private val front: Front,
    picture: Picture,
    textures: TextureRegistry,
    messenger: BinaryMessenger,
) {
    private val surroundings = Surroundings(app, front, messenger)
    private val screen = ScreenCare(app, front, messenger)
    private val network = Network(app, messenger)
    private val castSearch = CastSearch(app, messenger)
    private val codeReader = if (hasCamera(app)) CodeReader(app, front, textures, messenger) else null
    private val pictureChooser = PictureChooser(app, front, messenger)
    val links = Links(messenger)
    private val smallWindow = if (hasSmallWindow(app)) SmallWindow(front, picture, messenger) else null

    /** A page has come or gone. */
    fun onPage() = surroundings.tell()

    /** Turned, folded, or in a window by now. */
    fun onChange() {
        front.renew()
        screen.tell()
    }

    /** Below Android 11, Flutter has just put the bars back to how it knows them. */
    fun onResume() = front.renew()

    fun onAnswer(page: Activity, question: Int) = codeReader?.onAnswer(page, question)

    /** Another app is done with what the page has asked it for. */
    fun onResult(request: Int, data: Intent?) = pictureChooser.onResult(request, data)

    fun onLeaving(page: Activity) = smallWindow?.onLeaving(page)

    fun onSmallWindow(isOn: Boolean) {
        front.renew()
        smallWindow?.onChange(isOn)
    }

    fun close() {
        surroundings.close()
        screen.close()
        network.close()
        castSearch.close()
        codeReader?.close()
    }
}
