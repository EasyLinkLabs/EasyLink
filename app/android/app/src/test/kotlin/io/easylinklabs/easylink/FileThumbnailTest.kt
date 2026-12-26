package io.easylinklabs.easylink

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Test

class FileThumbnailTest {
    @Test fun onlyExactReceivedPathsResolveProviderHandles() {
        val id = "0123456789abcdef".repeat(2)
        val base = "/.easylink-received/$id"
        assertEquals(id, thumbnailHandle("$base/相册 (1).mp4", "相册 (1).mp4"))
        assertNull(thumbnailHandle("/proc/self/fd/24/27/52/300/photo.jpg", "photo.jpg"))
        assertNull(thumbnailHandle("/data/user/0/app/EasyLink/photo.jpg", "photo.jpg"))
        for (path in listOf("content://provider/photo.jpg", "https://host/photo.jpg",
            "//host/photo.jpg", "../photo.jpg", "$base/other.jpg", "$base/../photo.jpg",
            "$base/sub/photo.jpg", "$base//photo.jpg", "${base}a/photo.jpg",
            "/.easylink-received/${id.drop(1)}/photo.jpg")) {
            assertThrows(IllegalArgumentException::class.java) { thumbnailHandle(path, "photo.jpg") }
        }
    }
}
