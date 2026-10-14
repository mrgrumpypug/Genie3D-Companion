package com.genie3d.companion.storage

import android.content.Context
import android.content.SharedPreferences
import com.genie3d.companion.data.PairedDesktop
import com.google.gson.Gson

class KeystoreHelper(context: Context) {
    private val prefs: SharedPreferences = context.getSharedPreferences("genie3d_secure_prefs", Context.MODE_PRIVATE)
    private val gson = Gson()

    fun saveDesktop(desktop: PairedDesktop) {
        val json = gson.toJson(desktop)
        prefs.edit().putString("saved_desktop", json).apply()
    }

    fun loadDesktop(): PairedDesktop? {
        val json = prefs.getString("saved_desktop", null) ?: return null
        return try {
            gson.fromJson(json, PairedDesktop::class.java)
        } catch (e: Exception) {
            null
        }
    }

    fun clearDesktop() {
        prefs.edit().remove("saved_desktop").apply()
    }
}
