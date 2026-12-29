import 'dart:io';

import 'package:path/path.dart' as p;

class JavaTools {
  const JavaTools({required this.java, required this.keytool});

  final String java;
  final String keytool;

  static JavaTools locate({Map<String, String>? environment}) {
    final env = environment ?? Platform.environment;
    final extension = Platform.isWindows ? '.exe' : '';
    final homes = [
      env['JAVA_HOME'],
      if (Platform.isWindows) ...[
        r'C:\Program Files\Android\Android Studio\jbr',
        p.join(env['LOCALAPPDATA'] ?? '', 'Programs', 'Android Studio', 'jbr'),
      ],
      if (Platform.isMacOS) ...[
        '/Applications/Android Studio.app/Contents/jbr/Contents/Home',
        // Finder may expose only Apple's Java launcher, even with Homebrew installed.
        for (final prefix in ['/opt/homebrew', '/usr/local'])
          for (final formula in ['openjdk@21', 'openjdk@17', 'openjdk'])
            p.join(prefix, 'opt', formula, 'libexec/openjdk.jdk/Contents/Home'),
      ],
    ];
    for (final candidate in homes) {
      final home = candidate?.trim();
      if (home == null || home.isEmpty) continue;
      final java = p.join(home, 'bin', 'java$extension');
      final keytool = p.join(home, 'bin', 'keytool$extension');
      if (File(java).existsSync() && File(keytool).existsSync()) {
        return JavaTools(java: java, keytool: keytool);
      }
    }
    return const JavaTools(java: 'java', keytool: 'keytool');
  }
}
