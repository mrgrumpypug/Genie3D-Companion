package com.genie3d.companion.core.storage

import android.content.Context
import android.content.SharedPreferences
import com.genie3d.companion.core.model.PairedDesktop
import com.genie3d.companion.core.model.PhotoUploadQuality
import com.google.gson.Gson

class KeystoreHelper(context: Context) {
    private val prefs: SharedPreferences =
        context.getSharedPreferences("genie3d_secure_prefs", Context.MODE_PRIVATE)
    private val gson = Gson()

    fun saveDesktop(desktop: PairedDesktop) {
        val json = gson.toJson(desktop)
        prefs.edit().putString(KEY_SAVED_DESKTOP, json).apply()
    }

    fun loadDesktop(): PairedDesktop? {
        val json = prefs.getString(KEY_SAVED_DESKTOP, null) ?: return null
        return try {
            gson.fromJson(json, PairedDesktop::class.java)
        } catch (_: Exception) {
            null
        }
    }

    fun clearDesktop() {
        prefs.edit().remove(KEY_SAVED_DESKTOP).apply()
    }

    fun savePhotoUploadQuality(quality: PhotoUploadQuality) {
        prefs.edit().putString(KEY_PHOTO_UPLOAD_QUALITY, quality.wireValue).apply()
    }

    fun loadPhotoUploadQuality(): PhotoUploadQuality {
        val raw = prefs.getString(KEY_PHOTO_UPLOAD_QUALITY, null)
        return PhotoUploadQuality.fromWireValue(raw)
    }

    companion object {
        private const val KEY_SAVED_DESKTOP = "saved_desktop"
        private const val KEY_PHOTO_UPLOAD_QUALITY = "photo_upload_quality"
    }
}
