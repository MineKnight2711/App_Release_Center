import 'dart:io';

import 'package:app_management_center/app/services/gemini_env_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tempRoot;
  late Directory appSupportDir;
  late Directory devCwdDir;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('amc_gemini_env_test_');
    appSupportDir = await Directory(p.join(tempRoot.path, 'support')).create();
    devCwdDir = await Directory(p.join(tempRoot.path, 'dev_cwd')).create();
  });

  tearDown(() async {
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  test(
    'saves and reads GEMINI_API_KEY in Application Support when CWD is read-only / (packaged macOS app)',
    () async {
      final service = GeminiEnvService(
        supportDirectoryProvider: () async => appSupportDir,
        currentDirectoryProvider: () => Directory('/'),
      );

      await service.saveApiKey('AIzaTestPackagedAppKey123');

      final savedFile = File(p.join(appSupportDir.path, '.env'));
      expect(await savedFile.exists(), isTrue);
      expect(await service.readApiKey(), 'AIzaTestPackagedAppKey123');
    },
  );

  test(
    'falls back to reading dev workspace .env and seeds existing keys into Application Support on write',
    () async {
      final devEnv = File(p.join(devCwdDir.path, '.env'));
      await devEnv.writeAsString(
        'ARC_RESOURCE_EXPORT_KEY=existing_export_key\nGEMINI_API_KEY=old_dev_key\n',
      );

      final service = GeminiEnvService(
        supportDirectoryProvider: () async => appSupportDir,
        currentDirectoryProvider: () => devCwdDir,
      );

      // Reads fallback key before any write.
      expect(await service.readApiKey(), 'old_dev_key');
      expect(
        await service.readValue('ARC_RESOURCE_EXPORT_KEY'),
        'existing_export_key',
      );

      // Saving a new Gemini API key writes to App Support and preserves prior keys.
      await service.saveApiKey('new_saved_key');
      expect(await service.readApiKey(), 'new_saved_key');
      expect(
        await service.readValue('ARC_RESOURCE_EXPORT_KEY'),
        'existing_export_key',
      );
      expect(
        await File(p.join(appSupportDir.path, '.env')).readAsString(),
        contains('ARC_RESOURCE_EXPORT_KEY=existing_export_key'),
      );
    },
  );

  test('explicit rootDirectory continues writing directly to that directory', () async {
    final service = GeminiEnvService(rootDirectory: devCwdDir);
    await service.saveApiKey('explicit_key');
    expect(
      await File(p.join(devCwdDir.path, '.env')).readAsString(),
      contains('GEMINI_API_KEY=explicit_key'),
    );
  });
}
