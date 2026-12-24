part of '../../home_view.dart';

class _TelegramReleaseOptions extends StatefulWidget {
  const _TelegramReleaseOptions();

  @override
  State<_TelegramReleaseOptions> createState() =>
      _TelegramReleaseOptionsState();
}

class _TelegramReleaseOptionsState extends State<_TelegramReleaseOptions> {
  bool? _showConfigOverride;

  HomeController get controller => Get.find<HomeController>();

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final isTelegramBusy = controller.isSendingTelegram.value;
      final isBusy =
          controller.isGeneratingReleaseNotes.value ||
          isTelegramBusy ||
          controller.isConnectingGoogleDrive.value ||
          controller.isTestingGoogleDrive.value ||
          controller.isUploadingGoogleDriveApk.value ||
          controller.runner.isBusy;
      final hasTelegramConfiguration =
          controller.hasTelegramBotToken.value &&
          controller.hasTelegramChatId.value;
      final showConfig = _showConfigOverride ?? !hasTelegramConfiguration;
      final canSendNow =
          hasTelegramConfiguration &&
          controller.hasTelegramReleaseContext.value &&
          controller.hasReleaseNoteText.value &&
          !isBusy;

      return _HudCardShell(
        active: isTelegramBusy,
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: _PanelTitle(
                    icon: Icons.send_outlined,
                    title: 'Telegram',
                  ),
                ),
                _MetaChip(
                  icon: hasTelegramConfiguration
                      ? Icons.check_circle_outline
                      : Icons.forum_outlined,
                  label: hasTelegramConfiguration
                      ? tr('common.configured')
                      : tr('common.not_configured'),
                  highlighted: hasTelegramConfiguration,
                ),
              ],
            ),
            const SizedBox(height: 6),
            Tooltip(
              message: trBi(
                'Tự gửi release note và APK sau khi deploy.',
                'Auto-send release notes and APK after deploy.',
              ),
              child: SwitchListTile.adaptive(
                dense: true,
                value: controller.telegramReleaseSettings.value.autoSendEnabled,
                onChanged: isBusy ? null : controller.setTelegramAutoSendEnabled,
                contentPadding: EdgeInsets.zero,
                title: Text(tr('options.telegram_auto_send')),
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilledButton.tonalIcon(
                  onPressed: canSendNow
                      ? controller.sendCurrentReleaseNoteToTelegram
                      : null,
                  icon: isTelegramBusy
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.send_outlined, size: 17),
                  label: Text(tr('options.telegram_send_now')),
                ),
                OutlinedButton.icon(
                  onPressed: hasTelegramConfiguration && !isBusy
                      ? controller.testTelegramConfiguration
                      : null,
                  icon: const Icon(Icons.wifi_tethering_outlined, size: 17),
                  label: Text(tr('common.test')),
                ),
                TextButton.icon(
                  key: const Key('toggle-telegram-config-accordion'),
                  onPressed: () =>
                      setState(() => _showConfigOverride = !showConfig),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  icon: Icon(
                    showConfig
                        ? Icons.expand_less_rounded
                        : Icons.settings_outlined,
                    size: 16,
                  ),
                  label: Text(
                    showConfig
                        ? tr('options.telegram_hide_bot')
                        : tr('options.telegram_show_bot'),
                  ),
                ),
              ],
            ),
            if (showConfig) ...[
              const Divider(height: 18),
              TextField(
                controller: controller.telegramBotTokenController,
                obscureText: true,
                enableSuggestions: false,
                autocorrect: false,
                enabled: !isBusy,
                style: AppCyberTheme.dataTextStyle(
                  size: 11.5,
                  color: AppCyberTheme.textPrimary,
                ),
                decoration: const InputDecoration(
                  labelText: 'Telegram bot token',
                  prefixIcon: Icon(Icons.smart_toy_outlined),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: controller.telegramChatIdController,
                enabled: !isBusy,
                enableSuggestions: false,
                autocorrect: false,
                style: AppCyberTheme.dataTextStyle(
                  size: 11.5,
                  color: AppCyberTheme.textPrimary,
                ),
                decoration: const InputDecoration(
                  labelText: 'Telegram chat ID',
                  hintText: '-1001234567890 or @group_username',
                  prefixIcon: Icon(Icons.forum_outlined),
                ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.icon(
                  onPressed: !isBusy
                      ? controller.saveTelegramConfiguration
                      : null,
                  icon: const Icon(Icons.save_outlined, size: 17),
                  label: const Text('Lưu cấu hình'),
                ),
              ),
            ],
            if (controller.telegramReleaseStatus.value.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                controller.telegramReleaseStatus.value,
                style: AppCyberTheme.dataTextStyle(
                  size: 10.6,
                  color: AppCyberTheme.textMuted,
                  weight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
      );
    });
  }
}

