package org.everyfin

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.ImageFormat
import android.graphics.Rect
import android.graphics.SurfaceTexture
import android.hardware.camera2.CameraAccessException
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CaptureRequest
import android.hardware.camera2.params.MeteringRectangle
import android.hardware.display.DisplayManager
import android.media.ImageReader
import android.net.Uri
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import android.view.Surface
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry

/** Names the question about the camera among those that a page asks. */
private const val QUESTION = 1

/** Often enough for whoever holds the phone still for a moment, and it leaves the phone cool. */
private const val LOOK_EVERY_MS = 100

fun hasCamera(app: Context) = app.packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY)

/**
 * Reads codes with the camera, which is only on between "open" and "close". Its pictures go to the screen and are looked through
 * for a code, and then they are gone. The names are those of `host_code_reader.dart`.
 */
class CodeReader(
    private val app: Context,
    private val front: Front,
    private val textures: TextureRegistry,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, "client/codes").also { it.setMethodCallHandler(this) }

    /** Who waits for an answer about the camera. */
    private var asker: MethodChannel.Result? = null

    /** Who waits for the camera to be on. */
    private var opener: MethodChannel.Result? = null
    private var sight: CameraSight? = null
    private val displays = app.getSystemService(DisplayManager::class.java)

    /** The phone was turned. Nothing else is told of the way from one of its long sides to the other. */
    private val turns = object : DisplayManager.DisplayListener {
        override fun onDisplayAdded(id: Int) = Unit

        override fun onDisplayRemoved(id: Int) = Unit

        override fun onDisplayChanged(id: Int) {
            findQuarters()?.let { channel.invokeMethod("turn", it) }
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "isAllowed" -> result.success(isAllowed)
            "ask" -> ask(result)
            "openSettings" -> {
                front.open(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", app.packageName, null)))
                result.success(null)
            }
            "open" -> open(result)
            "close" -> {
                close()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private val isAllowed get() = app.checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED

    private fun ask(result: MethodChannel.Result) {
        val page = front.page
        if (isAllowed || page == null) {
            return result.success(if (isAllowed) "yes" else "no")
        }

        asker?.success("no")
        asker = result
        page.requestPermissions(arrayOf(Manifest.permission.CAMERA), QUESTION)
    }

    /**
     * Android asks twice at most, and says no by itself from then on. It tells that by wanting no word about what the camera is for,
     * as it also does when somebody went back from the first question. The settings help both of them.
     */
    fun onAnswer(page: Activity, question: Int) {
        if (question != QUESTION) {
            return
        }

        asker?.success(
            when {
                isAllowed -> "yes"
                page.shouldShowRequestPermissionRationale(Manifest.permission.CAMERA) -> "no"
                else -> "never"
            },
        )
        asker = null
    }

    private fun open(result: MethodChannel.Result) {
        close()
        opener = result
        val sight = CameraSight(app, textures, onOpen = ::onOpen, onCode = { channel.invokeMethod("code", it) }, onEnd = ::onEnd)
        this.sight = sight
        displays.registerDisplayListener(turns, Handler(Looper.getMainLooper()))
        sight.open()
    }

    private fun onOpen(picture: Map<String, Any>) {
        opener?.success(picture + ("quarters" to findQuarters()))
        opener = null
    }

    private fun onEnd(reason: String) {
        val wasOpen = opener == null
        opener?.error("camera", reason, null)
        opener = null
        close()
        if (wasOpen) {
            channel.invokeMethod("end", reason)
        }
    }

    private fun findQuarters() = sight?.angle?.let { quartersFor(it, front.screen.rotation) }

    fun close() {
        opener?.error("camera", "Closed", null)
        opener = null
        displays.unregisterDisplayListener(turns)
        sight?.close()
        sight = null
    }
}

/**
 * One look through the camera. What comes of it is told on the main thread, and nothing any more once it is closed. That thread draws
 * the app, and a camera takes its time for everything. So all that is asked of it is asked on another one.
 */
private class CameraSight(
    app: Context,
    private val textures: TextureRegistry,
    private val onOpen: (picture: Map<String, Any>) -> Unit,
    private val onCode: (String) -> Unit,
    private val onEnd: (reason: String) -> Unit,
) {
    private val cameras = app.getSystemService(CameraManager::class.java)
    private val main = Handler(Looper.getMainLooper())
    private val thread = HandlerThread("codes").also { it.start() }
    private val worker = Handler(thread.looper)

    @Volatile
    private var isClosed = false

    // These belong to the worker.
    private lateinit var facts: CameraCharacteristics
    private var camera: CameraDevice? = null
    private var pictures: ImageReader? = null

    /** Whether the system still has to hand over the camera. It does so also once nobody wants it any more. */
    private var isOpening = false

    // And these to the main thread.
    private var screen: TextureRegistry.SurfaceProducer? = null

    /** By how much its picture has to be turned while the phone is upright. Null until it is on. */
    var angle: Int? = null
        private set

    /** Somebody has allowed it, or this ends with the exception that Android has for that. */
    @SuppressLint("MissingPermission")
    fun open() = ask {
        val id = findCamera() ?: return@ask end("There is no camera")
        facts = cameras.getCameraCharacteristics(id)
        cameras.openCamera(id, states, worker)
        isOpening = true
    }

    /** Asks something of the camera. Another app or its owner can take it at any time, and then this ends. */
    private fun ask(what: () -> Unit) = worker.post {
        if (isClosed) {
            return@post
        }

        try {
            what()
        } catch (error: CameraAccessException) {
            end("$error")
        } catch (error: SecurityException) {
            end("$error")
        } catch (error: IllegalStateException) {
            end("$error")
        } catch (error: IllegalArgumentException) {
            end("$error")
        }
    }

    /** The one at the back, or else any. */
    private fun findCamera() = cameras.cameraIdList.let { all ->
        all.firstOrNull {
            cameras.getCameraCharacteristics(it)[CameraCharacteristics.LENS_FACING] == CameraCharacteristics.LENS_FACING_BACK
        } ?: all.firstOrNull()
    }

    private val states = object : CameraDevice.StateCallback() {
        override fun onOpened(device: CameraDevice) {
            isOpening = false
            camera = device
            if (isClosed) giveBack() else ask { begin(device) }
        }

        override fun onDisconnected(device: CameraDevice) = lose(device, "Another app has the camera")

        override fun onError(device: CameraDevice, error: Int) = lose(device, "The camera failed: $error")

        private fun lose(device: CameraDevice, reason: String) {
            isOpening = false
            camera = device
            if (isClosed) giveBack() else end(reason)
        }
    }

    private fun begin(device: CameraDevice) {
        val sizes = facts[CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP]!!
        val read = sizeToRead(sizes.getOutputSizes(ImageFormat.YUV_420_888).map { it.width to it.height })
        val shown = sizeToShow(sizes.getOutputSizes(SurfaceTexture::class.java).map { it.width to it.height }, read)
        val pictures = ImageReader.newInstance(read.first, read.second, ImageFormat.YUV_420_888, 2).also { pictures = it }
        pictures.setOnImageAvailableListener(Look(), worker)
        main.post {
            if (!isClosed) {
                val screen = textures.createSurfaceProducer().also { screen = it }
                screen.setSize(shown.first, shown.second)
                val targets = listOf(screen.surface, pictures.surface)
                ask { show(device, targets, shown) }
            }
        }
    }

    @Suppress("DEPRECATION") // What takes its place needs Android 9.
    private fun show(device: CameraDevice, targets: List<Surface>, shown: Pair<Int, Int>) = device.createCaptureSession(
        targets,
        object : CameraCaptureSession.StateCallback() {
            override fun onConfigured(session: CameraCaptureSession) {
                ask {
                    val wish = device.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW)
                    targets.forEach(wish::addTarget)
                    aim(wish)
                    session.setRepeatingRequest(wish.build(), null, worker)
                    val builtIn = facts[CameraCharacteristics.SENSOR_ORIENTATION] ?: 0
                    main.post { tell(shown, builtIn) }
                }
            }

            override fun onConfigureFailed(session: CameraCaptureSession) = end("The camera has no such pictures")
        },
        worker,
    )

    private fun tell(shown: Pair<Int, Int>, builtIn: Int) {
        val screen = screen?.takeUnless { isClosed } ?: return
        // Older versions of Android turn it on its way to Flutter, and newer ones hand it over as it comes from the chip.
        val isTurned = screen.handlesCropAndRotation()
        angle = if (isTurned) 0 else builtIn
        val (width, height) = if (isTurned && builtIn % 180 != 0) shown.second to shown.first else shown
        onOpen(mapOf("picture" to screen.id(), "width" to width, "height" to height))
    }

    /** Sharp in the middle, with the light of what is there, and closer than usual. */
    private fun aim(wish: CaptureRequest.Builder) {
        val modes = facts[CameraCharacteristics.CONTROL_AF_AVAILABLE_MODES] ?: intArrayOf()
        if (CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_PICTURE in modes) {
            wish[CaptureRequest.CONTROL_AF_MODE] = CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_PICTURE
        }
        val chip = facts[CameraCharacteristics.SENSOR_INFO_ACTIVE_ARRAY_SIZE] ?: return
        val zoom = zoomFor(most = facts[CameraCharacteristics.SCALER_AVAILABLE_MAX_DIGITAL_ZOOM] ?: 1f)
        val seen = middleOf(chip.width(), chip.height(), zoom)
        wish[CaptureRequest.SCALER_CROP_REGION] = seen.toRect()
        if ((facts[CameraCharacteristics.CONTROL_MAX_REGIONS_AE] ?: 0) > 0) {
            wish[CaptureRequest.CONTROL_AE_REGIONS] =
                arrayOf(MeteringRectangle(litPartOf(seen).toRect(), MeteringRectangle.METERING_WEIGHT_MAX))
        }
    }

    private fun List<Int>.toRect() = Rect(this[0], this[1], this[2], this[3])

    /** Runs beside everything else, and passes over what comes while it is busy. */
    private inner class Look : ImageReader.OnImageAvailableListener {
        private val look = CodeLook()
        private var light = ByteArray(0)
        private var lastLook = 0L

        override fun onImageAvailable(pictures: ImageReader) {
            val picture = try {
                pictures.acquireLatestImage()
            } catch (_: IllegalStateException) {
                null
            } ?: return
            val text = picture.use {
                val now = SystemClock.elapsedRealtime()
                if (isClosed || now - lastLook < LOOK_EVERY_MS) {
                    return
                }

                lastLook = now
                val plane = it.planes[0]
                val buffer = plane.buffer
                if (light.size < plane.rowStride * it.height) {
                    light = ByteArray(plane.rowStride * it.height)
                }
                buffer.get(light, 0, buffer.remaining())
                look.read(light, plane.rowStride, it.width, it.height)
            } ?: return
            main.post {
                if (!isClosed) {
                    onCode(text)
                }
            }
        }
    }

    private fun end(reason: String) {
        main.post {
            if (!isClosed) {
                close()
                onEnd(reason)
            }
        }
    }

    /** On the main thread, once is enough. */
    fun close() {
        if (isClosed) {
            return
        }

        isClosed = true
        worker.post {
            if (!isOpening) {
                giveBack()
            }
        }
    }

    /** The last that the worker does. */
    private fun giveBack() {
        camera?.close()
        pictures?.close()
        // Not before: the camera would still write into it.
        main.post { screen?.release() }
        thread.quitSafely()
    }
}
