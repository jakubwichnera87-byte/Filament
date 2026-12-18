package pl.nitka.filament

import android.app.Activity
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodChannel
import java.io.File

// This channel accepts a version only. The directory, base name, package
// and signing identity are fixed locally, never supplied by a release URL.
@Suppress("DEPRECATION")
fun Activity.installFilament(version: String, result: MethodChannel.Result) {
    if (!Regex("""(?:0|[1-9]\d{0,6})(?:\.(?:0|[1-9]\d{0,6})){2}""").matches(version)) {
        result.success("invalid")
        return
    }
    val apk = File(cacheDir, "FilamentUpdates/Filament-$version.apk")
    val pm = packageManager
    Thread {
        try {
            val flags = if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES
                        else PackageManager.GET_SIGNATURES
            val installed = pm.getPackageInfo(packageName, flags)
            val candidate = pm.getPackageArchiveInfo(apk.absolutePath, flags)
            fun signers(info: PackageInfo) =
                if (Build.VERSION.SDK_INT >= 28) info.signingInfo?.apkContentsSigners?.toSet().orEmpty()
                else info.signatures?.toSet().orEmpty()
            fun code(info: PackageInfo) =
                if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()
            val valid = candidate != null && candidate.packageName == packageName &&
                candidate.versionName == version && code(candidate) > code(installed) &&
                signers(installed).isNotEmpty() && signers(installed) == signers(candidate)
            runOnUiThread {
                try {
                    if (!valid || isFinishing || isDestroyed) {
                        result.success("invalid")
                    } else if (Build.VERSION.SDK_INT >= 26 && !pm.canRequestPackageInstalls()) {
                        startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                            Uri.parse("package:$packageName")))
                        result.success("permission")
                    } else {
                        val uri = FileProvider.getUriForFile(this, "$packageName.updates", apk)
                        startActivity(Intent(Intent.ACTION_VIEW)
                            .setDataAndType(uri, "application/vnd.android.package-archive")
                            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
                        result.success("opened")
                    }
                } catch (_: Exception) {
                    result.error("install", null, null)
                }
            }
        } catch (_: Exception) {
            runOnUiThread { result.error("package", null, null) }
        }
    }.start()
}
