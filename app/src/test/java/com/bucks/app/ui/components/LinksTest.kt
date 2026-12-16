package com.bucks.app.ui.components

import org.junit.Assert.assertEquals
import org.junit.Test

class LinksTest {
    private fun urls(s: String) = Links.find(s).map { it.second }
    private fun spans(s: String) = Links.find(s).map { s.substring(it.first) }

    @Test fun findsWebLinks() {
        assertEquals(listOf("https://bucks.app/p/42"), urls("look https://bucks.app/p/42 now"))
        assertEquals(listOf("http://a.com", "https://www.b.in/x?y=1&z=2"), urls("http://a.com and www.b.in/x?y=1&z=2"))
        assertEquals(listOf("https://maps.app.goo.gl/AbC"), urls("HTTPS://maps.app.goo.gl/AbC").map { it.replaceFirst("HTTPS", "https") })
    }

    @Test fun leavesPunctuationOut() {
        assertEquals(listOf("www.a.com/x"), spans("(see www.a.com/x)."))
        assertEquals(listOf("https://en.wikipedia.org/wiki/Foo_(bar)"), spans("read https://en.wikipedia.org/wiki/Foo_(bar), ok?"))
        assertEquals(listOf("https://a.com"), spans("is it https://a.com?"))
    }

    @Test fun ignoresPlainText() {
        assertEquals(emptyList<String>(), urls("meet at 5.30, bucks.app is down, mail a@b.com"))
        assertEquals(emptyList<String>(), urls("www. and https:// alone"))
        assertEquals(emptyList<String>(), urls("javascript:alert(1)"))
    }
}
