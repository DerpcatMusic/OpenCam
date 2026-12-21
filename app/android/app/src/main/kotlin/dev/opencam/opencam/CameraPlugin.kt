package dev.opencam.opencam

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.hardware.camera2.*
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.view.Surface
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * Lean native Android Camera2 + Hardware MediaCodec H.264 capture plugin.
 *
 * Preview goes straight from Camera2 -> Flutter SurfaceTexture (zero-copy GPU).
 * Stream video goes straight from Camera2 -> MediaCodec input Surface -> Rust QUIC core via JNI.
 */
class CameraPlugin(
    private val activity: Activity,
    private val textures: TextureRegistry,
) : MethodChannel.MethodCallHandler {

    companion object {
        private const val REQ_CAMERA = 4938

        init {
            try {
                System.loadLibrary("opencam_core")
            } catch (_: UnsatisfiedLinkError) {
                // Core .so optional during pure-UI tests.
            }
        }

        @JvmStatic
        private external fun nativePushFrame(
            handle: Long,
            codecId: Int,
            width: Int,
            height: Int,
            rotation: Int,
            keyframe: Boolean,
            ptsUs: Long,
            data: ByteArray,
            len: Int,
        ): Boolean
    }

    private var thread: HandlerThread? = null
    private var handler: Handler? = null
    private var textureEntry: TextureRegistry.SurfaceTextureEntry? = null
    private var previewSurface: Surface? = null
    private var encoderSurface: Surface? = null
    private var cameraDevice: CameraDevice? = null
    private var captureSession: CameraCaptureSession? = null
    private var previewBuilder: CaptureRequest.Builder? = null
    private var encoder: MediaCodec? = null
    @Volatile
    private var engineHandle: Long = 0L
    @Volatile
    private var stopping = false
    private var width = 1280
    private var height = 720
    private var fps = 60

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "start" -> {
                engineHandle = (call.argument<Number>("handle")?.toLong()) ?: 0L
                width = (call.argument<Number>("width")?.toInt()) ?: 1280
                height = (call.argument<Number>("height")?.toInt()) ?: 720
                fps = (call.argument<Number>("fps")?.toInt()) ?: 60

                if (ContextCompat.checkSelfPermission(activity, Manifest.permission.CAMERA)
                    != PackageManager.PERMISSION_GRANTED
                ) {
                    ActivityCompat.requestPermissions(
                        activity,
                        arrayOf(Manifest.permission.CAMERA),
                        REQ_CAMERA,
                    )
                    result.error("PERMISSION", "Camera permission requested; tap Connect again", null)
                    return
                }
                val id = startCamera()
                if (id == null) {
                    result.error("NO_CAMERA", "No camera available on this device", null)
                } else {
                    result.success(id)
                }
            }
            "update" -> {
                applyControls(call)
                result.success(null)
            }
            "stop" -> {
                stopCamera()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    @SuppressLint("MissingPermission")
    private fun startCamera(): Long? {
        stopCamera()
        val mgr = activity.getSystemService(Context.CAMERA_SERVICE) as CameraManager
        val cameraId = mgr.cameraIdList.firstOrNull { id ->
            mgr.getCameraCharacteristics(id)
                .get(CameraCharacteristics.LENS_FACING) == CameraCharacteristics.LENS_FACING_BACK
        } ?: mgr.cameraIdList.firstOrNull() ?: return null

        stopping = false
        val t = HandlerThread("opencam-camera").apply { start() }
        thread = t
        handler = Handler(t.looper)

        val entry = textures.createSurfaceTexture()
        entry.surfaceTexture().setDefaultBufferSize(width, height)
        textureEntry = entry
        val prevSurface = Surface(entry.surfaceTexture())
        previewSurface = prevSurface
        val encSurface = startEncoder()
        encoderSurface = encSurface

        mgr.openCamera(
            cameraId,
            object : CameraDevice.StateCallback() {
                override fun onOpened(device: CameraDevice) {
                    cameraDevice = device
                    val targets = listOfNotNull(prevSurface, encSurface)
                    val builder = device.createCaptureRequest(CameraDevice.TEMPLATE_RECORD).apply {
                        targets.forEach { addTarget(it) }
                        set(CaptureRequest.CONTROL_MODE, CaptureRequest.CONTROL_MODE_AUTO)
                        set(
                            CaptureRequest.CONTROL_AF_MODE,
                            CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_VIDEO,
                        )
                    }
                    previewBuilder = builder
                    @Suppress("DEPRECATION")
                    device.createCaptureSession(
                        targets,
                        object : CameraCaptureSession.StateCallback() {
                            override fun onConfigured(session: CameraCaptureSession) {
                                captureSession = session
                                session.setRepeatingRequest(builder.build(), null, handler)
                            }

                            override fun onConfigureFailed(session: CameraCaptureSession) {}
                        },
                        handler,
                    )
                }

                override fun onDisconnected(device: CameraDevice) = stopCamera()
                override fun onError(device: CameraDevice, error: Int) = stopCamera()
            },
            handler,
        )
        return entry.id()
    }

    private fun startEncoder(): Surface? {
        return try {
            val format = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, width, height).apply {
                setInteger(
                    MediaFormat.KEY_COLOR_FORMAT,
                    MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface,
                )
                setInteger(MediaFormat.KEY_BIT_RATE, 12_000_000)
                setInteger(MediaFormat.KEY_FRAME_RATE, fps)
                setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1)
                setInteger(MediaFormat.KEY_PRIORITY, 0)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    setInteger(MediaFormat.KEY_LOW_LATENCY, 1)
                }
            }
            val codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
            codec.setCallback(
                object : MediaCodec.Callback() {
                    override fun onInputBufferAvailable(mc: MediaCodec, index: Int) {}
                    override fun onOutputBufferAvailable(
                        mc: MediaCodec,
                        index: Int,
                        info: MediaCodec.BufferInfo,
                    ) {
                        if (stopping) return
                        try {
                            val buf = mc.getOutputBuffer(index)
                            val handle = engineHandle
                            if (buf != null && info.size > 0 && handle != 0L) {
                                val bytes = ByteArray(info.size)
                                buf.position(info.offset)
                                buf.get(bytes)
                                val key = (info.flags and MediaCodec.BUFFER_FLAG_KEY_FRAME) != 0
                                try {
                                    nativePushFrame(
                                        handle,
                                        1, // H.264
                                        width,
                                        height,
                                        0,
                                        key,
                                        info.presentationTimeUs,
                                        bytes,
                                        info.size,
                                    )
                                } catch (_: UnsatisfiedLinkError) {
                                }
                            }
                            mc.releaseOutputBuffer(index, false)
                        } catch (_: IllegalStateException) {
                        }
                    }

                    override fun onError(mc: MediaCodec, e: MediaCodec.CodecException) {}
                    override fun onOutputFormatChanged(mc: MediaCodec, fmt: MediaFormat) {}
                },
                handler,
            )
            codec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            val surface = codec.createInputSurface()
            codec.start()
            encoder = codec
            surface
        } catch (_: Throwable) {
            null
        }
    }

    private fun applyControls(call: MethodCall) {
        val builder = previewBuilder ?: return
        val session = captureSession ?: return
        val torch = call.argument<Boolean>("torch") ?: false
        builder.set(
            CaptureRequest.FLASH_MODE,
            if (torch) CaptureRequest.FLASH_MODE_TORCH else CaptureRequest.FLASH_MODE_OFF,
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val zoom = (call.argument<Number>("zoom")?.toFloat() ?: 1.0f).coerceIn(1.0f, 8.0f)
            builder.set(CaptureRequest.CONTROL_ZOOM_RATIO, zoom)
        }
        val autoExposure = call.argument<Boolean>("autoExposure") ?: true
        if (!autoExposure) {
            builder.set(CaptureRequest.CONTROL_AE_MODE, CaptureRequest.CONTROL_AE_MODE_OFF)
            call.argument<Number>("iso")?.toInt()?.let {
                builder.set(CaptureRequest.SENSOR_SENSITIVITY, it)
            }
            call.argument<Number>("shutterUs")?.toLong()?.let {
                builder.set(CaptureRequest.SENSOR_EXPOSURE_TIME, it * 1_000L)
            }
        } else {
            builder.set(CaptureRequest.CONTROL_AE_MODE, CaptureRequest.CONTROL_AE_MODE_ON)
        }
        val autoFocus = call.argument<Boolean>("autoFocus") ?: true
        if (!autoFocus) {
            builder.set(CaptureRequest.CONTROL_AF_MODE, CaptureRequest.CONTROL_AF_MODE_OFF)
            call.argument<Number>("focusDistance")?.toFloat()?.let {
                builder.set(CaptureRequest.LENS_FOCUS_DISTANCE, it)
            }
        } else {
            builder.set(
                CaptureRequest.CONTROL_AF_MODE,
                CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_VIDEO,
            )
        }
        try {
            session.setRepeatingRequest(builder.build(), null, handler)
        } catch (_: CameraAccessException) {
        }
    }

    fun stopCamera() {
        stopping = true
        engineHandle = 0L
        val h = handler
        val t = thread
        val releaseAction = Runnable {
            try { captureSession?.close() } catch (_: Throwable) {}
            try { cameraDevice?.close() } catch (_: Throwable) {}
            try { encoder?.stop() } catch (_: Throwable) {}
            try { encoder?.release() } catch (_: Throwable) {}
            try { encoderSurface?.release() } catch (_: Throwable) {}
            try { previewSurface?.release() } catch (_: Throwable) {}
            try { textureEntry?.release() } catch (_: Throwable) {}
        }
        if (h != null && t != null && t.isAlive && Thread.currentThread() !== t) {
            val latch = CountDownLatch(1)
            h.post {
                releaseAction.run()
                latch.countDown()
            }
            latch.await(1500, TimeUnit.MILLISECONDS)
        } else {
            releaseAction.run()
        }
        try { t?.quitSafely() } catch (_: Throwable) {}
        captureSession = null
        cameraDevice = null
        previewBuilder = null
        encoder = null
        encoderSurface = null
        previewSurface = null
        textureEntry = null
        thread = null
        handler = null
    }
}
