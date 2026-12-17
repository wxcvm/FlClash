package com.follow.clash.concord

import com.google.gson.JsonElement
import com.google.gson.JsonObject
import java.io.File
import java.math.BigInteger

data class ConcordProfileReady(val sequence: BigInteger, val mode: String, val informationalWarnings: Int)

/** A stage only. Never exposes messages containing profile data or local paths. */
internal class ConcordProfileRejected(val stage: String) : Exception("Concord profile rejected: $stage")

/**
 * Prepares the already-rendered private config.yaml on a fresh, isolated Concord process.
 * This gate accepts only a coherent RPC result. It never establishes the VPN, starts
 * listeners, adopts a TUN descriptor or proves that routed traffic works.
 */
internal class ConcordProfileGate(private val client: CoreClient) {
    fun prepare(home: File, profile: File, sdkInt: Int): ConcordProfileReady {
        var phase = "input"
        try {
            val root = home.canonicalFile
            val staged = profile.canonicalFile
            require(root.isDirectory && staged.isFile && staged == File(root, "config.yaml"))
            require(staged.length() > 0 && sdkInt >= 24)

            phase = "init"
            requireObject("core.init", mapOf("home" to root.path, "sdkInt" to sdkInt))
            phase = "validate"
            val validated = requireObject(
                "config.validate",
                mapOf("profile" to mapOf("path" to staged.path)),
            )
            require(validated.getAsJsonArray("issues")?.isEmpty == true)

            // With no explicit profile or overlay, the core applies the entire private
            // config.yaml just validated, rather than using its profile merge subset.
            phase = "apply"
            val applied = requireObject(
                "config.apply",
                mapOf("options" to mapOf("skipCertVerify" to false, "mitmCapture" to false)),
            )
            val warnings = requireNotNull(applied.getAsJsonArray("warnings"))
            require(warnings.all(::isInformationalWarning))

            phase = "configuration"
            val general = requireObject("config.general", emptyMap())
            val fellBack = general.get("fellBack")
            require(fellBack == null || (fellBack.isJsonPrimitive &&
                fellBack.asJsonPrimitive.isBoolean && !fellBack.asBoolean))
            val rawSequence = requireNotNull(general.get("seq"))
            require(rawSequence.isJsonPrimitive && rawSequence.asJsonPrimitive.isNumber)
            val sequence = requireNotNull(rawSequence.asString.toBigIntegerOrNull())
            require(sequence.signum() >= 0 && sequence.bitLength() <= 64)
            val mode = requireNotNull(general.get("mode").string())
            require(mode in setOf("rule", "global", "direct"))
            return ConcordProfileReady(sequence, mode, warnings.size())
        } catch (_: Exception) {
            try {
                client.close()
            } catch (_: Exception) {
                throw ConcordProfileRejected("cleanup")
            }
            throw ConcordProfileRejected(phase)
        }
    }

    private fun isInformationalWarning(element: JsonElement): Boolean {
        val report = element as? JsonObject ?: return false
        if (report.get("level").string() != "info" ||
            report.get("path").string() == null ||
            report.get("message").string().isNullOrBlank()) return false
        for (field in listOf("code", "key")) {
            if (report.has(field) && report.get(field).string() == null) return false
        }
        if (report.has("subject")) {
            val subject = report.get("subject") as? JsonObject ?: return false
            if (subject.get("kind").string() !in setOf("node", "listener") ||
                subject.get("name").string().isNullOrBlank()) return false
        }
        return true
    }

    private fun JsonElement?.string(): String? =
        if (this != null && isJsonPrimitive && asJsonPrimitive.isString) asString else null

    private fun requireObject(method: String, params: Map<String, Any>): JsonObject =
        checkNotNull(client.call(method, params) as? JsonObject)
}
