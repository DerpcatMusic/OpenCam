package dev.opencam.opencam

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.ImageFormat
import android.hardware.camera2.*
import android.media.ImageReader
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.media.MediaFormat
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.SystemClock
import android.view.Surface
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import com.google.zxing.BarcodeFormat
import com.google.zxing.BinaryBitmap
import com.google.zxing.DecodeHintType
import com.google.zxing.PlanarYUVLuminanceSource
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.qrcode.QRCodeReader
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import java.util.EnumMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * Native Android Camera2 + Hardware MediaCodec (HEVC / AV1 / H.264) capture plugin
 * with an embedded offline ZXing QR scanner for instant PC pairing.
 *
 * Preview flows Camera2 -> Flutter SurfaceTexture (zero-copy GPU).
 * Video flows Camera2 -> hardware MediaCodec input Surface -> Rust QUIC/USB via JNI.
 * Optional QR frames flow Camera2 -> 640x360 YUV ImageReader (sampled at 4 Hz only while scanning).
 */
class CameraPlugin(
    private val activity: Activity,
    private val textures: TextureRegistry,
    private val channel: MethodChannel,
) : MethodChannel.MethodCallHandler {

    companion object {
        private const val REQ_CAMERA = 4938
        private const val CODEC_H264 = 1
        private const val CODEC_HEVC = 2
        private const val CODEC_AV1 = 5
        private const val QR_WIDTH = 640
        private const val QR_HEIGHT = 360
        private const val QR_INTERVAL_MS = 220L

        init {
            try {
                System.loadLibrary("opencam_core")
            } catch (_: UnsatisfiedLinkError) {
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
    private var qrReader: ImageReader? = null
    private var cameraDevice: CameraDevice? = null
    private var captureSession: CameraCaptureSession? = null
    private var previewBuilder: CaptureRequest.Builder? = null
    private var encoder: MediaCodec? = null
    @Volatile
    private var engineHandle: Long = 0L
    @Volatile
    private var stopping = false
    @Volatile
    private var qrScanEnabled = false
    private var lastQrAttemptMs = 0L
    private var qrLumaBuf = ByteArray(QR_WIDTH * QR_HEIGHT)
    private val qrDecoder = QRCodeReader()
    private val qrHints: Map<DecodeHintType, Any> = EnumMap<DecodeHintType, Any>(DecodeHintType::class.java).apply {
        put(DecodeHintType.POSSIBLE_FORMATS, listOf(BarcodeFormat.QR_CODE))
        put(DecodeHintType.TRY_HARDER, true)
    }

    private var width = 1280
    private var height = 720
    private var fps = 60
    private var bitrateBps = 14_000_000
    private var codecName = "hevc"
    @Volatile
    private var activeCodecId = CODEC_HEVC

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "start" -> {
                engineHandle = (call.argument<Number>("handle")?.toLong()) ?: 0L
                width = (call.argument<Number>("width")?.toInt()) ?: 1280
                height = (call.argument<Number>("height")?.toInt()) ?: 720
                fps = (call.argument<Number>("fps")?.toInt()) ?: 60
                bitrateBps = ((call.argument<Number>("bitrateKbps")?.toInt()) ?: 14_000) * 1000
                codecName = (call.argument<String>("codec") ?: "hevc").lowercase()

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
            "setQrScan" -> {
                qrScanEnabled = (call.arguments as? Boolean) ?: false
                result.success(qrScanEnabled)
            }
            "update" -> {
                val nextW = (call.argument<Number>("width")?.toInt()) ?: width
                val nextH = (call.argument<Number>("height")?.toInt()) ?: height
                val nextFps = (call.argument<Number>("fps")?.toInt()) ?: fps
                val nextCodec = (call.argument<String>("codec") ?: codecName).lowercase()
                val nextBitrate = ((call.argument<Number>("bitrateKbps")?.toInt())
                    ?: (bitrateBps / 1000)) * 1000

                val needsRestart = (nextW != width || nextH != height ||
                    nextFps != fps || nextCodec != codecName || nextBitrate != bitrateBps)
                width = nextW
                height = nextH
                fps = nextFps
                codecName = nextCodec
                bitrateBps = nextBitrate

                if (needsRestart && cameraDevice != null) {
                    val handle = engineHandle
                    stopCamera()
                    engineHandle = handle
                    startCamera()
                } else {
                    applyControls(call)
                }
                result.success(null)
            }
            "stop" -> {
                stopCamera()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun resolveEncoder(preferred: String): Pair<String, Int> {
        val candidates: List<Pair<String, Int>> = when (preferred) {
            "av1" -> listOf(
                MediaFormat.MIMETYPE_VIDEO_AV1 to CODEC_AV1,
                MediaFormat.MIMETYPE_VIDEO_HEVC to CODEC_HEVC,
                MediaFormat.MIMETYPE_VIDEO_AVC to CODEC_H264,
            )
            "hevc", "h265" -> listOf(
                MediaFormat.MIMETYPE_VIDEO_HEVC to CODEC_HEVC,
                MediaFormat.MIMETYPE_VIDEO_AVC to CODEC_H264,
            )
            else -> listOf(MediaFormat.MIMETYPE_VIDEO_AVC to CODEC_H264)
        }
        val infos = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos
        for ((mime, id) in candidates) {
            val hasHw = infos.any { info ->
                info.isEncoder &&
                    info.supportedTypes.any { it.equals(mime, ignoreCase = true) } &&
                    (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q || info.isHardwareAccelerated)
            }
            if (hasHw) return mime to id
        }
        return MediaFormat.MIMETYPE_VIDEO_AVC to CODEC_H264
    }

    private fun createQrReader(h: Handler): ImageReader {
        val reader = ImageReader.newInstance(QR_WIDTH, QR_HEIGHT, ImageFormat.YUV_420_888, 2)
        reader.setOnImageAvailableListener({ r ->
            val img = try { r.acquireLatestImage() } catch (_: Throwable) { null } ?: return@setOnImageAvailableListener
            try {
                if (!qrScanEnabled || stopping) return@setOnImageAvailableListener
                val now = SystemClock.elapsedRealtime()
                if (now - lastQrAttemptMs < QR_INTERVAL_MS) return@setOnImageAvailableListener
                lastQrAttemptMs = now

                val w = img.width
                val hPx = img.height
                val needed = w * hPx
                if (qrLumaBuf.size != needed) {
                    qrLumaBuf = ByteArray(needed)
                }
                val plane = img.planes[0]
                val buf = plane.buffer
                val rowStride = plane.rowStride
                if (rowStride == w && buf.remaining() >= needed) {
                    buf.get(qrLumaBuf, 0, needed)
                } else {
                    for (row in 0 until hPx) {
                        val pos = row * rowStride
                        if (pos + w > buf.limit()) break
                        buf.position(pos)
                        buf.get(qrLumaBuf, row * w, w)
                    }
                }

                val source = PlanarYUVLuminanceSource(
                    qrLumaBuf,
                    w,
                    hPx,
                    0,
                    0,
                    w,
                    hPx,
                    false,
                )
                val decoded = try {
                    qrDecoder.decode(BinaryBitmap(HybridBinarizer(source)), qrHints)?.text
                } catch (_: Throwable) {
                    null
                } finally {
                    qrDecoder.reset()
                }

                if (decoded != null && decoded.startsWith("opencam2://")) {
                    qrScanEnabled = false
                    activity.runOnUiThread {
                        channel.invokeMethod("onQrScanned", decoded)
                    }
                }
            } finally {
                try { img.close() } catch (_: Throwable) {}
            }
        }, h)
        return reader
    }

    @SuppressLint("MissingPermission")
    private fun startCamera(): Long? {
        val savedHandle = engineHandle
        stopCamera()
        engineHandle = savedHandle

        val mgr = activity.getSystemService(Context.CAMERA_SERVICE) as CameraManager
        val cameraId = mgr.cameraIdList.firstOrNull { id ->
            mgr.getCameraCharacteristics(id)
                .get(CameraCharacteristics.LENS_FACING) == CameraCharacteristics.LENS_FACING_BACK
        } ?: mgr.cameraIdList.firstOrNull() ?: return null

        stopping = false
        val t = HandlerThread("opencam-camera").apply { start() }
        thread = t
        val h = Handler(t.looper)
        handler = h

        val entry = textures.createSurfaceTexture()
        entry.surfaceTexture().setDefaultBufferSize(width, height)
        textureEntry = entry
        val prevSurface = Surface(entry.surfaceTexture())
        previewSurface = prevSurface
        val encSurface = startEncoder()
        encoderSurface = encSurface
        val reader = createQrReader(h)
        qrReader = reader
        val qrSurface = reader.surface

        mgr.openCamera(
            cameraId,
            object : CameraDevice.StateCallback() {
                override fun onOpened(device: CameraDevice) {
                    cameraDevice = device
                    val targets = listOfNotNull(prevSurface, encSurface, qrSurface)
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
        val (mime, codecId) = resolveEncoder(codecName)
        activeCodecId = codecId
        return try {
            val format = MediaFormat.createVideoFormat(mime, width, height).apply {
                setInteger(
                    MediaFormat.KEY_COLOR_FORMAT,
                    MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface,
                )
                setInteger(MediaFormat.KEY_BIT_RATE, bitrateBps)
                setInteger(MediaFormat.KEY_FRAME_RATE, fps)
                setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1)
                setInteger(MediaFormat.KEY_PRIORITY, 0)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    setInteger(MediaFormat.KEY_LOW_LATENCY, 1)
                }
            }
            val codec = MediaCodec.createEncoderByType(mime)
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
                                        activeCodecId,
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
        qrScanEnabled = false
        engineHandle = 0L
        val h = handler
        val t = thread
        val releaseAction = Runnable {
            try { captureSession?.close() } catch (_: Throwable) {}
            try { cameraDevice?.close() } catch (_: Throwable) {}
            try { encoder?.stop() } catch (_: Throwable) {}
            try { encoder?.release() } catch (_: Throwable) {}
            try { encoderSurface?.release() } catch (_: Throwable) {}
            try { qrReader?.close() } catch (_: Throwable) {}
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
        qrReader = null
        previewSurface = null
        textureEntry = null
        thread = null
        handler = null
    }
}
