package com.bucks.app.ui.components

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.style.TextDecoration

/** Web links in message text: http(s)://… or www.…, so "see bucks.app" stays plain but "www.bucks.app" opens. */
object Links {
    private val pattern = Regex("""(?i)\b(?:https?://|www\.)[^\s<>"]+""")
    private const val TRAILING = ".,;:!?'\"*_"

    /** Each link's place in [text] and the address it opens (www. gets https://). */
    fun find(text: String): List<Pair<IntRange, String>> = pattern.findAll(text).mapNotNull { m ->
        var end = m.range.last
        // Leave sentence punctuation and an unmatched closing bracket outside the link: "(see www.a.com/x)." opens www.a.com/x.
        while (end >= m.range.first) {
            val c = text[end]
            val part = text.substring(m.range.first, end + 1)
            val unmatched = (c == ')' && part.count { it == '(' } < part.count { it == ')' }) ||
                (c == ']' && part.count { it == '[' } < part.count { it == ']' })
            if (c in TRAILING || unmatched) end-- else break
        }
        val raw = text.substring(m.range.first, end + 1)
        if (!pattern.matches(raw)) return@mapNotNull null // only punctuation followed "www." or "https://"
        val url = if (raw.startsWith("www.", ignoreCase = true)) "https://$raw" else raw
        (m.range.first..end) to url
    }.toList()

    /** [text] with its links underlined in [color] and opening in the browser when tapped. */
    fun annotate(text: String, color: Color): AnnotatedString {
        val found = find(text)
        if (found.isEmpty()) return AnnotatedString(text)
        val style = TextLinkStyles(SpanStyle(color = color, textDecoration = TextDecoration.Underline))
        return buildAnnotatedString {
            append(text)
            found.forEach { (range, url) -> addLink(LinkAnnotation.Url(url, style), range.first, range.last + 1) }
        }
    }
}
