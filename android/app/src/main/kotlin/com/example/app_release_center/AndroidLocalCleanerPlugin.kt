package com.example.app_release_center

import android.Manifest
import android.app.Activity
import android.app.AppOpsManager
import android.app.usage.StorageStatsManager
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.os.StatFs
import android.os.storage.StorageManager
import android.provider.MediaStore
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.security.MessageDigest
import java.util.concurrent.Executors

/**
 * Native Android MethodChannel (`amc/local_cleaner`) enabling direct on-device
 * storage scanning, junk cleaning, duplicate hashing, app storage inspection,
 * APK backup, and native video thumbnail extraction without ADB or a PC.
 */
class AndroidLocalCleanerPlugin(
    private val activity: Activity,
) : MethodChannel.MethodCallHandler {

    private val executor = Executors.newCachedThreadPool()
    private val mainHandler = Handler(Looper.getMainLooper())
    private var pendingStoragePermResult: MethodChannel.Result? = null
    private var methodChannel: MethodChannel? = null

    fun attach(messenger: BinaryMessenger) {
        methodChannel = MethodChannel(messenger, CHANNEL_NAME).also {
            it.setMethodCallHandler(this)
        }
    }

    fun detach() {
        methodChannel?.setMethodCallHandler(null)
        methodChannel = null
        pendingStoragePermResult?.success(false)
        pendingStoragePermResult = null
        executor.shutdown()
    }

    fun onRequestPermissionsResult(
        requestCode: Int,
        grantResults: IntArray,
    ): Boolean {
        if (requestCode != STORAGE_PERMISSION_REQUEST) return false
        val granted = grantResults.isNotEmpty() &&
            grantResults.all { it == PackageManager.PERMISSION_GRANTED }
        pendingStoragePermResult?.success(granted)
        pendingStoragePermResult = null
        return true
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "permissionStatus" -> result.success(buildPermissionStatus())
            "requestAllFilesAccess" -> requestAllFilesAccess(result)
            "openUsageAccessSettings" -> {
                openUsageAccessSettings()
                result.success(null)
            }
            "openStorageSettings" -> {
                openStorageSettings()
                result.success(null)
            }
            "openAppSettings" -> {
                val pkg = call.argument<String>("packageName").orEmpty().trim()
                if (pkg.isEmpty()) {
                    result.error("invalid-arg", "Missing packageName", null)
                    return
                }
                openAppDetailsSettings(pkg)
                result.success(null)
            }
            "requestUninstallApp" -> {
                val pkg = call.argument<String>("packageName").orEmpty().trim()
                if (pkg.isEmpty()) {
                    result.error("invalid-arg", "Missing packageName", null)
                    return
                }
                requestUninstallApp(pkg)
                result.success(null)
            }
            "storageUsage" -> runAsync(result) { readStorageUsage() }
            "listInstalledApps" -> runAsync(result) { listInstalledApps() }
            "scanStorage" -> runAsync(result) { scanSharedStorage() }
            "trimAppCaches" -> runAsync(result) { trimAccessibleCaches() }
            "deletePaths" -> {
                val paths = call.argument<List<String>>("paths") ?: emptyList()
                val notifyMedia = call.argument<Boolean>("notifyMediaStore") ?: true
                runAsync(result) { deletePaths(paths, notifyMedia) }
            }
            "deleteEmptyDirs" -> {
                val dirs = call.argument<List<String>>("paths") ?: emptyList()
                runAsync(result) { deleteEmptyDirs(dirs) }
            }
            "hashFiles" -> {
                val paths = call.argument<List<String>>("paths") ?: emptyList()
                runAsync(result) { hashFiles(paths) }
            }
            "backupAppApks" -> {
                val pkg = call.argument<String>("packageName").orEmpty().trim()
                val destDir = call.argument<String>("destDir").orEmpty().trim()
                runAsync(result) { backupAppApks(pkg, destDir) }
            }
            "videoThumbnail" -> {
                val videoPath = call.argument<String>("videoPath").orEmpty()
                val destPath = call.argument<String>("destPath").orEmpty()
                runAsync(result) { generateVideoThumbnail(videoPath, destPath) }
            }
            else -> result.notImplemented()
        }
    }

    private fun <T> runAsync(result: MethodChannel.Result, block: () -> T) {
        executor.execute {
            try {
                val value = block()
                mainHandler.post { result.success(value) }
            } catch (error: Throwable) {
                mainHandler.post {
                    result.error(
                        "cleaner_error",
                        error.message ?: error.toString(),
                        null,
                    )
                }
            }
        }
    }

    private fun buildPermissionStatus(): Map<String, Any> {
        val root = Environment.getExternalStorageDirectory().absolutePath
        return mapOf(
            "hasAllFilesAccess" to hasStorageAccess(),
            "hasUsageStats" to hasUsageStatsPermission(),
            "sdkInt" to Build.VERSION.SDK_INT,
            "manufacturer" to (Build.MANUFACTURER ?: ""),
            "brand" to (Build.BRAND ?: ""),
            "model" to (Build.MODEL ?: ""),
            "osVersion" to (Build.VERSION.RELEASE ?: ""),
            "storageRoot" to root,
            "ownPackage" to activity.packageName,
        )
    }

    private fun hasStorageAccess(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            Environment.isExternalStorageManager()
        } else {
            val read = activity.checkSelfPermission(Manifest.permission.READ_EXTERNAL_STORAGE)
            val write = activity.checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE)
            read == PackageManager.PERMISSION_GRANTED &&
                write == PackageManager.PERMISSION_GRANTED
        }
    }

    private fun hasUsageStatsPermission(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        val appOps = activity.getSystemService(Context.APP_OPS_SERVICE) as? AppOpsManager
            ?: return false
        val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            appOps.unsafeCheckOpNoThrow(
                AppOpsManager.OPSTR_GET_USAGE_STATS,
                Process.myUid(),
                activity.packageName,
            )
        } else {
            @Suppress("DEPRECATION")
            appOps.checkOpNoThrow(
                AppOpsManager.OPSTR_GET_USAGE_STATS,
                Process.myUid(),
                activity.packageName,
            )
        }
        return mode == AppOpsManager.MODE_ALLOWED
    }

    private fun requestAllFilesAccess(result: MethodChannel.Result) {
        if (hasStorageAccess()) {
            result.success(true)
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            try {
                val intent = Intent(
                    Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
                    Uri.parse("package:${activity.packageName}"),
                )
                activity.startActivity(intent)
            } catch (_: Throwable) {
                val fallback = Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION)
                activity.startActivity(fallback)
            }
            result.success(false)
            return
        }
        pendingStoragePermResult?.success(false)
        pendingStoragePermResult = result
        activity.requestPermissions(
            arrayOf(
                Manifest.permission.READ_EXTERNAL_STORAGE,
                Manifest.permission.WRITE_EXTERNAL_STORAGE,
            ),
            STORAGE_PERMISSION_REQUEST,
        )
    }

    private fun openUsageAccessSettings() {
        try {
            val intent = Intent(
                Settings.ACTION_USAGE_ACCESS_SETTINGS,
                Uri.parse("package:${activity.packageName}"),
            )
            activity.startActivity(intent)
        } catch (_: Throwable) {
            activity.startActivity(Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS))
        }
    }

    private fun openStorageSettings() {
        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N_MR1) {
            Intent(StorageManager.ACTION_MANAGE_STORAGE)
        } else {
            Intent(Settings.ACTION_INTERNAL_STORAGE_SETTINGS)
        }
        try {
            activity.startActivity(intent)
        } catch (_: Throwable) {
            activity.startActivity(Intent(Settings.ACTION_INTERNAL_STORAGE_SETTINGS))
        }
    }

    private fun openAppDetailsSettings(packageName: String) {
        val intent = Intent(
            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
            Uri.parse("package:$packageName"),
        )
        activity.startActivity(intent)
    }

    private fun requestUninstallApp(packageName: String) {
        val intent = Intent(Intent.ACTION_DELETE, Uri.parse("package:$packageName"))
        intent.putExtra(Intent.EXTRA_RETURN_RESULT, false)
        activity.startActivity(intent)
    }

    private fun readStorageUsage(): Map<String, Long> {
        val stat = StatFs(Environment.getExternalStorageDirectory().path)
        val total = stat.totalBytes
        val free = stat.availableBytes
        val used = (total - free).coerceAtLeast(0L)
        return mapOf(
            "total" to total,
            "used" to used,
            "free" to free,
        )
    }

    private fun listInstalledApps(): List<Map<String, Any>> {
        val pm = activity.packageManager
        val apps = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            pm.getInstalledApplications(PackageManager.ApplicationInfoFlags.of(0))
        } else {
            @Suppress("DEPRECATION")
            pm.getInstalledApplications(0)
        }

        val canQueryStats = hasUsageStatsPermission() &&
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
        val statsManager = if (canQueryStats) {
            activity.getSystemService(Context.STORAGE_STATS_SERVICE) as? StorageStatsManager
        } else {
            null
        }
        val userHandle = Process.myUserHandle()

        val result = ArrayList<Map<String, Any>>(apps.size)
        for (appInfo in apps) {
            val pkg = appInfo.packageName ?: continue
            val isSystem = (appInfo.flags and ApplicationInfo.FLAG_SYSTEM) != 0
            val isUpdatedSystem =
                (appInfo.flags and ApplicationInfo.FLAG_UPDATED_SYSTEM_APP) != 0
            val isDisabled = !appInfo.enabled
            val label = try {
                pm.getApplicationLabel(appInfo)?.toString()?.trim().orEmpty()
            } catch (_: Throwable) {
                ""
            }
            val versionName = try {
                val pInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    pm.getPackageInfo(pkg, PackageManager.PackageInfoFlags.of(0))
                } else {
                    @Suppress("DEPRECATION")
                    pm.getPackageInfo(pkg, 0)
                }
                pInfo.versionName ?: ""
            } catch (_: Throwable) {
                ""
            }

            var codeBytes = 0L
            var dataBytes = 0L
            var cacheBytes = 0L
            if (statsManager != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                try {
                    val stats = statsManager.queryStatsForPackage(
                        StorageManager.UUID_DEFAULT,
                        pkg,
                        userHandle,
                    )
                    codeBytes = stats.appBytes
                    dataBytes = (stats.dataBytes - stats.cacheBytes).coerceAtLeast(0L)
                    cacheBytes = stats.cacheBytes
                } catch (_: Throwable) {
                    // Fall back to APK size below
                }
            }
            if (codeBytes == 0L && !appInfo.sourceDir.isNullOrEmpty()) {
                val apkFile = File(appInfo.sourceDir)
                if (apkFile.exists()) {
                    codeBytes = apkFile.length()
                }
                appInfo.splitSourceDirs?.forEach { split ->
                    val f = File(split)
                    if (f.exists()) codeBytes += f.length()
                }
            }

            result.add(
                mapOf(
                    "packageName" to pkg,
                    "displayName" to label,
                    "apkPath" to (appInfo.sourceDir ?: ""),
                    "versionName" to versionName,
                    "isSystem" to isSystem,
                    "isUpdatedSystemApp" to isUpdatedSystem,
                    "isDisabled" to isDisabled,
                    "codeBytes" to codeBytes,
                    "dataBytes" to dataBytes,
                    "cacheBytes" to cacheBytes,
                ),
            )
        }
        return result
    }

    private fun scanSharedStorage(): Map<String, Any> {
        val root = Environment.getExternalStorageDirectory()
        val files = ArrayList<Map<String, Any>>(1024)
        val emptyDirs = ArrayList<String>(128)
        if (!root.exists() || !root.canRead()) {
            return mapOf("files" to files, "emptyDirs" to emptyDirs)
        }

        val rootPath = root.absolutePath.trimEnd('/')
        val visited = HashSet<String>()

        fun walk(dir: File, depth: Int) {
            if (depth > MAX_SCAN_DEPTH) return
            val canonical = try {
                dir.canonicalPath
            } catch (_: Throwable) {
                return
            }
            if (!visited.add(canonical)) return
            val children = try {
                dir.listFiles()
            } catch (_: Throwable) {
                null
            } ?: return

            if (children.isEmpty()) {
                val normalized = normalizeToCanonicalRoot(dir.absolutePath, rootPath)
                if (normalized != CANONICAL_ROOT && !PROTECTED_DIRS.contains(normalized)) {
                    emptyDirs.add(normalized)
                }
                return
            }

            val childPrefix = if (canonical.endsWith("/")) canonical else "$canonical/"
            for (child in children) {
                // Skip symlinks to prevent traversal outside shared storage
                val childCanonical = try {
                    child.canonicalPath
                } catch (_: Throwable) {
                    continue
                }
                if (!childCanonical.startsWith(childPrefix)) continue

                if (child.isDirectory) {
                    val normDir = normalizeToCanonicalRoot(child.absolutePath, rootPath)
                    if (normDir == "$CANONICAL_ROOT/Android/obb") continue
                    walk(child, depth + 1)
                } else if (child.isFile) {
                    val normPath = normalizeToCanonicalRoot(child.absolutePath, rootPath)
                    files.add(
                        mapOf(
                            "path" to normPath,
                            "sizeBytes" to child.length(),
                            "modifiedMs" to child.lastModified(),
                        ),
                    )
                }
            }
        }

        walk(root, 0)
        return mapOf(
            "files" to files,
            "emptyDirs" to emptyDirs,
        )
    }

    private fun trimAccessibleCaches(): Long {
        var freed = 0L

        fun clearDirContents(dir: File?) {
            if (dir == null || !dir.exists() || !dir.isDirectory) return
            val children = dir.listFiles() ?: return
            for (child in children) {
                freed += deleteRecursivelyCountingBytes(child)
            }
        }

        // 1. Clean AMC's own internal & external cache directories
        clearDirContents(activity.cacheDir)
        clearDirContents(activity.externalCacheDir)

        // 2. Clean accessible external app caches under /storage/emulated/0/Android/data/*/cache
        val androidData = File(Environment.getExternalStorageDirectory(), "Android/data")
        if (androidData.exists() && androidData.canRead()) {
            androidData.listFiles()?.forEach { pkgDir ->
                if (pkgDir.isDirectory) {
                    clearDirContents(File(pkgDir, "cache"))
                    clearDirContents(File(pkgDir, "code_cache"))
                }
            }
        }
        return freed
    }

    private fun deleteRecursivelyCountingBytes(target: File): Long {
        if (!target.exists()) return 0L
        var bytes = 0L
        if (target.isDirectory) {
            target.listFiles()?.forEach { child ->
                bytes += deleteRecursivelyCountingBytes(child)
            }
            target.delete()
        } else {
            val len = target.length()
            if (target.delete()) {
                bytes += len
            }
        }
        return bytes
    }

    private fun deletePaths(
        paths: List<String>,
        notifyMediaStore: Boolean,
    ): Map<String, List<String>> {
        val deleted = ArrayList<String>()
        val errors = ArrayList<String>()
        val rootPath = Environment.getExternalStorageDirectory().absolutePath.trimEnd('/')

        for (raw in paths) {
            val resolved = resolveAllowedFile(raw, rootPath)
            if (resolved == null) {
                errors.add("Đường dẫn không hợp lệ hoặc được bảo vệ: $raw")
                continue
            }
            try {
                if (!resolved.exists()) {
                    deleted.add(raw)
                    continue
                }
                if (resolved.isDirectory) {
                    errors.add("Bỏ qua thư mục (chỉ xoá tệp): $raw")
                    continue
                }
                if (resolved.delete()) {
                    deleted.add(raw)
                    if (notifyMediaStore) {
                        removeFromMediaStore(resolved.absolutePath)
                    }
                } else {
                    errors.add("Không thể xoá tệp: $raw")
                }
            } catch (e: Throwable) {
                errors.add("$raw: ${e.message}")
            }
        }

        if (notifyMediaStore && deleted.isNotEmpty()) {
            try {
                val absolutePaths = deleted.map { toDevicePath(it, rootPath) }.toTypedArray()
                MediaScannerConnection.scanFile(activity, absolutePaths, null, null)
            } catch (_: Throwable) {
                // Best-effort MediaStore refresh
            }
        }

        return mapOf("deleted" to deleted, "errors" to errors)
    }

    private fun removeFromMediaStore(absolutePath: String) {
        try {
            activity.contentResolver.delete(
                MediaStore.Files.getContentUri("external"),
                "${MediaStore.MediaColumns.DATA} = ?",
                arrayOf(absolutePath),
            )
        } catch (_: Throwable) {
            // Ignored on scoped/non-indexed paths
        }
    }

    private fun deleteEmptyDirs(dirs: List<String>): Map<String, List<String>> {
        val deleted = ArrayList<String>()
        val errors = ArrayList<String>()
        val rootPath = Environment.getExternalStorageDirectory().absolutePath.trimEnd('/')
        val sorted = dirs.distinct().sortedByDescending { it.length }

        for (raw in sorted) {
            val resolved = resolveAllowedFile(raw, rootPath)
            if (resolved == null) {
                errors.add("Thư mục được bảo vệ: $raw")
                continue
            }
            try {
                if (!resolved.exists()) {
                    deleted.add(raw)
                    continue
                }
                if (!resolved.isDirectory) continue
                val children = resolved.list()
                if (children != null && children.isEmpty()) {
                    if (resolved.delete()) {
                        deleted.add(raw)
                    } else {
                        errors.add("Không thể xoá thư mục rỗng: $raw")
                    }
                }
            } catch (e: Throwable) {
                errors.add("$raw: ${e.message}")
            }
        }

        return mapOf("deleted" to deleted, "errors" to errors)
    }

    private fun hashFiles(paths: List<String>): Map<String, String> {
        val hashes = HashMap<String, String>(paths.size)
        val rootPath = Environment.getExternalStorageDirectory().absolutePath.trimEnd('/')
        val buffer = ByteArray(64 * 1024)

        for (raw in paths) {
            val file = resolveAllowedFile(raw, rootPath) ?: continue
            if (!file.exists() || !file.isFile || !file.canRead()) continue
            try {
                val md = MessageDigest.getInstance("MD5")
                FileInputStream(file).use { input ->
                    while (true) {
                        val read = input.read(buffer)
                        if (read <= 0) break
                        md.update(buffer, 0, read)
                    }
                }
                val digest = md.digest().joinToString("") { "%02x".format(it) }
                hashes[raw] = digest
            } catch (_: Throwable) {
                // Skip unreadable file
            }
        }
        return hashes
    }

    private fun backupAppApks(packageName: String, destDir: String): List<String> {
        val pm = activity.packageManager
        val appInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            pm.getApplicationInfo(packageName, PackageManager.ApplicationInfoFlags.of(0))
        } else {
            @Suppress("DEPRECATION")
            pm.getApplicationInfo(packageName, 0)
        }
        val sources = ArrayList<String>()
        if (!appInfo.sourceDir.isNullOrEmpty()) sources.add(appInfo.sourceDir)
        appInfo.splitSourceDirs?.forEach { if (it.isNotEmpty()) sources.add(it) }
        if (sources.isEmpty()) {
            throw IllegalStateException("Không tìm thấy APK cho $packageName")
        }

        val targetBase = if (destDir.isNotEmpty()) {
            File(destDir)
        } else {
            File(
                Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS),
                "AMC_Backup/APKs/$packageName",
            )
        }
        if (!targetBase.exists()) targetBase.mkdirs()

        val written = ArrayList<String>(sources.size)
        for ((index, srcPath) in sources.withIndex()) {
            val src = File(srcPath)
            if (!src.exists()) continue
            val name = if (sources.size == 1) {
                "$packageName.apk"
            } else {
                "${packageName}_${index}_${src.name}"
            }
            val dst = File(targetBase, name)
            src.copyTo(dst, overwrite = true)
            written.add(dst.absolutePath)
        }
        return written
    }

    private fun generateVideoThumbnail(videoPath: String, destPath: String): String? {
        val rootPath = Environment.getExternalStorageDirectory().absolutePath.trimEnd('/')
        val actualPath = toDevicePath(videoPath, rootPath)
        val videoFile = File(actualPath)
        if (!videoFile.exists() || !videoFile.isFile) return null

        val destFile = File(destPath)
        destFile.parentFile?.mkdirs()

        val retriever = MediaMetadataRetriever()
        return try {
            retriever.setDataSource(actualPath)
            val bitmap = retriever.getFrameAtTime(
                1_000_000L,
                MediaMetadataRetriever.OPTION_CLOSEST_SYNC,
            ) ?: retriever.getFrameAtTime(0L)
            if (bitmap == null) return null
            val scaled = scaleBitmapMax(bitmap, 480)
            FileOutputStream(destFile).use { out ->
                scaled.compress(Bitmap.CompressFormat.JPEG, 82, out)
            }
            if (scaled !== bitmap) scaled.recycle()
            bitmap.recycle()
            if (destFile.exists() && destFile.length() > 0) destFile.absolutePath else null
        } catch (_: Throwable) {
            null
        } finally {
            try {
                retriever.release()
            } catch (_: Throwable) {
            }
        }
    }

    private fun scaleBitmapMax(source: Bitmap, maxDim: Int): Bitmap {
        val w = source.width
        val h = source.height
        if (w <= maxDim && h <= maxDim) return source
        val scale = maxDim.toFloat() / maxOf(w, h).toFloat()
        return Bitmap.createScaledBitmap(
            source,
            (w * scale).toInt().coerceAtLeast(1),
            (h * scale).toInt().coerceAtLeast(1),
            true,
        )
    }

    private fun normalizeToCanonicalRoot(path: String, deviceRoot: String): String {
        if (path == deviceRoot) return CANONICAL_ROOT
        val prefix = "$deviceRoot/"
        return if (path.startsWith(prefix)) {
            "$CANONICAL_ROOT/${path.substring(prefix.length)}"
        } else {
            path
        }
    }

    private fun toDevicePath(path: String, deviceRoot: String): String {
        if (path == CANONICAL_ROOT) return deviceRoot
        val prefix = "$CANONICAL_ROOT/"
        return if (path.startsWith(prefix)) {
            "$deviceRoot/${path.substring(prefix.length)}"
        } else {
            path
        }
    }

    private fun resolveAllowedFile(rawPath: String, deviceRoot: String): File? {
        if (rawPath.isBlank() ||
            rawPath.contains('\u0000') ||
            rawPath.contains('\n') ||
            rawPath.contains('\r')
        ) {
            return null
        }
        val mapped = toDevicePath(rawPath.trim(), deviceRoot)
        val file = File(mapped)
        val canonicalRoot = try {
            File(deviceRoot).canonicalPath.trimEnd('/')
        } catch (_: Throwable) {
            return null
        }
        val canonicalFile = try {
            file.canonicalPath
        } catch (_: Throwable) {
            return null
        }
        if (!canonicalFile.startsWith("$canonicalRoot/")) return null
        val norm = normalizeToCanonicalRoot(canonicalFile, canonicalRoot)
        if (PROTECTED_DIRS.contains(norm)) return null
        return file
    }

    companion object {
        const val CHANNEL_NAME = "amc/local_cleaner"
        private const val STORAGE_PERMISSION_REQUEST = 4208
        private const val MAX_SCAN_DEPTH = 14
        private const val CANONICAL_ROOT = "/storage/emulated/0"

        private val PROTECTED_DIRS = setOf(
            CANONICAL_ROOT,
            "$CANONICAL_ROOT/DCIM",
            "$CANONICAL_ROOT/DCIM/Camera",
            "$CANONICAL_ROOT/Pictures",
            "$CANONICAL_ROOT/Movies",
            "$CANONICAL_ROOT/Download",
            "$CANONICAL_ROOT/Documents",
            "$CANONICAL_ROOT/Music",
            "$CANONICAL_ROOT/Android",
            "$CANONICAL_ROOT/Android/data",
            "$CANONICAL_ROOT/Android/obb",
            "$CANONICAL_ROOT/Android/media",
            "$CANONICAL_ROOT/Alarms",
            "$CANONICAL_ROOT/Ringtones",
            "$CANONICAL_ROOT/Notifications",
            "$CANONICAL_ROOT/Podcasts",
            "$CANONICAL_ROOT/Audiobooks",
            "$CANONICAL_ROOT/Recordings",
        )
    }
}
