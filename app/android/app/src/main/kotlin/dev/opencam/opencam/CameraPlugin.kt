package dev.opencam.opencam

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.ImageFormat
import android.graphics.SurfaceTexture
import android.hardware.camera2.*
import android.media.ImageReader
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.media.MediaFormat
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.SystemClock
import android.provider.Settings
import android.util.Log
import android.util.Size
import android.view.Surface
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import com.google.zxing.BarcodeFormat
import com.google.zxing.BinaryBitmap
import com.google.zxing.DecodeHintType
import com.google.zxing.PlanarYUVLuminanceSource
import com.google.zxing.common.GlobalHistogramBinarizer
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.qrcode.QRCodeReader
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import java.util.EnumMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.math.abs

/**
 * Native Android Camera2 + Hardware MediaCodec (HEVC / AV1 / H.264) capture plugin
 * with runtime permission lifecycle, automatic multi-surface session fallback,
 * full-sensor resolution support, multi-lens switching, and offline ZXing QR scanning.
 */
class CameraPlugin(
    private val activity: Activity,
    private val textures: TextureRegistry,
    private val channel: MethodChannel,
) : MethodChannel.MethodCallHandler {

    companion object {
        private const val TAG = "OpenCamCamera"
        private const val REQ_CAMERA = 4938
        private const val CODEC_H264 = 1
        private const val CODEC_HEVC = 2
        private const val CODEC_AV1 = 5
        private const val QR_TARGET_W = 640
        private const val QR_TARGET_H = 480
        private const val QR_INTERVAL_MS = 180L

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

    private var pendingStartResult: MethodChannel.Result? = null
    private var startRequested = false
    private var waitingForSettingsReturn = false

    @Volatile
    private var engineHandle: Long = 0L
    @Volatile
    private var stopping = false
    @Volatile
    private var qrScanEnabled = false
    @Volatile
    private var qrSurfaceActive = false
    private var lastQrAttemptMs = 0L
    private var qrLumaBuf = ByteArray(QR_TARGET_W * QR_TARGET_H)
    private val qrDecoder = QRCodeReader()
    private val qrHints: Map<DecodeHintType, Any> =
        EnumMap<DecodeHintType, Any>(DecodeHintType::class.java).apply {
            put(DecodeHintType.POSSIBLE_FORMATS, listOf(BarcodeFormat.QR_CODE))
            put(DecodeHintType.TRY_HARDER, true)
        }

    private var requestedLensId = "0"
    private var reqWidth = 1920
    private var reqHeight = 1080
    private var fullSensor = false
    private var actualWidth = 1920
    private var actualHeight = 1080
    private var activeSensorOrientation = 90
    private var activeFacing = "back"
    private var fps = 60
    private var bitrateBps = 14_000_000
    private var codecName = "hevc"
    @Volatile
    private var activeCodecId = CODEC_HEVC

    private fun hasCameraPermission(): Boolean =
        ContextCompat.checkSelfPermission(activity, Manifest.permission.CAMERA) ==
            PackageManager.PERMISSION_GRANTED

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "hasPermission" -> {
                result.success(hasCameraPermission())
            }
            "openAppSettings" -> {
                waitingForSettingsReturn = true
                try {
                    val intent = Intent(
                        Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                        Uri.fromParts("package", activity.packageName, null),
                    )
                    intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    activity.startActivity(intent)
                    result.success(true)
                } catch (t: Throwable) {
                    result.error("SETTINGS_ERR", t.message ?: "Could not open app settings", null)
                }
            }
            "getLenses" -> {
                result.success(enumerateLenses())
            }
            "start" -> {
                startRequested = true
                engineHandle = (call.argument<Number>("handle")?.toLong()) ?: engineHandle
                requestedLensId = call.argument<String>("lensId") ?: requestedLensId
                reqWidth = (call.argument<Number>("width")?.toInt()) ?: 1920
                reqHeight = (call.argument<Number>("height")?.toInt()) ?: 1080
                fullSensor = call.argument<Boolean>("fullSensor") ?: false
                fps = (call.argument<Number>("fps")?.toInt()) ?: 60
                bitrateBps = ((call.argument<Number>("bitrateKbps")?.toInt()) ?: 14_000) * 1000
                codecName = (call.argument<String>("codec") ?: "hevc").lowercase()

                if (!hasCameraPermission()) {
                    // Replace any stale pending callback cleanly.
                    pendingStartResult?.error("PERMISSION_SUPERSEDED", "Superseded by new request", null)
                    pendingStartResult = result
                    ActivityCompat.requestPermissions(
                        activity,
                        arrayOf(Manifest.permission.CAMERA),
                        REQ_CAMERA,
                    )
                    return
                }

                val info = startCamera()
                if (info == null) {
                    result.error("NO_CAMERA", "No camera available on this device", null)
                } else {
                    result.success(info)
                }
            }
            "setQrScan" -> {
                val want = (call.arguments as? Boolean) ?: false
                if (want && !hasCameraPermission()) {
                    result.error("PERMISSION_DENIED", "Camera permission required to scan QR codes", null)
                    return
                }
                qrScanEnabled = want
                if (want && cameraDevice != null && !qrSurfaceActive) {
                    val handle = engineHandle
                    stopCamera()
                    engineHandle = handle
                    qrScanEnabled = true
                    val info = startCamera()
                    if (info != null) {
                        activity.runOnUiThread {
                            channel.invokeMethod("onCameraStarted", info)
                        }
                    }
                }
                result.success(qrScanEnabled)
            }
            "update" -> {
                val nextLens = call.argument<String>("lensId") ?: requestedLensId
                val nextW = (call.argument<Number>("width")?.toInt()) ?: reqWidth
                val nextH = (call.argument<Number>("height")?.toInt()) ?: reqHeight
                val nextFull = call.argument<Boolean>("fullSensor") ?: fullSensor
                val nextFps = (call.argument<Number>("fps")?.toInt()) ?: fps
                val nextCodec = (call.argument<String>("codec") ?: codecName).lowercase()
                val nextBitrate = ((call.argument<Number>("bitrateKbps")?.toInt())
                    ?: (bitrateBps / 1000)) * 1000

                val needsRestart = (nextLens != requestedLensId ||
                    nextW != reqWidth || nextH != reqHeight ||
                    nextFull != fullSensor ||
                    nextFps != fps || nextCodec != codecName || nextBitrate != bitrateBps)
                requestedLensId = nextLens
                reqWidth = nextW
                reqHeight = nextH
                fullSensor = nextFull
                fps = nextFps
                codecName = nextCodec
                bitrateBps = nextBitrate

                if (needsRestart && hasCameraPermission() && (cameraDevice != null || textureEntry != null)) {
                    val handle = engineHandle
                    val keepQr = qrScanEnabled
                    stopCamera()
                    engineHandle = handle
                    qrScanEnabled = keepQr
                    val info = startCamera()
                    if (info != null) {
                        activity.runOnUiThread {
                            channel.invokeMethod("onCameraStarted", info)
                        }
                    }
                    result.success(info)
                } else {
                    applyControls(call)
                    result.success(null)
                }
            }
            "stop" -> {
                startRequested = false
                stopCamera()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    fun onRequestPermissionsResult(
        requestCode: Int,
        @Suppress("UNUSED_PARAMETER") permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        if (requestCode != REQ_CAMERA) return
        val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
        val pending = pendingStartResult
        pendingStartResult = null

        if (granted) {
            val info = startCamera()
            if (info != null) {
                pending?.success(info)
                activity.runOnUiThread {
                    channel.invokeMethod("onCameraStarted", info)
                }
            } else {
                pending?.error("NO_CAMERA", "No camera available on this device", null)
                activity.runOnUiThread {
                    channel.invokeMethod("onCameraError", "No camera available on this device")
                }
            }
        } else {
            val permanent = !ActivityCompat.shouldShowRequestPermissionRationale(
                activity,
                Manifest.permission.CAMERA,
            )
            pending?.error(
                if (permanent) "PERMISSION_PERMANENT" else "PERMISSION_DENIED",
                if (permanent) {
                    "Camera permission permanently denied. Enable it in App Settings."
                } else {
                    "Camera permission is required for OpenCam."
                },
                null,
            )
        }
    }

    fun onActivityResumed() {
        if (waitingForSettingsReturn) {
            waitingForSettingsReturn = false
            if (hasCameraPermission() && startRequested && cameraDevice == null) {
                val info = startCamera()
                if (info != null) {
                    activity.runOnUiThread {
                        channel.invokeMethod("onCameraStarted", info)
                    }
                }
            }
        }
    }

    private fun enumerateLenses(): List<Map<String, Any>> {
        val mgr = activity.getSystemService(Context.CAMERA_SERVICE) as CameraManager
        val raw = mutableListOf<Map<String, Any>>()
        val backFocals = mutableListOf<Pair<String, Float>>()

        for (id in mgr.cameraIdList) {
            try {
                val chars = mgr.getCameraCharacteristics(id)
                val facingInt = chars.get(CameraCharacteristics.LENS_FACING)
                if (facingInt == CameraCharacteristics.LENS_FACING_BACK) {
                    val f = chars.get(CameraCharacteristics.LENS_INFO_AVAILABLE_FOCAL_LENGTHS)
                        ?.firstOrNull() ?: 4.0f
                    backFocals.add(id to f)
                }
            } catch (_: Throwable) {
            }
        }
        val sortedBack = backFocals.sortedBy { it.second }.map { it.first }

        for (id in mgr.cameraIdList) {
            try {
                val chars = mgr.getCameraCharacteristics(id)
                val facingInt = chars.get(CameraCharacteristics.LENS_FACING)
                val facing = when (facingInt) {
                    CameraCharacteristics.LENS_FACING_FRONT -> "front"
                    CameraCharacteristics.LENS_FACING_BACK -> "back"
                    else -> "external"
                }
                val focal = chars.get(CameraCharacteristics.LENS_INFO_AVAILABLE_FOCAL_LENGTHS)
                    ?.firstOrNull() ?: 4.0f
                val maxZoom = chars.get(CameraCharacteristics.SCALER_AVAILABLE_MAX_DIGITAL_ZOOM)
                    ?.coerceAtLeast(1.0f) ?: 4.0f
                val activeRect = chars.get(CameraCharacteristics.SENSOR_INFO_ACTIVE_ARRAY_SIZE)
                val sensorW = activeRect?.width() ?: 1920
                val sensorH = activeRect?.height() ?: 1080
                val maxFps = chars.get(CameraCharacteristics.CONTROL_AE_AVAILABLE_TARGET_FPS_RANGES)
                    ?.maxOfOrNull { it.upper }?.coerceIn(30, 120) ?: 60

                val map = chars.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
                val sizes = (map?.getOutputSizes(MediaCodec::class.java)
                    ?: map?.getOutputSizes(SurfaceTexture::class.java)
                    ?: emptyArray())
                    .filter { it.width >= 640 && it.height >= 480 && it.width % 2 == 0 && it.height % 2 == 0 }
                    .distinctBy { it.width to it.height }
                    .sortedByDescending { it.width.toLong() * it.height.toLong() }
                    .take(14)
                    .map { listOf(it.width, it.height) }

                val label = when (facing) {
                    "front" -> "Front"
                    "external" -> "External $id"
                    else -> {
                        val idx = sortedBack.indexOf(id)
                        when {
                            sortedBack.size <= 1 -> "Wide"
                            idx == 0 && sortedBack.size >= 2 -> "Ultra-Wide"
                            idx == sortedBack.lastIndex && sortedBack.size >= 3 -> "Telephoto"
                            else -> "Wide"
                        }
                    }
                }

                raw.add(
                    mapOf(
                        "id" to id,
                        "label" to label,
                        "facing" to facing,
                        "focalMm" to focal.toDouble(),
                        "maxZoom" to maxZoom.toDouble(),
                        "sensorWidth" to sensorW,
                        "sensorHeight" to sensorH,
                        "maxFps" to maxFps,
                        "supportedSizes" to sizes,
                    ),
                )
            } catch (_: Throwable) {
            }
        }
        return raw
    }

    private fun resolveEncoder(preferred: String): Triple<String, Int, MediaCodecInfo.VideoCapabilities?> {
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
            val match = infos.firstOrNull { info ->
                info.isEncoder &&
                    info.supportedTypes.any { it.equals(mime, ignoreCase = true) } &&
                    (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q || info.isHardwareAccelerated)
            }
            if (match != null) {
                val caps = try {
                    match.getCapabilitiesForType(mime).videoCapabilities
                } catch (_: Throwable) {
                    null
                }
                return Triple(mime, id, caps)
            }
        }
        return Triple(MediaFormat.MIMETYPE_VIDEO_AVC, CODEC_H264, null)
    }

    private fun resolveCaptureSize(
        chars: CameraCharacteristics,
        videoCaps: MediaCodecInfo.VideoCapabilities?,
    ): Size {
        val map = chars.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
        val activeRect = chars.get(CameraCharacteristics.SENSOR_INFO_ACTIVE_ARRAY_SIZE)
        val rawSizes = (map?.getOutputSizes(MediaCodec::class.java)
            ?: map?.getOutputSizes(SurfaceTexture::class.java)
            ?: arrayOf(Size(1920, 1080)))
            .filter { it.width >= 320 && it.height >= 240 && it.width % 2 == 0 && it.height % 2 == 0 }

        val supported = rawSizes.filter { s ->
            videoCaps == null || videoCaps.isSizeSupported(s.width, s.height)
        }.ifEmpty { rawSizes }

        if (supported.isEmpty()) {
            return Size(reqWidth.coerceIn(320, 3840) and -2, reqHeight.coerceIn(240, 2160) and -2)
        }

        if (fullSensor) {
            val sensorAspect = if (activeRect != null && activeRect.height() > 0) {
                activeRect.width().toDouble() / activeRect.height().toDouble()
            } else {
                4.0 / 3.0
            }
            val nativeAspectSizes = supported.filter { s ->
                val aspect = s.width.toDouble() / s.height.toDouble()
                abs(aspect - sensorAspect) <= 0.06
            }
            val pool = nativeAspectSizes.ifEmpty { supported }
            return pool.maxByOrNull { it.width.toLong() * it.height.toLong() } ?: supported.first()
        }

        return supported.minByOrNull { s ->
            abs(s.width - reqWidth) + abs(s.height - reqHeight)
        } ?: supported.first()
    }

    private fun resolveQrSize(chars: CameraCharacteristics): Size {
        val map = chars.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
        val yuvSizes = map?.getOutputSizes(ImageFormat.YUV_420_888)
            ?.filter { it.width in 480..1280 && it.height in 320..960 }
        if (yuvSizes != null && yuvSizes.isNotEmpty()) {
            return yuvSizes.minByOrNull { s ->
                abs(s.width - QR_TARGET_W) + abs(s.height - QR_TARGET_H)
            } ?: yuvSizes.first()
        }
        return Size(QR_TARGET_W, QR_TARGET_H)
    }

    private fun decodeQrFromLuma(luma: ByteArray, w: Int, hPx: Int): String? {
        val source = PlanarYUVLuminanceSource(luma, w, hPx, 0, 0, w, hPx, false)
        // 1) HybridBinarizer (best for normal lighting)
        try {
            val res = qrDecoder.decode(BinaryBitmap(HybridBinarizer(source)), qrHints)?.text
            if (res != null) return res
        } catch (_: Throwable) {
        } finally {
            qrDecoder.reset()
        }
        // 2) GlobalHistogramBinarizer (better for bright monitors / screen glare)
        try {
            val res = qrDecoder.decode(BinaryBitmap(GlobalHistogramBinarizer(source)), qrHints)?.text
            if (res != null) return res
        } catch (_: Throwable) {
        } finally {
            qrDecoder.reset()
        }
        // 3) Inverted luminance (handles dark-on-light or light-on-dark QR)
        try {
            val res = qrDecoder.decode(BinaryBitmap(HybridBinarizer(source.invert())), qrHints)?.text
            if (res != null) return res
        } catch (_: Throwable) {
        } finally {
            qrDecoder.reset()
        }
        return null
    }

    private fun createQrReader(size: Size, h: Handler): ImageReader {
        val reader = ImageReader.newInstance(size.width, size.height, ImageFormat.YUV_420_888, 2)
        reader.setOnImageAvailableListener({ r ->
            val img = try { r.acquireLatestImage() } catch (_: Throwable) { null }
                ?: return@setOnImageAvailableListener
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

                val decoded = decodeQrFromLuma(qrLumaBuf, w, hPx)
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

    private fun openSessionWithFallback(
        device: CameraDevice,
        surfaceChains: List<List<Surface>>,
        chainIndex: Int,
        h: Handler,
    ) {
        if (stopping || chainIndex >= surfaceChains.size) {
            Log.e(TAG, "All camera capture session configurations failed")
            activity.runOnUiThread {
                channel.invokeMethod("onCameraError", "Camera session failed to configure")
            }
            return
        }
        val targets = surfaceChains[chainIndex]
        if (targets.isEmpty()) {
            openSessionWithFallback(device, surfaceChains, chainIndex + 1, h)
            return
        }
        val builder = try {
            val template = if (targets.size >= 2 && encoderSurface != null && targets.contains(encoderSurface)) {
                CameraDevice.TEMPLATE_RECORD
            } else {
                CameraDevice.TEMPLATE_PREVIEW
            }
            device.createCaptureRequest(template).apply {
                targets.forEach { addTarget(it) }
                set(CaptureRequest.CONTROL_MODE, CaptureRequest.CONTROL_MODE_AUTO)
                set(
                    CaptureRequest.CONTROL_AF_MODE,
                    CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_VIDEO,
                )
            }
        } catch (t: Throwable) {
            Log.w(TAG, "createCaptureRequest failed for chain $chainIndex: ${t.message}")
            openSessionWithFallback(device, surfaceChains, chainIndex + 1, h)
            return
        }
        previewBuilder = builder
        @Suppress("DEPRECATION")
        try {
            device.createCaptureSession(
                targets,
                object : CameraCaptureSession.StateCallback() {
                    override fun onConfigured(session: CameraCaptureSession) {
                        if (stopping) {
                            try { session.close() } catch (_: Throwable) {}
                            return
                        }
                        captureSession = session
                        qrSurfaceActive = qrReader?.surface?.let { targets.contains(it) } ?: false
                        try {
                            session.setRepeatingRequest(builder.build(), null, h)
                        } catch (e: Throwable) {
                            Log.e(TAG, "setRepeatingRequest failed: ${e.message}")
                        }
                    }

                    override fun onConfigureFailed(session: CameraCaptureSession) {
                        Log.w(TAG, "Capture session failed for ${targets.size} targets (chain $chainIndex), trying fallback")
                        openSessionWithFallback(device, surfaceChains, chainIndex + 1, h)
                    }
                },
                h,
            )
        } catch (t: Throwable) {
            Log.w(TAG, "createCaptureSession threw for chain $chainIndex: ${t.message}")
            openSessionWithFallback(device, surfaceChains, chainIndex + 1, h)
        }
    }

    @SuppressLint("MissingPermission")
    private fun startCamera(): Map<String, Any>? {
        val savedHandle = engineHandle
        val savedQr = qrScanEnabled
        stopCamera()
        engineHandle = savedHandle
        qrScanEnabled = savedQr

        val mgr = activity.getSystemService(Context.CAMERA_SERVICE) as CameraManager
        val cameraId = mgr.cameraIdList.firstOrNull { it == requestedLensId }
            ?: mgr.cameraIdList.firstOrNull { id ->
                mgr.getCameraCharacteristics(id)
                    .get(CameraCharacteristics.LENS_FACING) == CameraCharacteristics.LENS_FACING_BACK
            } ?: mgr.cameraIdList.firstOrNull() ?: return null

        val chars = mgr.getCameraCharacteristics(cameraId)
        activeSensorOrientation = chars.get(CameraCharacteristics.SENSOR_ORIENTATION) ?: 90
        activeFacing = when (chars.get(CameraCharacteristics.LENS_FACING)) {
            CameraCharacteristics.LENS_FACING_FRONT -> "front"
            CameraCharacteristics.LENS_FACING_BACK -> "back"
            else -> "external"
        }

        val (mime, codecId, videoCaps) = resolveEncoder(codecName)
        activeCodecId = codecId
        val chosen = resolveCaptureSize(chars, videoCaps)
        actualWidth = chosen.width
        actualHeight = chosen.height
        val qrSize = resolveQrSize(chars)

        stopping = false
        val t = HandlerThread("opencam-camera").apply { start() }
        thread = t
        val h = Handler(t.looper)
        handler = h

        val entry = textures.createSurfaceTexture()
        entry.surfaceTexture().setDefaultBufferSize(actualWidth, actualHeight)
        textureEntry = entry
        val prevSurface = Surface(entry.surfaceTexture())
        previewSurface = prevSurface
        val encSurface = startEncoder(mime, actualWidth, actualHeight)
        encoderSurface = encSurface
        val reader = createQrReader(qrSize, h)
        qrReader = reader
        val qrSurface = reader.surface

        val chains = mutableListOf<List<Surface>>()
        if (encSurface != null) {
            chains.add(listOf(prevSurface, encSurface, qrSurface))
            if (qrScanEnabled) {
                chains.add(listOf(prevSurface, qrSurface))
                chains.add(listOf(prevSurface, encSurface))
            } else {
                chains.add(listOf(prevSurface, encSurface))
                chains.add(listOf(prevSurface, qrSurface))
            }
        } else {
            chains.add(listOf(prevSurface, qrSurface))
        }
        chains.add(listOf(prevSurface))

        try {
            mgr.openCamera(
                cameraId,
                object : CameraDevice.StateCallback() {
                    override fun onOpened(device: CameraDevice) {
                        if (stopping) {
                            try { device.close() } catch (_: Throwable) {}
                            return
                        }
                        cameraDevice = device
                        openSessionWithFallback(device, chains, 0, h)
                    }

                    override fun onDisconnected(device: CameraDevice) {
                        stopCamera()
                    }

                    override fun onError(device: CameraDevice, error: Int) {
                        Log.e(TAG, "CameraDevice onError: $error")
                        stopCamera()
                        activity.runOnUiThread {
                            channel.invokeMethod("onCameraError", "Camera error ($error)")
                        }
                    }
                },
                h,
            )
        } catch (t: Throwable) {
            Log.e(TAG, "openCamera threw: ${t.message}")
            stopCamera()
            return null
        }

        return mapOf(
            "textureId" to entry.id(),
            "width" to actualWidth,
            "height" to actualHeight,
            "sensorOrientation" to activeSensorOrientation,
            "facing" to activeFacing,
            "lensId" to cameraId,
        )
    }

    private fun startEncoder(mime: String, encW: Int, encH: Int): Surface? {
        return try {
            val format = MediaFormat.createVideoFormat(mime, encW, encH).apply {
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
                                        encW,
                                        encH,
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
            val zoom = (call.argument<Number>("zoom")?.toFloat() ?: 1.0f).coerceIn(1.0f, 12.0f)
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
        qrSurfaceActive = false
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
