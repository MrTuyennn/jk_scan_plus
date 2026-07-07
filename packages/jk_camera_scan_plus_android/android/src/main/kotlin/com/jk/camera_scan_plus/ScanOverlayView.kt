package com.jk.camera_scan_plus

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.ArgbEvaluator
import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Shader
import android.view.View
import android.view.animation.DecelerateInterpolator
import android.view.animation.LinearInterpolator
import kotlin.math.min

/**
 * Purely cosmetic scan overlay drawn on top of the camera preview.
 *
 * The white guide square sits at the center by default with a scan-line
 * sliding inside it, auto-starting as soon as this view has a size (i.e. as
 * soon as the camera preview attaches, no explicit trigger needed). There is
 * no separate "detection box": when a barcode is found, this *same* square
 * animates from its current rect to the barcode's real location (turning
 * green), then animates back to the default center rect (turning white
 * again) once done, resuming the scan-line. None of this ever gates the
 * `onScanResult` Pigeon call -- a slow/failed animation must never delay
 * delivering a real detection.
 */
class ScanOverlayView(context: Context) : View(context) {

    companion object {
        private const val FRAME_SIZE_RATIO = 0.7f
        private const val SCAN_LINE_DURATION_MS = 1800L
        private const val FOCUS_MOVE_DURATION_MS = 150L
        private const val FOCUS_RETURN_DURATION_MS = 400L
    }

    private val density = resources.displayMetrics.density

