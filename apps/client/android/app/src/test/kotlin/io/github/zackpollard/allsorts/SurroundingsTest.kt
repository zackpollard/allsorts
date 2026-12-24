package io.github.zackpollard.allsorts

import android.view.InputDevice
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SurroundingsTest {
    @Test
    fun `a mouse and a trackpad point, a finger and a pen do not`() {
        assertTrue(isPointer(InputDevice.SOURCE_MOUSE or InputDevice.SOURCE_KEYBOARD, isExternal = true))
        assertTrue(isPointer(InputDevice.SOURCE_TOUCHPAD, isExternal = true))
        assertFalse(isPointer(InputDevice.SOURCE_TOUCHSCREEN, isExternal = true))
        assertFalse(isPointer(InputDevice.SOURCE_STYLUS, isExternal = true))
    }

    @Test
    fun `a mouse that is a part of a phone is none that anybody sees`() =
        assertFalse(isPointer(InputDevice.SOURCE_MOUSE, isExternal = false))

    @Test
    fun `a keyboard has letters`() {
        assertTrue(isKeyboard(InputDevice.SOURCE_KEYBOARD, InputDevice.KEYBOARD_TYPE_ALPHABETIC, isVirtual = false))
        assertFalse(isKeyboard(InputDevice.SOURCE_KEYBOARD, InputDevice.KEYBOARD_TYPE_NON_ALPHABETIC, isVirtual = false))
    }

    @Test
    fun `the keyboard on the screen is not one`() =
        assertFalse(isKeyboard(InputDevice.SOURCE_KEYBOARD, InputDevice.KEYBOARD_TYPE_ALPHABETIC, isVirtual = true))
}
