package com.edde746.plezy

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Process
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Mise à jour de Natchofin depuis l'application : l'APK publié sur GitHub est
 * téléchargé côté Dart, puis remis ici à l'installateur du système.
 *
 * Android exige qu'on autorise une fois l'application à installer des
 * applications ; [canInstall] le dit et [openInstallSettings] ouvre le bon
 * écran de réglages.
 */
internal class AppUpdateChannel(private val activity: Activity) {
  companion object {
    private const val CHANNEL = "natchofin/app_update"
  }

  fun attach(messenger: BinaryMessenger) {
    MethodChannel(messenger, CHANNEL).setMethodCallHandler(::onMethodCall)
  }

  private fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
    when (call.method) {
      "abi" -> result.success(runningAbi())
      "canInstall" -> result.success(canInstall())
      "openInstallSettings" -> result.success(openInstallSettings())
      "install" -> {
        val path = call.argument<String>("path")
        if (path.isNullOrEmpty()) {
          result.error("bad_args", "Chemin de l'APK manquant", null)
        } else {
          result.success(install(File(path)))
        }
      }
      else -> result.notImplemented()
    }
  }

  /** L'ABI du processus en cours : c'est elle qui choisit l'APK à installer. */
  private fun runningAbi(): String? {
    val abis = if (Process.is64Bit()) Build.SUPPORTED_64_BIT_ABIS else Build.SUPPORTED_32_BIT_ABIS
    return abis.firstOrNull()
  }

  private fun canInstall(): Boolean =
    Build.VERSION.SDK_INT < Build.VERSION_CODES.O || activity.packageManager.canRequestPackageInstalls()

  private fun openInstallSettings(): Boolean {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
    val intent = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${activity.packageName}"))
    return try {
      activity.startActivity(intent)
      true
    } catch (e: ActivityNotFoundException) {
      // Certaines télés n'ont que la page générale de sécurité.
      try {
        activity.startActivity(Intent(Settings.ACTION_SECURITY_SETTINGS))
        true
      } catch (e2: ActivityNotFoundException) {
        false
      }
    }
  }

  private fun install(apk: File): Boolean {
    if (!apk.isFile) return false
    val uri = FileProvider.getUriForFile(activity, "fr.natchofin.app.fileprovider", apk)
    val intent = Intent(Intent.ACTION_VIEW).apply {
      setDataAndType(uri, "application/vnd.android.package-archive")
      addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
    }
    return try {
      activity.startActivity(intent)
      true
    } catch (e: ActivityNotFoundException) {
      false
    }
  }
}
