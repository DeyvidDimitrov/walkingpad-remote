package dev.chudo.walkingpad.miio

import java.util.Locale
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonPrimitive

/** A belt speed the treadmill accepts: 0.5 ... 6.0 km/h in 0.5 steps. Nothing else can be built. */
class WalkingPadSpeed private constructor(val halfSteps: Int) : Comparable<WalkingPadSpeed> {
    val kmh: Double get() = halfSteps / 2.0

    fun stepped(by: Int, within: ClosedRange<WalkingPadSpeed>): WalkingPadSpeed? =
        of(halfSteps + by)?.takeIf { it in within }

    override fun compareTo(other: WalkingPadSpeed) = halfSteps.compareTo(other.halfSteps)
    override fun equals(other: Any?) = other is WalkingPadSpeed && other.halfSteps == halfSteps
    override fun hashCode() = halfSteps
    override fun toString() = String.format(Locale.ROOT, "%.1f km/h", kmh)

    companion object {
        val MIN = WalkingPadSpeed(1)
        val MAX = WalkingPadSpeed(12)

        fun of(halfSteps: Int): WalkingPadSpeed? = if (halfSteps in 1..12) WalkingPadSpeed(halfSteps) else null

        /** Exact 0.5 multiples only: 1.25, 0, 6.5, NaN are refused. */
        fun ofKmh(kmh: Double): WalkingPadSpeed? {
            if (!kmh.isFinite()) return null
            val h = kmh * 2
            if (h != Math.floor(h)) return null
            return of(h.toInt())
        }
    }
}

enum class ReadableProperty(val wire: String) {
    Power("power"), Mode("mode"), StartSpeed("start_speed"), Sensitivity("sensitivity"), State("state")
}

/**
 * The complete list of requests this app can send, all verified on a ksmb.walkingpad.v1
 * (HARDWARE_COMPATIBILITY.md section 7). There is no way to send an arbitrary method.
 */
sealed class MiioRequest(val method: String, val paramsJson: String, val isMotorCommand: Boolean) {
    data object Info : MiioRequest("miIO.info", "[]", false)
    data object StatusAll : MiioRequest("get_prop", "[\"all\"]", false)
    data class Property(val property: ReadableProperty) : MiioRequest("get_prop", "[\"${property.wire}\"]", false)
    data object PowerOn : MiioRequest("set_power", "[\"on\"]", true)
    data object ManualMode : MiioRequest("set_mode", "[1]", true)
    data object Run : MiioRequest("set_state", "[\"run\"]", true)
    data object Stop : MiioRequest("set_state", "[\"stop\"]", true)
    data class Speed(val speed: WalkingPadSpeed) :
        MiioRequest("set_speed", "[${String.format(Locale.ROOT, "%.1f", speed.kmh)}]", true)

    /** Compact JSON plus the NUL terminator the firmware expects. */
    fun payload(id: Int): ByteArray =
        "{\"id\":$id,\"method\":\"$method\",\"params\":$paramsJson}".encodeToByteArray() + byteArrayOf(0)
}

/** `get_prop ["all"]` -> `["mode:1","time:12","sp:2.0","dist:10","cal:740","step:29"]`. */
data class WalkingPadStatus(
    /** 0 auto, 1 manual, 2 off. */
    val mode: Int?,
    val speedKmh: Double?,
    val elapsedSeconds: Int?,
    /** Metres, in 10 m steps. */
    val distanceMeters: Int?,
    /** Small calories: `kcal` divides by 1000. */
    val calories: Int?,
    val steps: Int?,
) {
    val kcal: Double? get() = calories?.let { it / 1000.0 }

    companion object {
        fun fromAllResult(result: JsonElement?): WalkingPadStatus? {
            val items = result as? JsonArray ?: return null
            val fields = HashMap<String, String>()
            for (item in items) {
                val s = (item as? JsonPrimitive)?.takeIf { it.isString }?.content ?: continue
                val i = s.indexOf(':')
                if (i > 0 && i < s.length - 1) fields[s.substring(0, i)] = s.substring(i + 1)
            }
            if (fields.isEmpty()) return null
            return WalkingPadStatus(
                mode = fields["mode"]?.toIntOrNull(),
                speedKmh = fields["sp"]?.toDoubleOrNull(),
                elapsedSeconds = fields["time"]?.toIntOrNull(),
                distanceMeters = fields["dist"]?.toIntOrNull(),
                calories = fields["cal"]?.toIntOrNull(),
                steps = fields["step"]?.toIntOrNull(),
            )
        }
    }
}
