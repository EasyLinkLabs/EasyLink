package io.easylinklabs.easylink

import java.util.Locale

// Local hints only. Sub-brands take precedence over the manufacturer.
// Unknown Android implementations and unverified vendor IDs remain unspecified.
internal fun motionTarget(brand: String?, manufacturer: String?): String? {
    fun profile(name: String?): String? = when (name?.trim()?.lowercase(Locale.ROOT)) {
        "google", "pixel" -> "google"
        "xiaomi", "redmi", "poco" -> "xiaomi"
        "samsung" -> "samsung"
        "vivo", "iqoo" -> "vivo"
        "huawei" -> "huawei"
        "honor" -> "honor"
        "oppo" -> "oppo"
        "oneplus" -> "oneplus"
        else -> null
    }
    return profile(brand) ?: profile(manufacturer)
}
