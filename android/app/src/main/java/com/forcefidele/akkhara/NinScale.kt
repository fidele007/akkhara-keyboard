package com.forcefidele.akkhara

import android.util.DisplayMetrics

/**
 * Nintype's touch units (NintypeDecoder density and uiScale): its "Roen pixels" are 640 across a 1.963-inch
 * phone width (326 per inch, iPhone retina points x 2), and its UI scale is 2, multiplying its touch thresholds.
 */
object NinScale {
    fun of(metrics: DisplayMetrics): Pair<Double, Double> = (326.0 / metrics.xdpi.coerceAtLeast(1f)) to 2.0
}
