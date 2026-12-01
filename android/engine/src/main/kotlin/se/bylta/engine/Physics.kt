package se.bylta.engine

import kotlin.math.atan
import kotlin.math.exp
import kotlin.math.ln
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sqrt

object Physics {
    /** Wet-bulb temperature, Stull (2011). Valid for RH 5–99 % and T −20…50 °C; inputs are clamped to that range. */
    fun wetBulbStull(temperature: Double, relativeHumidity: Double): Double {
        val t = temperature
        val rh = min(max(relativeHumidity, 5.0), 99.0)
        return t * atan(0.151977 * sqrt(rh + 8.313659)) +
            atan(t + rh) - atan(rh - 1.676331) +
            0.00391838 * rh.pow(1.5) * atan(0.023101 * rh) -
            4.686035
    }

    /** Wind chill (JAG/TI). Wind in m/s. Returns the air temperature outside the formula's validity. */
    fun windChill(temperature: Double, windSpeed: Double): Double {
        val t = temperature
        val v = windSpeed * 3.6
        if (!(t <= 10 && v >= 4.8)) return t
        val v16 = v.pow(0.16)
        return min(t, 13.12 + 0.6215 * t - 11.37 * v16 + 0.3965 * t * v16)
    }

    fun logistic(x: Double): Double = 1 / (1 + exp(-x))

    fun logit(p: Double): Double {
        val q = min(max(p, 1e-4), 1 - 1e-4)
        return ln(q / (1 - q))
    }

    /** Standard normal CDF. */
    fun normalCDF(x: Double): Double = 0.5 * erfc(-x / sqrt(2.0))
}
