// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

package com.stonygrey.zaffre.data

import android.content.Context

/**
 * Where the switch and the size of the link log are kept between runs. A
 * value is null until it has been stored.
 */
interface LinkLogSettings {
    var enabled: Boolean?

    /** The size in bytes. */
    var capacity: Int?
}

/**
 * `SharedPreferences` without encryption. The two values are not secrets, so
 * they are not in the credential store.
 */
class PreferencesLinkLogSettings(context: Context) : LinkLogSettings {
    private val prefs = context.getSharedPreferences("zaffre.settings", Context.MODE_PRIVATE)

    override var enabled: Boolean?
        get() = if (prefs.contains(ENABLED)) prefs.getBoolean(ENABLED, true) else null
        set(value) = prefs.edit().apply { if (value == null) remove(ENABLED) else putBoolean(ENABLED, value) }.apply()

    override var capacity: Int?
        get() = if (prefs.contains(CAPACITY)) prefs.getInt(CAPACITY, 0) else null
        set(value) = prefs.edit().apply { if (value == null) remove(CAPACITY) else putInt(CAPACITY, value) }.apply()

    private companion object {
        const val ENABLED = "zaffre.linklog.enabled"
        const val CAPACITY = "zaffre.linklog.capacity"
    }
}
