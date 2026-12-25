package io.easylinklabs.easylink

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class MotionTargetTest {
    @Test fun onlyKnownFormatsLeaveTheAndroidBridge() {
        assertEquals("oneplus", motionTarget("OnePlus", "OPPO"))
        assertEquals("honor", motionTarget(" HONOR ", "HUAWEI"))
        assertEquals("xiaomi", motionTarget("Redmi", "unknown"))
        assertEquals("xiaomi", motionTarget("POCO", null))
        assertEquals("vivo", motionTarget("iQOO", null))
        assertEquals("google", motionTarget("Pixel", "Google"))
        assertEquals("samsung", motionTarget(null, "SAMSUNG"))
        assertEquals("oppo", motionTarget(null, "OPPO"))
        assertEquals("huawei", motionTarget("HUAWEI", null))
        assertNull(motionTarget("some model", "unknown"))
        assertNull(motionTarget("google / custom", null))
    }
}
