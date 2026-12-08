package com.bucks.app.ai

import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Which tier answers a line (CloudGate): the phone, Gemini (LITE) or Claude (REASON). iOS: AssistantTests "cloudGate". */
class CloudGateTest {
    private val rules = RuleIntentEngine()
    private fun route(q: String, lang: String = "en-IN"): CloudRoute? {
        val i = runBlocking { rules.parse(q, "") } ?: ParsedIntent(Tools.HELP)
        return CloudGate.route(q, i, i.source == "rules" && i.tool == Tools.SEARCH && i.confidence < 0.6f, lang)
    }

    @Test fun commandsStayOnThePhone() {
        for (q in listOf("auto to MG Road", "show my orders", "yes", "cancel", "sugar", "chicken biryani", "go online", "compare grocery for sugar"))
            assertEquals(q, null, route(q))
    }

    @Test fun questionsDataAndSeveralStepsGoToClaude() {
        for (q in listOf("veg biryani under ₹200 in 30 min", "which plumber near me is good?", "what time does the medical shop close",
                         "find a plumber and then post a request for a carpenter", "kya paas mein koi tailor hai", "rice under 60 rs per kg",
                         "cab to airport under 500"))
            assertEquals(q, CloudRoute.REASON, route(q))
    }

    @Test fun indianLanguageLinesThePhoneCouldNotPlaceGoToGemini() {
        assertEquals(CloudRoute.LITE, route("ರಾಗಿ ಮುದ್ದೆ"))
        assertEquals(CloudRoute.LITE, route("sasta wala dhaba"))
        assertEquals(CloudRoute.LITE, route("ragi mudde", lang = "kn-IN"))
        assertEquals(null, route("ragi mudde"))
    }

    @Test fun modelAnswersStayLocalUnlessDataOrSteps() {
        val m = ParsedIntent(Tools.SEARCH, mapOf("query" to "dosa"), source = FunctionGemmaIntentEngine.SOURCE)
        assertEquals(null, CloudGate.route("ದೋಸೆ ಬೇಕು", m, false))
        assertEquals(CloudRoute.REASON, CloudGate.route("ದೋಸೆ under ₹50", m, false))
        assertEquals(CloudRoute.LITE, CloudGate.route("ಏನೋ ಗೊತ್ತಿಲ್ಲ", ParsedIntent(Tools.HELP), false))
    }

    @Test fun vernacularDetection() {
        assertTrue(CloudGate.isVernacular("ನನಗೆ ಆಟೋ ಬೇಕು")); assertTrue(CloudGate.isVernacular("mujhe auto chahiye"))
        assertTrue(CloudGate.isVernacular("auto", "ta-IN")); assertFalse(CloudGate.isVernacular("auto to MG Road"))
    }

    @Test fun quotaAndGemini() {
        val q = CloudQuota(enabled = true, adult = true, consented = true, consentVersion = 1, pro = false, limit = 5, remaining = 0)
        assertFalse(q.canAsk(CloudRoute.REASON)); assertFalse(q.canAsk(CloudRoute.LITE))
        assertTrue(q.copy(gemini = true).canAsk(CloudRoute.REASON)); assertTrue(q.copy(remaining = 1).canAsk(CloudRoute.REASON))
        assertFalse(q.copy(consented = false, remaining = 3).canAsk(CloudRoute.REASON))
    }
}
