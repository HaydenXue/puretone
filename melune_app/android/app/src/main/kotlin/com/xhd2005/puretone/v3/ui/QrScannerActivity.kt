package com.xhd2005.puretone.v3.ui

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ImageFormat
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.SurfaceTexture
import android.graphics.Typeface
import android.graphics.drawable.ColorDrawable
import android.graphics.drawable.GradientDrawable
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CaptureRequest
import android.media.ImageReader
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.util.Size
import android.util.TypedValue
import android.view.Gravity
import android.view.HapticFeedbackConstants
import android.view.Surface
import android.view.TextureView
import android.view.View
import android.view.ViewGroup
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import com.google.zxing.BarcodeFormat
import com.google.zxing.BinaryBitmap
import com.google.zxing.DecodeHintType
import com.google.zxing.MultiFormatReader
import com.google.zxing.PlanarYUVLuminanceSource
import com.google.zxing.RGBLuminanceSource
import com.google.zxing.common.HybridBinarizer
import java.util.EnumMap
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Full-screen native Camera2 + ZXing QR Code Scanner Activity for MELUNE v3.
 * Features:
 * - Real-time back camera viewfinder (Camera2 + TextureView + YUV_420_888 ZXing decode)
 * - Torch toggle, Gallery QR image decode, and Manual/Clipboard pairing link entry
 * - Graceful automatic fallback when running on camera-less emulators
 */
class QrScannerActivity : Activity() {

    private var cameraThread: HandlerThread? = null
    private var cameraHandler: Handler? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    private var textureView: TextureView? = null
    private var statusText: TextView? = null
    private var torchBtn: TextView? = null
    private var manualPanel: LinearLayout? = null
    private var manualInput: EditText? = null

    private var cameraDevice: CameraDevice? = null
    private var captureSession: CameraCaptureSession? = null
    private var previewRequestBuilder: CaptureRequest.Builder? = null
    private var imageReader: ImageReader? = null
    private var previewSize: Size = Size(1280, 720)
    private var torchOn = false
    private var manualMode = false

    private val decodedOnce = AtomicBoolean(false)
    private var lastDecodeAttemptMs = 0L

    private val qrReader: MultiFormatReader = MultiFormatReader().apply {
        val hints = EnumMap<DecodeHintType, Any>(DecodeHintType::class.java)
        hints[DecodeHintType.POSSIBLE_FORMATS] = listOf(BarcodeFormat.QR_CODE)
        hints[DecodeHintType.TRY_HARDER] = true
        setHints(hints)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window?.setBackgroundDrawable(ColorDrawable(Color.BLACK))

        val density = resources.displayMetrics.density
        val dp: (Int) -> Int = { v -> (v * density + 0.5f).toInt() }

        val root = FrameLayout(this).apply {
            setBackgroundColor(Color.BLACK)
            layoutParams = ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            )
        }

