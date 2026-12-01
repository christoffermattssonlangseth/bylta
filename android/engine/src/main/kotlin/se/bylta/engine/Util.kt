package se.bylta.engine

import kotlinx.serialization.KSerializer
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import java.math.BigDecimal
import java.math.RoundingMode
import java.time.Instant
import java.time.ZoneId
import java.util.UUID
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.sqrt
import kotlin.math.truncate

/** ISO-8601 instants (nanosecond precision round-trips). */
object InstantSerializer : KSerializer<Instant> {
    override val descriptor = PrimitiveSerialDescriptor("se.bylta.Instant", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: Instant) = encoder.encodeString(value.toString())
    override fun deserialize(decoder: Decoder): Instant = Instant.parse(decoder.decodeString())
}

object UUIDSerializer : KSerializer<UUID> {
    override val descriptor = PrimitiveSerialDescriptor("se.bylta.UUID", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: UUID) = encoder.encodeString(value.toString())
    override fun deserialize(decoder: Decoder): UUID = UUID.fromString(decoder.decodeString())
}

object ZoneIdSerializer : KSerializer<ZoneId> {
    override val descriptor = PrimitiveSerialDescriptor("se.bylta.ZoneId", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: ZoneId) = encoder.encodeString(value.id)
    override fun deserialize(decoder: Decoder): ZoneId = ZoneId.of(decoder.decodeString())
}

/** Swift's `rounded()`: to nearest, ties away from zero (kotlin.math.round is half-even). */
fun Double.swiftRounded(): Double {
    if (isNaN() || isInfinite()) return this
    val t = truncate(this)
    return if (abs(this - t) >= 0.5) t + (if (this > 0) 1.0 else -1.0) else t
}

/** C's printf("%.<digits>f"): the exact binary value rounded half-even, locale-independent. */
fun cFormat(x: Double, digits: Int): String {
    if (x.isNaN()) return "nan"
    val s = BigDecimal(x).setScale(digits, RoundingMode.HALF_EVEN).toPlainString()
    // C keeps the sign of values that round to zero ("-0.0"); BigDecimal drops it.
    return if ((x < 0 || (x == 0.0 && 1.0 / x < 0)) && !s.startsWith("-")) "-$s" else s
}

internal fun sq(x: Double) = x * x

/** Swift `Array.min(by:)`: the first minimal element. */
internal inline fun <T> List<T>.firstMinBy(less: (T, T) -> Boolean): T? {
    if (isEmpty()) return null
    var r = this[0]
    for (i in 1 until size) if (less(this[i], r)) r = this[i]
    return r
}

/** Swift `Array.max(by:)`: the first maximal element. */
internal inline fun <T> List<T>.firstMaxBy(less: (T, T) -> Boolean): T? {
    if (isEmpty()) return null
    var r = this[0]
    for (i in 1 until size) if (less(r, this[i])) r = this[i]
    return r
}

/** Reference erfc (series below 2.5, continued fraction above): slow, used to cross-check `erfc` in tests. */
internal fun erfcReference(x: Double): Double {
    if (x.isNaN()) return x
    if (x == 0.0) return 1.0
    if (x < 0) return 2.0 - erfcReference(-x)
    if (x < 2.5) {
        // erf(x) = 2/√π · e^{−x²} · Σ x^{2n+1} 2ⁿ / (1·3·…·(2n+1)), all terms positive.
        var term = x
        var sum = x
        var n = 0
        val x2 = x * x
        while (true) {
            n++
            term *= 2 * x2 / (2 * n + 1)
            sum += term
            if (term <= sum * 1e-17 || n > 400) break
        }
        return 1.0 - 2.0 / sqrt(Math.PI) * exp(-x2) * sum
    }
    if (x > 27) return 0.0
    // erfc(x) = e^{−x²}/√π · 1/(x + (1/2)/(x + 1/(x + (3/2)/(x + 2/(x + …))))), modified Lentz.
    val tiny = 1e-300
    var f = x
    var c = x
    var d = 0.0
    var k = 1
    while (k < 500) {
        val a = k / 2.0
        d = x + a * d
        if (abs(d) < tiny) d = tiny
        c = x + a / c
        if (abs(c) < tiny) c = tiny
        d = 1 / d
        val delta = c * d
        f *= delta
        if (abs(delta - 1) < 1e-16) break
        k++
    }
    return exp(-x * x) / sqrt(Math.PI) / f
}