class _InstallerTelegramOptions extends GetView<HomeController> {
  const _InstallerTelegramOptions();

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final isInstallerBusy = controller.isBuildingInstaller.value;
      final isBusy =
          controller.isGeneratingReleaseNotes.value ||
          controller.isSendingTelegram.value ||
          isInstallerBusy ||
          controller.isConnectingGoogleDrive.value ||
          controller.isTestingGoogleDrive.value ||
          controller.isUploadingGoogleDriveApk.value ||
          controller.runner.isBusy;
      final hasTelegramConfiguration =
          controller.hasTelegramBotToken.value &&
          controller.hasTelegramChatId.value;
      final hasDriveConfiguration =
          controller.hasGoogleDriveOAuthClientId.value &&
          controller.hasGoogleDriveCredentials.value;
      final isWindowsSupported =
          controller.releaseInstallerArtifacts.isWindowsSupported;
      final hasInstallerProject =
          controller.hasSelectedAppManagementCenterProject;
      final canBuild =
          isWindowsSupported &&
          hasInstallerProject &&
          hasTelegramConfiguration &&
          !isBusy;

      return KeyedSubtree(
        key: const Key('installer-telegram-options'),
        child: _HudCardShell(
          active: isInstallerBusy,
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: _PanelTitle(
                      icon: Icons.install_desktop_outlined,
                      title: 'Bộ cài Windows',
                    ),
                  ),
                  _MetaChip(
                    icon: hasDriveConfiguration
                        ? Icons.cloud_done_outlined
                        : Icons.cloud_off_outlined,
                    label: hasDriveConfiguration ? 'Drive bật' : 'Drive tắt',
                    highlighted: hasDriveConfiguration,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  _MetaChip(
                    icon: isWindowsSupported
                        ? Icons.check_circle_outline
                        : Icons.block_outlined,
                    label: isWindowsSupported ? 'Windows' : 'Chỉ trên Windows',
                    highlighted: isWindowsSupported,
                  ),
                  _MetaChip(
                    icon: hasInstallerProject
                        ? Icons.inventory_2_outlined
                        : Icons.folder_off_outlined,
                    label: hasInstallerProject ? 'ARC repo' : 'Chọn repo ARC',
                    highlighted: hasInstallerProject,
                  ),
                  _MetaChip(
                    icon: hasTelegramConfiguration
                        ? Icons.forum_outlined
                        : Icons.sms_failed_outlined,
                    label: hasTelegramConfiguration
                        ? 'Telegram sẵn sàng'
                        : 'Thiếu Telegram',
                    highlighted: hasTelegramConfiguration,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  key: const Key('build-send-installer'),
                  onPressed: canBuild
                      ? controller.buildAndSendWindowsInstallerToTelegram
                      : null,
                  icon: isInstallerBusy
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.send_to_mobile_outlined, size: 17),
                  label: const Text('Build/Gửi bộ cài'),
                ),
              ),
              if (controller.installerDeliveryStatus.value.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  controller.installerDeliveryStatus.value,
                  style: AppCyberTheme.dataTextStyle(
                    size: 10.6,
                    color: AppCyberTheme.textMuted,
                    weight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    });
  }
}
