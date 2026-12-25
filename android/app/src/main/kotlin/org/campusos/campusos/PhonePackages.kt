package org.campusos.campusos

/** Package visibility, app labels and launchability never grant access by themselves. */
internal object PhonePackages {
    private val supported = setOf(
        "com.android.deskclock", "com.android.calendar", "com.android.calculator2",
        "com.google.android.deskclock", "com.google.android.calendar", "com.google.android.calculator",
        "com.chaoxing.mobile", "com.google.android.keep"
    )
    operator fun contains(pkg: String) = pkg in supported
    fun candidates() = supported.toList()
}