/** Complementary error function: fdlibm's s_erf.c (the algorithm behind most libm erfc), < 1 ulp. */
fun erfc(x: Double): Double {
    if (x.isNaN()) return x
    if (x.isInfinite()) return if (x > 0) 0.0 else 2.0
    val ax = abs(x)
    if (ax < 0.84375) {
        if (ax < 1.3877787807814457e-17) return 1.0 - x
        val z = x * x
        val r = pp0 + z * (pp1 + z * (pp2 + z * (pp3 + z * pp4)))
        val s = 1.0 + z * (qq1 + z * (qq2 + z * (qq3 + z * (qq4 + z * qq5))))
        val y = r / s
        return if (x < 0.25) 1.0 - (x + x * y) else 0.5 - (x * y + (x - 0.5))
    }
    if (ax < 1.25) {
        val s = ax - 1.0
        val p = pa0 + s * (pa1 + s * (pa2 + s * (pa3 + s * (pa4 + s * (pa5 + s * pa6)))))
        val q = 1.0 + s * (qa1 + s * (qa2 + s * (qa3 + s * (qa4 + s * (qa5 + s * qa6)))))
        return if (x >= 0) (1.0 - erx) - p / q else 1.0 + (erx + p / q)
    }
    if (ax < 28.0) {
        val s = 1.0 / (ax * ax)
        val r: Double
        val ss: Double
        if (ax < 1 / 0.35) {
            r = ra0 + s * (ra1 + s * (ra2 + s * (ra3 + s * (ra4 + s * (ra5 + s * (ra6 + s * ra7))))))
            ss = 1.0 + s * (sa1 + s * (sa2 + s * (sa3 + s * (sa4 + s * (sa5 + s * (sa6 + s * (sa7 + s * sa8)))))))
        } else {
            if (x < 0 && ax >= 6.0) return 2.0
            r = rb0 + s * (rb1 + s * (rb2 + s * (rb3 + s * (rb4 + s * (rb5 + s * rb6)))))
            ss = 1.0 + s * (sb1 + s * (sb2 + s * (sb3 + s * (sb4 + s * (sb5 + s * (sb6 + s * sb7))))))
        }
        val z = java.lang.Double.longBitsToDouble(java.lang.Double.doubleToRawLongBits(ax) and -0x100000000L)
        val rr = exp(-z * z - 0.5625) * exp((z - ax) * (z + ax) + r / ss)
        return if (x > 0) rr / ax else 2.0 - rr / ax
    }
    return if (x > 0) 0.0 else 2.0
}

private const val erx = 8.45062911510467529297e-01
private const val pp0 = 1.28379167095512558561e-01
private const val pp1 = -3.25042107247001499370e-01
private const val pp2 = -2.84817495755985104766e-02
private const val pp3 = -5.77027029648944159157e-03
private const val pp4 = -2.37630166566501626084e-05
private const val qq1 = 3.97917223959155352819e-01
private const val qq2 = 6.50222499887672944485e-02
private const val qq3 = 5.08130628187576562776e-03
private const val qq4 = 1.32494738004321644526e-04
private const val qq5 = -3.96022827877536812320e-06
private const val pa0 = -2.36211856075265944077e-03
private const val pa1 = 4.14856118683748331666e-01
private const val pa2 = -3.72207876035701323847e-01
private const val pa3 = 3.18346619901161753674e-01
private const val pa4 = -1.10894694282396677476e-01
private const val pa5 = 3.54783043256182359371e-02
private const val pa6 = -2.16637559486879084300e-03
private const val qa1 = 1.06420880400844228286e-01
private const val qa2 = 5.40397917702171048937e-01
private const val qa3 = 7.18286544141962662868e-02
private const val qa4 = 1.26171219808761642112e-01
private const val qa5 = 1.36370839120290507362e-02
private const val qa6 = 1.19844998467991074170e-02
private const val ra0 = -9.86494403484714822705e-03
private const val ra1 = -6.93858572707181764372e-01
private const val ra2 = -1.05586262253232909814e+01
private const val ra3 = -6.23753324503260060396e+01
private const val ra4 = -1.62396669462573470355e+02
private const val ra5 = -1.84605092906711035994e+02
private const val ra6 = -8.12874355063065934246e+01
private const val ra7 = -9.81432934416914548592e+00
private const val sa1 = 1.96512716674392571292e+01
private const val sa2 = 1.37657754143519042600e+02
private const val sa3 = 4.34565877475229228821e+02
private const val sa4 = 6.45387271733267880336e+02
private const val sa5 = 4.29008140027567833386e+02
private const val sa6 = 1.08635005541779435134e+02
private const val sa7 = 6.57024977031928170135e+00
private const val sa8 = -6.04244152148580987438e-02
private const val rb0 = -9.86494292470009928597e-03
private const val rb1 = -7.99283237680523006574e-01
private const val rb2 = -1.77579549177547519889e+01
private const val rb3 = -1.60636384855821916062e+02
private const val rb4 = -6.37566443368389627722e+02
private const val rb5 = -1.02509513161107724954e+03
private const val rb6 = -4.83519191608651397019e+02
private const val sb1 = 3.03380607434824582924e+01
private const val sb2 = 3.25792512996573918826e+02
private const val sb3 = 1.53672958608443695994e+03
private const val sb4 = 3.19985821950859553908e+03
private const val sb5 = 2.55305040643316442583e+03
private const val sb6 = 4.74528541206955367215e+02
private const val sb7 = -2.24409524465858183362e+01
