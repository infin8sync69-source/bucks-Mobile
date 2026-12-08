package com.bucks.app.ui.components

import org.junit.Assert.assertEquals
import org.junit.Test

/** Avatar initials skip words that don't start with a letter or digit (QA BUG-018). */
class InitialsTest {
    @Test fun skipsPunctuation() = assertEquals("TB", initials("TEST - Bucks QA Shop"))
    @Test fun twoWords() = assertEquals("AM", initials("asha  menon"))
    @Test fun leadingSymbolInWord() = assertEquals("SB", initials("(Shop) Bakery"))
    @Test fun digits() = assertEquals("2B", initials("24x7 Bakery"))
    @Test fun nothingUsable() = assertEquals("", initials(" - "))
}
