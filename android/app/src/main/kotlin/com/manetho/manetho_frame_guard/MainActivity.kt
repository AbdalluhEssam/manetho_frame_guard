package com.manetho.manetho_frame_guard

import android.Manifest
import android.annotation.TargetApi
import android.content.ContentValues
import android.content.pm.PackageManager
import android.media.MediaScannerConnection
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val photoIo = Executors.newSingleThreadExecutor()
    private var photoChannel: MethodChannel? = null
    private var pendingSave: GallerySave? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        photoChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.manetho.manetho_frame_guard/photo_library",
        ).apply {
            setMethodCallHandler(::handlePhotoCall)
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        photoChannel?.setMethodCallHandler(null)
        photoChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        photoIo.shutdown()
        super.onDestroy()
    }

    private fun handlePhotoCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "savePhoto") {
            result.notImplemented()
            return
        }
        val path = call.arguments as? String
        if (path.isNullOrBlank()) {
            result.error("save_failed", "A photo file is required.", null)
            return
        }

        val save = GallerySave(File(path), result)
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q &&
            checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) !=
                PackageManager.PERMISSION_GRANTED
        ) {
            if (pendingSave != null) {
                result.error("save_failed", "A storage request is already open.", null)
                return
            }
            pendingSave = save
            requestPermissions(arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE), GALLERY_PERMISSION)
        } else {
            savePhoto(save)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != GALLERY_PERMISSION) return
        val save = pendingSave ?: return
        pendingSave = null
        if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) {
            savePhoto(save)
        } else {
            save.result.error("permission_denied", "Storage permission was denied.", null)
        }
    }

    private fun savePhoto(save: GallerySave) {
        photoIo.execute {
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    writeMediaStorePhoto(save.source)
                    complete(save.result)
                } else {
                    writeLegacyPhoto(save)
                }
            } catch (error: Exception) {
                complete(save.result, error.message ?: "Could not save the photo.")
            }
        }
    }

    @TargetApi(Build.VERSION_CODES.Q)
    private fun writeMediaStorePhoto(source: File) {
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, source.name)
            put(MediaStore.Images.Media.MIME_TYPE, JPEG_TYPE)
            put(MediaStore.Images.Media.RELATIVE_PATH, "${Environment.DIRECTORY_PICTURES}/$ALBUM")
            put(MediaStore.Images.Media.IS_PENDING, 1)
        }
        val collection = MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        val uri = contentResolver.insert(collection, values)
            ?: throw IOException("Could not create a Gallery entry.")
        try {
            val output = contentResolver.openOutputStream(uri)
                ?: throw IOException("Could not open the Gallery entry.")
            output.use { stream -> source.inputStream().use { it.copyTo(stream) } }
            val published = ContentValues().apply { put(MediaStore.Images.Media.IS_PENDING, 0) }
            if (contentResolver.update(uri, published, null, null) != 1) {
                throw IOException("Could not publish the Gallery entry.")
            }
        } catch (error: Exception) {
            runCatching { contentResolver.delete(uri, null, null) }
            throw error
        }
    }

    @Suppress("DEPRECATION")
    private fun writeLegacyPhoto(save: GallerySave) {
        val directory = File(
            Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES),
            ALBUM,
        )
        if (!directory.isDirectory && !directory.mkdirs()) {
            throw IOException("Could not create the Frame Guard album.")
        }
        val photo = File(directory, save.source.name)
        val temporary = File.createTempFile(".frame-guard-", ".tmp", directory)
        try {
            save.source.copyTo(temporary, overwrite = true)
            if (photo.exists() || !temporary.renameTo(photo)) {
                throw IOException("Could not publish the Gallery photo.")
            }
        } finally {
            temporary.delete()
        }
        try {
            MediaScannerConnection.scanFile(
                applicationContext,
                arrayOf(photo.absolutePath),
                arrayOf(JPEG_TYPE),
            ) { _, uri ->
                if (uri == null) {
                    photo.delete()
                    complete(save.result, "Gallery could not index the photo.")
                } else {
                    complete(save.result)
                }
            }
        } catch (error: Exception) {
            photo.delete()
            throw error
        }
    }

    private fun complete(result: MethodChannel.Result, error: String? = null) {
        runOnUiThread {
            if (error == null) result.success(null) else result.error("save_failed", error, null)
        }
    }

    private data class GallerySave(val source: File, val result: MethodChannel.Result)

    private companion object {
        const val GALLERY_PERMISSION = 7421
        const val ALBUM = "Frame Guard"
        const val JPEG_TYPE = "image/jpeg"
    }
}