    private val dimPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = 0x99000000.toInt()
        style = Paint.Style.FILL
    }

    private val framePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = 3f * density
        color = Color.WHITE
    }

    private val scanLinePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = 3f * density
        strokeCap = Paint.Cap.ROUND
    }

    private var defaultFrameRect = RectF()
    private var currentFrameRect = RectF()
    private var frameCornerRadius = 0f
    private var dimPath = Path()

    private var scanLineAnimator: ValueAnimator? = null
    private var scanLineFraction = 0f
    private var scanLineVisible = false

    /** The in-flight grow-to-target or return-to-center animation, if any. */
    private var focusAnimator: ValueAnimator? = null

    /**
     * Bumped on every [showFocusBox] call. `ValueAnimator.cancel()` invokes
     * `onAnimationEnd` *synchronously* for a running animator, so canceling
     * the previous transition's animator to start a new one would otherwise
     * still run its stale end-of-animation logic (e.g. [startReturnAnimation]
     * or resetting to the default rect) after the new transition has already
     * begun. Each animator's callback captures the generation current when
     * *it* was created and no-ops if a newer transition has since started.
     */
    private var transitionGeneration = 0

    init {
        setWillNotDraw(false)
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        if (w <= 0 || h <= 0) return

        val side = min(w, h) * FRAME_SIZE_RATIO
        val centerX = w / 2f
        val centerY = h / 2f
        defaultFrameRect = RectF(
            centerX - side / 2f,
            centerY - side / 2f,
            centerX + side / 2f,
            centerY + side / 2f,
        )
        frameCornerRadius = 16f * density

        if (focusAnimator == null) {
            // Not mid-transition: keep the guide pinned to the (possibly
            // just-recomputed) center rect.
            currentFrameRect = RectF(defaultFrameRect)
        }
        recomputeDimPath(currentFrameRect, w, h)

        scanLinePaint.shader = LinearGradient(
            defaultFrameRect.left,
            0f,
            defaultFrameRect.right,
            0f,
            intArrayOf(Color.TRANSPARENT, Color.GREEN, Color.TRANSPARENT),
            floatArrayOf(0f, 0.5f, 1f),
            Shader.TileMode.CLAMP,
        )

        startIdleAnimationIfNeeded()
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        startIdleAnimationIfNeeded()
    }

    override fun onDetachedFromWindow() {
        super.onDetachedFromWindow()
        scanLineAnimator?.cancel()
        scanLineAnimator = null
        focusAnimator?.cancel()
        focusAnimator = null
    }

    private fun recomputeDimPath(hole: RectF, w: Int = width, h: Int = height) {
        val radius = cornerRadiusFor(hole)
        dimPath = Path().apply {
            addRect(0f, 0f, w.toFloat(), h.toFloat(), Path.Direction.CW)
            val holePath = Path().apply { addRoundRect(hole, radius, radius, Path.Direction.CW) }
            op(holePath, Path.Op.DIFFERENCE)
        }
    }

    private fun cornerRadiusFor(rect: RectF): Float {
        return min(frameCornerRadius, min(rect.width(), rect.height()) / 2f)
    }

    private fun startIdleAnimationIfNeeded() {
        if (scanLineAnimator != null || defaultFrameRect.isEmpty) return
        scanLineVisible = focusAnimator == null
        scanLineAnimator = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = SCAN_LINE_DURATION_MS
            interpolator = LinearInterpolator()
            repeatMode = ValueAnimator.REVERSE
            repeatCount = ValueAnimator.INFINITE
            addUpdateListener { animator ->
                scanLineFraction = animator.animatedValue as Float
                invalidate()
            }
            start()
        }
    }

    private fun pauseIdleAnimation() {
        scanLineVisible = false
        invalidate()
    }

    private fun resumeIdleAnimation() {
        scanLineVisible = true
        invalidate()
    }

    private fun lerp(a: Float, b: Float, t: Float): Float = a + (b - a) * t

    private fun lerpRect(a: RectF, b: RectF, t: Float): RectF = RectF(
        lerp(a.left, b.left, t),
        lerp(a.top, b.top, t),
        lerp(a.right, b.right, t),
        lerp(a.bottom, b.bottom, t),
    )

    /** Animates the guide square to [rect] (in this view's own coordinate space), then back. */
    fun showFocusBox(rect: RectF) {
        transitionGeneration++
        val generation = transitionGeneration

        // Cancel synchronously invokes the previous animator's onAnimationEnd,
        // but that callback's captured `generation` no longer matches the one
        // just bumped above, so it will no-op instead of corrupting state.
        focusAnimator?.cancel()
        pauseIdleAnimation()

        val startRect = RectF(currentFrameRect)
        val startColor = framePaint.color

        focusAnimator = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = FOCUS_MOVE_DURATION_MS
            interpolator = DecelerateInterpolator()
            addUpdateListener { animator ->
                val t = animator.animatedValue as Float
                currentFrameRect = lerpRect(startRect, rect, t)
                framePaint.color = ArgbEvaluator().evaluate(t, startColor, Color.GREEN) as Int
                recomputeDimPath(currentFrameRect)
                invalidate()
            }
            doOnEndCompat {
                if (transitionGeneration == generation) {
                    startReturnAnimation(generation)
                }
            }
            start()
        }
    }

    private fun startReturnAnimation(generation: Int) {
        val startRect = RectF(currentFrameRect)

        focusAnimator = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = FOCUS_RETURN_DURATION_MS
            interpolator = DecelerateInterpolator()
            addUpdateListener { animator ->
                val t = animator.animatedValue as Float
                currentFrameRect = lerpRect(startRect, defaultFrameRect, t)
                framePaint.color = ArgbEvaluator().evaluate(t, Color.GREEN, Color.WHITE) as Int
                recomputeDimPath(currentFrameRect)
                invalidate()
            }
            doOnEndCompat {
                if (transitionGeneration == generation) {
                    focusAnimator = null
                    currentFrameRect = RectF(defaultFrameRect)
                    framePaint.color = Color.WHITE
                    recomputeDimPath(defaultFrameRect)
                    resumeIdleAnimation()
                    invalidate()
                }
            }
            start()
        }
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        if (currentFrameRect.isEmpty) return

        canvas.drawPath(dimPath, dimPaint)
        val radius = cornerRadiusFor(currentFrameRect)
        canvas.drawRoundRect(currentFrameRect, radius, radius, framePaint)

        if (scanLineVisible && !defaultFrameRect.isEmpty) {
            val y = defaultFrameRect.top + defaultFrameRect.height() * scanLineFraction
            canvas.save()
            canvas.clipRect(defaultFrameRect)
            canvas.drawLine(defaultFrameRect.left, y, defaultFrameRect.right, y, scanLinePaint)
            canvas.restore()
        }
    }

    private fun ValueAnimator.doOnEndCompat(action: () -> Unit) {
        addListener(object : AnimatorListenerAdapter() {
            override fun onAnimationEnd(animation: Animator) {
                action()
            }
        })
    }
}
