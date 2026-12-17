package com.follow.clash.concord

import com.google.gson.JsonObject
import com.google.gson.JsonParser
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class ConcordProfileGateTest {
    @get:Rule
    val folder = TemporaryFolder()

    private val hello = """"result":{"protocol":1,"server":{"implementation":"concord"},"limits":{"maxMessage":65536},"methods":["core.init","config.validate","config.apply","config.general"],"engine":{"state":"created"}}"""

    private class Wire(private val answer: (String) -> String) : FrameTransport {
        val calls = mutableListOf<JsonObject>()
        var closes = 0
        private lateinit var receiver: FrameReceiver

        override fun open(receiver: FrameReceiver): Long {
            this.receiver = receiver
            return 1
        }

        override fun send(session: Long, frame: ByteArray): Boolean {
            val request = JsonParser.parseString(frame.decodeToString()).asJsonObject
            val method = request.get("method").asString
            calls.add(request)
            receiver.onFrame("""{"jsonrpc":"2.0","id":${request.get("id")},${answer(method)}}""".encodeToByteArray())
            return true
        }

        override fun close(session: Long) { closes += 1 }

        fun methods() = calls.map { it.get("method").asString }
    }

    @Test
    fun acceptedProfileValidatesFullWorkingFileAndDoesNotStartTraffic() {
        val wire = Wire { method ->
            when (method) {
                "core.hello" -> hello
                "config.validate" -> """"result":{"issues":[]}"""
                "config.apply" -> """"result":{"warnings":[{"level":"info","path":"proxy/private","message":"test secret"}]}"""
                "config.general" -> """"result":{"seq":3,"mode":"rule"}"""
                else -> """"result":{}"""
            }
        }
        val file = folder.newFile("config.yaml").apply { writeText("mode: rule") }
        val accepted = ConcordProfileGate(CoreClient(wire)).prepare(folder.root, file, 35)
        assertEquals(listOf("core.hello", "core.init", "config.validate", "config.apply", "config.general"), wire.methods())
        val params = wire.calls[2].getAsJsonObject("params")
        assertEquals(file.canonicalPath, params.getAsJsonObject("profile").get("path").asString)
        val applied = wire.calls[3].getAsJsonObject("params")
        assertNull(applied.get("profile"))
        assertNull(applied.get("overlay"))
        assertEquals(false, applied.getAsJsonObject("options").get("skipCertVerify").asBoolean)
        assertEquals(1, accepted.informationalWarnings)
        assertEquals("rule", accepted.mode)
        assertEquals(3.toBigInteger(), accepted.sequence)
        assertEquals(false, accepted.toString().contains("test secret"))
    }

    @Test
    fun validationIssueClosesAndNeverApplies() {
        val wire = Wire { method ->
            when (method) {
                "core.hello" -> hello
                "config.validate" -> """"result":{"issues":[{"message":"configuration invalid"}]}"""
                else -> """"result":{}"""
            }
        }
        val file = folder.newFile("config.yaml").apply { writeText("bad fixture") }
        val error = assertThrows(ConcordProfileRejected::class.java) {
            ConcordProfileGate(CoreClient(wire)).prepare(folder.root, file, 35)
        }
        assertEquals("validate", error.stage)
        assertNull(error.cause)
        assertEquals(false, error.toString().contains("configuration invalid"))
        assertEquals(listOf("core.hello", "core.init", "config.validate"), wire.methods())
        assertEquals(1, wire.closes)
    }

    @Test
    fun rejectedApplyCannotSucceedEvenIfCoreReportedInternalFallback() {
        val wire = Wire { method ->
            when (method) {
                "core.hello" -> hello
                "config.validate" -> """"result":{"issues":[]}"""
                "config.apply" -> """"error":{"code":-32000,"message":"rejected","data":{"kind":"config_rejected","fellBack":true}}"""
                else -> """"result":{}"""
            }
        }
        val file = folder.newFile("config.yaml").apply { writeText("mode: rule") }
        val error = assertThrows(ConcordProfileRejected::class.java) {
            ConcordProfileGate(CoreClient(wire)).prepare(folder.root, file, 35)
        }
        assertEquals("apply", error.stage)
        assertNull(error.cause)
        assertEquals(listOf("core.hello", "core.init", "config.validate", "config.apply"), wire.methods())
        assertEquals(1, wire.closes)
    }

    @Test
    fun handshakeOfAnotherBackendIsRejectedBeforeInit() {
        val wire = Wire { hello.replace("concord", "mihomo") }
        val file = folder.newFile("config.yaml").apply { writeText("mode: rule") }
        assertThrows(ConcordProfileRejected::class.java) {
            ConcordProfileGate(CoreClient(wire)).prepare(folder.root, file, 35)
        }
        assertEquals(listOf("core.hello"), wire.methods())
    }

    @Test
    fun unrelatedPathIsRejectedBeforeOpeningRpc() {
        val wire = Wire { hello }
        val file = folder.newFile("different.yaml").apply { writeText("mode: rule") }
        assertThrows(ConcordProfileRejected::class.java) {
            ConcordProfileGate(CoreClient(wire)).prepare(folder.root, file, 35)
        }
        assertEquals(emptyList<String>(), wire.methods())
    }

    @Test
    fun malformedOrNonInformationalWarningsCannotBecomeReady() {
        val variants = listOf(
            """[{"level":"warning","path":"private","message":"personal profile value"}]""",
            """[{"level":"info","message":"missing path"}]""",
            """[{"level":"info","path":"private","message":42}]""",
            """[{"level":"info","path":"private","message":"notice","subject":{"kind":"node"}}]""",
            """[null]""",
        )
        val file = folder.newFile("config.yaml").apply { writeText("mode: rule") }
        for (warnings in variants) {
            val wire = Wire { method ->
                when (method) {
                    "core.hello" -> hello
                    "config.validate" -> """"result":{"issues":[]}"""
                    "config.apply" -> """"result":{"warnings":$warnings}"""
                    else -> """"result":{}"""
                }
            }
            val error = assertThrows(ConcordProfileRejected::class.java) {
                ConcordProfileGate(CoreClient(wire)).prepare(folder.root, file, 35)
            }
            assertEquals("apply", error.stage)
            assertEquals(false, wire.methods().contains("config.general"))
            assertEquals(1, wire.closes)
        }
    }

    @Test
    fun checksRealGeneralStateAndNeverAcceptsFallbackOrWrongType() {
        val invalid = listOf(
            """{"seq":1,"mode":"rule","fellBack":true}""",
            """{"seq":1,"mode":"rule","fellBack":null}""",
            """{"seq":1,"mode":"rule","fellBack":"false"}""",
            """{"seq":"1","mode":"rule"}""",
            """{"seq":1.25,"mode":"rule"}""",
            """{"seq":-1,"mode":"rule"}""",
            """{"seq":18446744073709551616,"mode":"rule"}""",
            """{"seq":1,"mode":"unexpected"}""",
            """{}""",
        )
        val file = folder.newFile("config.yaml").apply { writeText("mode: rule") }
        for (general in invalid) {
            val wire = Wire { method ->
                when (method) {
                    "core.hello" -> hello
                    "config.validate" -> """"result":{"issues":[]}"""
                    "config.apply" -> """"result":{"warnings":[]}"""
                    "config.general" -> """"result":$general"""
                    else -> """"result":{}"""
                }
            }
            val error = assertThrows(ConcordProfileRejected::class.java) {
                ConcordProfileGate(CoreClient(wire)).prepare(folder.root, file, 35)
            }
            assertEquals("configuration", error.stage)
            assertEquals(1, wire.closes)
        }
    }

    @Test
    fun explicitFalseFallbackWithMaximumValidSequenceIsAccepted() {
        val file = folder.newFile("config.yaml").apply { writeText("mode: rule") }
        val wire = Wire { method ->
            when (method) {
                "core.hello" -> hello
                "config.validate" -> """"result":{"issues":[]}"""
                "config.apply" -> """"result":{"warnings":[]}"""
                "config.general" -> """"result":{"seq":18446744073709551615,"mode":"rule","fellBack":false}"""
                else -> """"result":{}"""
            }
        }
        val ready = ConcordProfileGate(CoreClient(wire)).prepare(folder.root, file, 35)
        assertEquals("18446744073709551615", ready.sequence.toString())
        assertEquals("config.general", wire.methods().last())
    }

    @Test
    fun staleOrFaultedCoreGreetingCannotProceedToInit() {
        val file = folder.newFile("config.yaml").apply { writeText("mode: rule") }
        for (state in listOf(
            """"state":"running"""",
            """"state":"created","kind":"busy"""",
            """"state":"created","faults":[{"message":"bad"}]""",
        )) {
            val wire = Wire { hello.replace(""""state":"created"""", state) }
            val error = assertThrows(ConcordProfileRejected::class.java) {
                ConcordProfileGate(CoreClient(wire)).prepare(folder.root, file, 35)
            }
            assertEquals("init", error.stage)
            assertEquals(listOf("core.hello"), wire.methods())
            assertEquals(1, wire.closes)
        }
    }
}
