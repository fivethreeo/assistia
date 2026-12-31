package no.assistia.android

import org.junit.Assert.*
import org.junit.Test

class InvitationTest {
    @Test fun acceptsOnlyCompleteAssistiaInvitationLinks() {
        val code = "a1".repeat(32)
        val link = "https://webeasy.cavabonga.no/assistia/invite#$code"
        assertEquals(code, inviteCode(" $link\n"))
        assertNull(inviteCode(link.dropLast(1)))
        assertNull(inviteCode(link.replace("https:", "http:")))
        assertNull(inviteCode(link.replace(".no/", ".no.example/")))
        assertNull(inviteCode(link.replace("#", "?")))
    }
}