        // 1. Live Camera Preview TextureView
        val tv = TextureView(this).apply {
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT,
            )
        }
        textureView = tv
        root.addView(tv)

        // 2. Apple-style Translucent Dark Vignette + Luminous Corner Viewfinder Overlay
        val overlay = _ScanReticleView(this).apply {
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT,
            )
        }
        root.addView(overlay)

        // 3. Top Navigation Chrome (Close + Title + Torch)
        val topBar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(18), dp(42), dp(18), dp(14))
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.TOP,
            )
        }

        val closeBtn = makeGlassPill("关闭", dp) {
            setResult(Activity.RESULT_CANCELED)
            finish()
        }
        val titleView = TextView(this).apply {
            text = "扫一扫连接弥音设备"
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 16.5f)
            setTypeface(null, Typeface.BOLD)
            gravity = Gravity.CENTER
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
        }
        val torch = makeGlassPill("手电筒", dp) {
            toggleTorch()
        }
        torchBtn = torch
        topBar.addView(closeBtn)
        topBar.addView(titleView)
        topBar.addView(torch)
        root.addView(topBar)

        // 4. Bottom Action Dock (Status + Pick Gallery + Manual Paste)
        val bottomDock = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            setPadding(dp(20), dp(12), dp(20), dp(34))
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.BOTTOM,
            )
        }

        val status = TextView(this).apply {
            text = "将电脑或另一台弥音设备的配对二维码放入框内"
            setTextColor(Color.parseColor("#D8FFFFFF"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
            gravity = Gravity.CENTER
            setPadding(dp(12), dp(6), dp(12), dp(16))
        }
        statusText = status
        bottomDock.addView(status)

        val btnRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
        }
        val galleryBtn = makeGlassPill("相册选码", dp) {
            val pick = Intent(Intent.ACTION_GET_CONTENT).apply {
                type = "image/*"
                addCategory(Intent.CATEGORY_OPENABLE)
            }
            @Suppress("DEPRECATION")
            runCatching { startActivityForResult(pick, REQ_PICK_IMAGE) }.onFailure {
                Toast.makeText(this, "无法打开系统相册", Toast.LENGTH_SHORT).show()
            }
        }
        val spacer = View(this).apply {
            layoutParams = LinearLayout.LayoutParams(dp(12), dp(1))
        }
        val manualBtn = makeGlassPill("粘贴配对码", dp) {
            toggleManualPanel(true)
        }
        btnRow.addView(galleryBtn)
        btnRow.addView(spacer)
        btnRow.addView(manualBtn)
        bottomDock.addView(btnRow)
        root.addView(bottomDock)

        // 5. Collapsible Manual Paste Overlay Card (used on demand or camera-less emulators)
        val mPanel = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            visibility = View.GONE
            setPadding(dp(20), dp(20), dp(20), dp(20))
            background = GradientDrawable().apply {
                cornerRadius = dp(22).toFloat()
                setColor(Color.parseColor("#F0151822"))
                setStroke(dp(1), Color.parseColor("#33FFFFFF"))
            }
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.CENTER,
            ).apply {
                leftMargin = dp(22)
                rightMargin = dp(22)
            }
        }

        val mTitle = TextView(this).apply {
            text = "粘贴配对链接或二维码内容"
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 16f)
            setTypeface(null, Typeface.BOLD)
            setPadding(0, 0, 0, dp(10))
        }
        val input = EditText(this).apply {
            hint = "melune://connect?ip=192.168.x.x&port=43828&pin=xxxxxx"
            setHintTextColor(Color.parseColor("#78FFFFFF"))
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13.5f)
            minLines = 2
            setPadding(dp(12), dp(10), dp(12), dp(10))
            background = GradientDrawable().apply {
                cornerRadius = dp(12).toFloat()
                setColor(Color.parseColor("#24FFFFFF"))
            }
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ).apply { bottomMargin = dp(12) }
        }
        manualInput = input

        val mActions = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.END
        }
        val mPaste = makeGlassPill("粘贴剪贴板", dp) {
            val cm = getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
            val clip = cm?.primaryClip?.getItemAt(0)?.coerceToText(this)?.toString()?.trim().orEmpty()
            if (clip.isEmpty()) {
                Toast.makeText(this, "剪贴板为空", Toast.LENGTH_SHORT).show()
            } else {
                input.setText(clip)
                input.setSelection(clip.length)
            }
        }
        val mCancel = makeGlassPill("返回扫码", dp) {
            toggleManualPanel(false)
        }
        val mConfirm = TextView(this).apply {
            text = "确认配对"
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13.5f)
            setTypeface(null, Typeface.BOLD)
            setPadding(dp(16), dp(9), dp(16), dp(9))
            background = GradientDrawable().apply {
                cornerRadius = dp(999).toFloat()
                setColor(Color.parseColor("#3456BE"))
            }
            setOnClickListener {
                val txt = input.text?.toString()?.trim().orEmpty()
                if (txt.isEmpty()) {
                    Toast.makeText(this@QrScannerActivity, "请先粘贴配对链接", Toast.LENGTH_SHORT).show()
                } else {
                    deliverQrResult(txt)
                }
            }
        }
        mActions.addView(mCancel)
        mActions.addView(View(this).apply { layoutParams = LinearLayout.LayoutParams(dp(8), 1) })
        mActions.addView(mPaste)
        mActions.addView(View(this).apply { layoutParams = LinearLayout.LayoutParams(dp(8), 1) })
        mActions.addView(mConfirm)

        mPanel.addView(mTitle)
        mPanel.addView(input)
        mPanel.addView(mActions)
        manualPanel = mPanel
        root.addView(mPanel)

        ViewCompat.setOnApplyWindowInsetsListener(root) { _, insets ->
            val sysBars = insets.getInsets(WindowInsetsCompat.Type.statusBars() or WindowInsetsCompat.Type.displayCutout())
            val navBars = insets.getInsets(WindowInsetsCompat.Type.navigationBars())
            val safeTop = if (sysBars.top > 0) sysBars.top else dp(32)
            topBar.setPadding(dp(18), safeTop + dp(8), dp(18), dp(12))
            bottomDock.setPadding(dp(20), dp(12), dp(20), navBars.bottom + dp(28))
            insets
        }

        setContentView(root)

        tv.surfaceTextureListener = object : TextureView.SurfaceTextureListener {
            override fun onSurfaceTextureAvailable(surface: SurfaceTexture, width: Int, height: Int) {
                ensureCameraAndOpen()
            }

            override fun onSurfaceTextureSizeChanged(surface: SurfaceTexture, width: Int, height: Int) {
                configureTransform(width, height)
            }

            override fun onSurfaceTextureDestroyed(surface: SurfaceTexture): Boolean = true
            override fun onSurfaceTextureUpdated(surface: SurfaceTexture) {}
        }
    }

    private fun makeGlassPill(label: String, dp: (Int) -> Int, onClick: () -> Unit): TextView {
        return TextView(this).apply {
            text = label
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13.5f)
            setTypeface(null, Typeface.BOLD)
            setPadding(dp(16), dp(9), dp(16), dp(9))
            background = GradientDrawable().apply {
                cornerRadius = dp(999).toFloat()
                setColor(Color.parseColor("#661A1D28"))
                setStroke(dp(1), Color.parseColor("#38FFFFFF"))
            }
            setOnClickListener { onClick() }
        }
    }

    private fun toggleManualPanel(show: Boolean) {
        manualMode = show
        manualPanel?.visibility = if (show) View.VISIBLE else View.GONE
    }

    override fun onResume() {
        super.onResume()
        startBackgroundThread()
        val tv = textureView
        if (tv != null && tv.isAvailable) {
            ensureCameraAndOpen()
        }
    }

    override fun onPause() {
        closeCamera()
        stopBackgroundThread()
        super.onPause()
    }

    private fun startBackgroundThread() {
        if (cameraThread != null) return
        cameraThread = HandlerThread("MeluneQrCamera").also {
            it.start()
            cameraHandler = Handler(it.looper)
        }
    }

    private fun stopBackgroundThread() {
        cameraThread?.quitSafely()
        runCatching { cameraThread?.join(500) }
        cameraThread = null
        cameraHandler = null
    }

    private fun ensureCameraAndOpen() {
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.CAMERA), REQ_CAMERA_PERM)
            return
        }
        openBackCamera()
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_CAMERA_PERM) {
            if (grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED) {
                openBackCamera()
            } else {
                statusText?.text = "未授予相机权限，可使用相册选码或粘贴配对链接"
                toggleManualPanel(true)
            }
        }
    }

    @SuppressLint("MissingPermission")
    private fun openBackCamera() {
        if (cameraDevice != null) return
        val mgr = getSystemService(Context.CAMERA_SERVICE) as? CameraManager ?: run {
            fallbackToManual("当前设备未检测到摄像头，请使用相册选码或粘贴配对链接")
            return
        }
        try {
            var chosenId: String? = null
            for (id in mgr.cameraIdList) {
                val chars = mgr.getCameraCharacteristics(id)
                val facing = chars.get(CameraCharacteristics.LENS_FACING)
                if (facing == CameraCharacteristics.LENS_FACING_BACK) {
                    chosenId = id
                    break
                }
                if (chosenId == null) chosenId = id
            }
            if (chosenId == null) {
                fallbackToManual("当前设备无可用摄像头，请粘贴配对链接或从相册选码")
                return
            }
            val chars = mgr.getCameraCharacteristics(chosenId)
            val map = chars.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
            val sizes = map?.getOutputSizes(ImageFormat.YUV_420_888).orEmpty()
            previewSize = sizes.firstOrNull { it.width in 640..1280 && it.height in 480..960 }
                ?: sizes.firstOrNull()
                ?: Size(1280, 720)

            val reader = ImageReader.newInstance(previewSize.width, previewSize.height, ImageFormat.YUV_420_888, 2)
            reader.setOnImageAvailableListener({ r ->
                val img = runCatching { r.acquireLatestImage() }.getOrNull() ?: return@setOnImageAvailableListener
                try {
                    val now = System.currentTimeMillis()
                    if (!decodedOnce.get() && !manualMode && now - lastDecodeAttemptMs >= 140L) {
                        lastDecodeAttemptMs = now
                        decodeYuvImage(img)
                    }
                } finally {
                    img.close()
                }
            }, cameraHandler)
            imageReader = reader

            mgr.openCamera(
                chosenId,
                object : CameraDevice.StateCallback() {
                    override fun onOpened(camera: CameraDevice) {
                        cameraDevice = camera
                        createPreviewSession(camera, reader)
                    }

                    override fun onDisconnected(camera: CameraDevice) {
                        camera.close()
                        cameraDevice = null
                    }

                    override fun onError(camera: CameraDevice, error: Int) {
                        camera.close()
                        cameraDevice = null
                        fallbackToManual("摄像头初始化受限，可直接使用相册选码或粘贴配对链接")
                    }
                },
                cameraHandler,
            )
        } catch (_: Exception) {
            fallbackToManual("无法开启相机预览，可使用相册选码或粘贴配对链接")
        }
    }

    private fun createPreviewSession(camera: CameraDevice, reader: ImageReader) {
        val tv = textureView ?: return
        val st = tv.surfaceTexture ?: return
        st.setDefaultBufferSize(previewSize.width, previewSize.height)
        val previewSurface = Surface(st)
        mainHandler.post { configureTransform(tv.width, tv.height) }
        try {
            val builder = camera.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply {
                addTarget(previewSurface)
                addTarget(reader.surface)
                set(CaptureRequest.CONTROL_AF_MODE, CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_PICTURE)
                set(CaptureRequest.CONTROL_AE_MODE, CaptureRequest.CONTROL_AE_MODE_ON)
            }
            previewRequestBuilder = builder
            @Suppress("DEPRECATION")
            camera.createCaptureSession(
                listOf(previewSurface, reader.surface),
                object : CameraCaptureSession.StateCallback() {
                    override fun onConfigured(session: CameraCaptureSession) {
                        if (cameraDevice == null) return
                        captureSession = session
                        runCatching {
                            session.setRepeatingRequest(builder.build(), null, cameraHandler)
                        }
                    }

                    override fun onConfigureFailed(session: CameraCaptureSession) {
                        fallbackToManual("相机预览配置失败，请改用相册选码或粘贴配对链接")
                    }
                },
                cameraHandler,
            )
        } catch (_: Exception) {
            fallbackToManual("相机预览启动失败，请改用相册选码或粘贴配对链接")
        }
    }

    private fun configureTransform(viewWidth: Int, viewHeight: Int) {
        val tv = textureView ?: return
        if (viewWidth <= 0 || viewHeight <= 0) return
        val matrix = Matrix()
        val viewRect = RectF(0f, 0f, viewWidth.toFloat(), viewHeight.toFloat())
        val bufRect = RectF(0f, 0f, previewSize.height.toFloat(), previewSize.width.toFloat())
        val cx = viewRect.centerX()
        val cy = viewRect.centerY()
        bufRect.offset(cx - bufRect.centerX(), cy - bufRect.centerY())
        val scale = maxOf(
            viewHeight.toFloat() / previewSize.width.toFloat(),
            viewWidth.toFloat() / previewSize.height.toFloat(),
        )
        matrix.setRectToRect(viewRect, bufRect, Matrix.ScaleToFit.FILL)
        matrix.postScale(scale, scale, cx, cy)
        tv.setTransform(matrix)
    }

    private fun toggleTorch() {
        val session = captureSession ?: return
        val builder = previewRequestBuilder ?: return
        torchOn = !torchOn
        runCatching {
            builder.set(
                CaptureRequest.FLASH_MODE,
                if (torchOn) CaptureRequest.FLASH_MODE_TORCH else CaptureRequest.FLASH_MODE_OFF,
            )
            session.setRepeatingRequest(builder.build(), null, cameraHandler)
            torchBtn?.text = if (torchOn) "关闭手电" else "手电筒"
        }
    }

    private fun decodeYuvImage(img: android.media.Image) {
        val plane = img.planes.firstOrNull() ?: return
        val buffer = plane.buffer
        val w = img.width
        val h = img.height
        val rowStride = plane.rowStride
        val yBytes = ByteArray(w * h)
        if (rowStride == w) {
            buffer.get(yBytes, 0, w * h)
        } else {
            val rowBuf = ByteArray(rowStride)
            for (r in 0 until h) {
                val len = minOf(rowStride, buffer.remaining())
                if (len <= 0) break
                buffer.get(rowBuf, 0, len)
                System.arraycopy(rowBuf, 0, yBytes, r * w, minOf(w, len))
            }
        }
        val source = PlanarYUVLuminanceSource(yBytes, w, h, 0, 0, w, h, false)
        val bitmap = BinaryBitmap(HybridBinarizer(source))
        val text = runCatching { qrReader.decodeWithState(bitmap).text?.trim().orEmpty() }
            .also { qrReader.reset() }
            .getOrDefault("")
        if (text.isNotEmpty() && decodedOnce.compareAndSet(false, true)) {
            mainHandler.post { deliverQrResult(text) }
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_PICK_IMAGE && resultCode == Activity.RESULT_OK) {
            val uri: Uri = data?.data ?: return
            val decoded = decodeQrFromImageUri(uri)
            if (decoded.isNotEmpty()) {
                deliverQrResult(decoded)
            } else {
                Toast.makeText(this, "未在所选图片中识别到二维码", Toast.LENGTH_SHORT).show()
            }
        }
    }

    private fun decodeQrFromImageUri(uri: Uri): String {
        return runCatching {
            val opts = BitmapFactory.Options().apply { inPreferredConfig = Bitmap.Config.ARGB_8888 }
            val bmp = contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, opts) }
                ?: return ""
            val maxDim = 1200
            val scaled = if (bmp.width > maxDim || bmp.height > maxDim) {
                val ratio = minOf(maxDim.toFloat() / bmp.width, maxDim.toFloat() / bmp.height)
                Bitmap.createScaledBitmap(bmp, (bmp.width * ratio).toInt(), (bmp.height * ratio).toInt(), true)
            } else {
                bmp
            }
            val w = scaled.width
            val h = scaled.height
            val pixels = IntArray(w * h)
            scaled.getPixels(pixels, 0, w, 0, 0, w, h)
            if (scaled !== bmp) scaled.recycle()
            bmp.recycle()
            val src = RGBLuminanceSource(w, h, pixels)
            val res = qrReader.decodeWithState(BinaryBitmap(HybridBinarizer(src)))
            qrReader.reset()
            res.text?.trim().orEmpty()
        }.getOrDefault("")
    }

    private fun deliverQrResult(text: String) {
        window?.decorView?.performHapticFeedback(HapticFeedbackConstants.LONG_PRESS)
        val out = Intent().putExtra(EXTRA_QR_TEXT, text)
        setResult(Activity.RESULT_OK, out)
        finish()
    }

    private fun fallbackToManual(reason: String) {
        mainHandler.post {
            statusText?.text = reason
            toggleManualPanel(true)
        }
    }

    private fun closeCamera() {
        runCatching { captureSession?.close() }
        captureSession = null
        runCatching { cameraDevice?.close() }
        cameraDevice = null
        runCatching { imageReader?.close() }
        imageReader = null
    }

    private class _ScanReticleView(context: Context) : View(context) {
        private val scrimPaint = Paint().apply { color = Color.parseColor("#78000000") }
        private val cornerPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.parseColor("#FF6B96FF")
            style = Paint.Style.STROKE
            strokeWidth = 9f
            strokeCap = Paint.Cap.ROUND
        }
        private val borderPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.parseColor("#38FFFFFF")
            style = Paint.Style.STROKE
            strokeWidth = 2f
        }

        override fun onDraw(canvas: Canvas) {
            super.onDraw(canvas)
            val boxSize = minOf(width, height) * 0.64f
            val left = (width - boxSize) / 2f
            val top = (height - boxSize) / 2f - height * 0.04f
            val right = left + boxSize
            val bottom = top + boxSize

            // Dark translucent outer scrim around scan box
            canvas.drawRect(0f, 0f, width.toFloat(), top, scrimPaint)
            canvas.drawRect(0f, bottom, width.toFloat(), height.toFloat(), scrimPaint)
            canvas.drawRect(0f, top, left, bottom, scrimPaint)
            canvas.drawRect(right, top, width.toFloat(), bottom, scrimPaint)

            // Crisp scan frame + 4 glowing sapphire corners
            val r = 28f
            canvas.drawRoundRect(RectF(left, top, right, bottom), r, r, borderPaint)
            val cLen = boxSize * 0.14f
            // Top-left
            canvas.drawLine(left, top + cLen, left, top + r / 2, cornerPaint)
            canvas.drawLine(left + r / 2, top, left + cLen, top, cornerPaint)
            // Top-right
            canvas.drawLine(right - cLen, top, right - r / 2, top, cornerPaint)
            canvas.drawLine(right, top + r / 2, right, top + cLen, cornerPaint)
            // Bottom-left
            canvas.drawLine(left, bottom - cLen, left, bottom - r / 2, cornerPaint)
            canvas.drawLine(left + r / 2, bottom, left + cLen, bottom, cornerPaint)
            // Bottom-right
            canvas.drawLine(right - cLen, bottom, right - r / 2, bottom, cornerPaint)
            canvas.drawLine(right, bottom - r / 2, right, bottom - cLen, cornerPaint)
        }
    }

    companion object {
        const val EXTRA_QR_TEXT = "qr_text"
        private const val REQ_CAMERA_PERM = 50201
        private const val REQ_PICK_IMAGE = 50202
    }
}
