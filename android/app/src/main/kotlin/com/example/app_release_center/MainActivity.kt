package com.example.app_release_center

import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine

// FlutterFragmentActivity, not FlutterActivity: local_auth shows the system
// biometric prompt through AndroidX BiometricPrompt, which needs a
// FragmentActivity host. On a plain FlutterActivity the prompt never appears
// and authentication fails with no_fragment_activity.
class MainActivity : FlutterFragmentActivity() {
    private var localCleanerPlugin: AndroidLocalCleanerPlugin? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        localCleanerPlugin = AndroidLocalCleanerPlugin(this).also {
            it.attach(flutterEngine.dartExecutor.binaryMessenger)
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        localCleanerPlugin?.detach()
        localCleanerPlugin = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        localCleanerPlugin?.onRequestPermissionsResult(requestCode, grantResults)
    }
}
