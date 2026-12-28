part of '../../home_view.dart';

class _ReleaseOptions extends GetView<HomeController> {
  const _ReleaseOptions();

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      AppLocaleService.currentLanguage;
      final project = controller.project.value;
      final hasPlayTools = project?.hasPlayReleaseTools ?? false;

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (hasPlayTools) ...[
            const _PlayUploadOptions(),
            const SizedBox(height: 10),
            const _AiReleaseNotesOptions(),
            const SizedBox(height: 10),
            const _ReleaseAutoHealOptions(),
            const SizedBox(height: 10),
            const _IosExportComplianceOptions(),
            const SizedBox(height: 10),
            _PlayImageOptions(project: project!),
            const SizedBox(height: 10),
            const _GoogleDriveFallbackOptions(),
            const Divider(height: 24),
          ],
          if (!hasPlayTools) ...[
            const _ReleaseAutoHealOptions(),
            const SizedBox(height: 10),
            const _IosExportComplianceOptions(),
            const SizedBox(height: 10),
            _HudCardShell(
              padding: const EdgeInsets.all(10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.info_outline, size: 17),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      tr('options.release_no_tools'),
                      style: AppCyberTheme.dataTextStyle(
                        size: 10.8,
                        color: AppCyberTheme.textMuted,
                        weight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
          const _CustomScriptArguments(),
          const _ShutdownAfterDeployOption(),
        ],
      );
    });
  }
}

class _ShutdownAfterDeployOption extends GetView<HomeController> {
  const _ShutdownAfterDeployOption();

  @override
  Widget build(BuildContext context) {
    if (!controller.machineShutdown.isSupported) return const SizedBox.shrink();
    return Obx(
      () => Tooltip(
        message: 'Chỉ tắt máy khi toàn bộ deploy thành công.',
        child: CheckboxListTile(
          dense: true,
          value: controller.shutdownAfterDeploy.value,
          onChanged: (value) =>
              controller.shutdownAfterDeploy.value = value ?? false,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: Text(tr('options.shutdown_after_deploy')),
        ),
      ),
    );
  }
}

class _PlayUploadOptions extends GetView<HomeController> {
  const _PlayUploadOptions();

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final isSkipped =
          controller.playUploadChoice.value == PlayUploadChoice.skip;
      final isGenerating = controller.isGeneratingReleaseNotes.value;
      final canQuickGenerate =
          controller.project.value != null &&
          (controller.hasGeminiApiKey.value ||
              controller.releaseNotesGenerator.hasFallbackModel) &&
          !controller.runner.isBusy &&
          !isGenerating;

      return _HudCardShell(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr('options.play_upload'),
              style: Theme.of(context).textTheme.labelLarge,
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<PlayUploadChoice>(
                showSelectedIcon: false,
                style: ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  padding: WidgetStateProperty.all(
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                  ),
                  backgroundColor: WidgetStateProperty.resolveWith((states) {
                    if (states.contains(WidgetState.selected)) {
                      return AppCyberTheme.palette.accent.withValues(
                        alpha: 0.22,
                      );
                    }
                    return Colors.transparent;
                  }),
                  foregroundColor: WidgetStateProperty.resolveWith((states) {
                    if (states.contains(WidgetState.selected)) {
                      return AppCyberTheme.palette.accent;
                    }
                    return AppCyberTheme.textMuted;
                  }),
                  side: WidgetStateProperty.all(
                    BorderSide(color: AppCyberTheme.palette.line),
                  ),
                ),
                segments: [
                  ButtonSegment(
                    value: PlayUploadChoice.ask,
                    icon: const Icon(Icons.help_outline, size: 15),
                    label: Text(
                      tr('options.play_ask'),
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  ButtonSegment(
                    value: PlayUploadChoice.upload,
                    icon: const Icon(Icons.cloud_upload_outlined, size: 15),
                    label: Text(
                      tr('options.play_upload_now'),
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  ButtonSegment(
                    value: PlayUploadChoice.skip,
                    icon: const Icon(Icons.block_outlined, size: 15),
                    label: Text(
                      tr('options.play_skip'),
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
                selected: {controller.playUploadChoice.value},
                onSelectionChanged: (selected) {
                  controller.playUploadChoice.value = selected.first;
                },
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Text(
                    tr('options.release_note'),
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                ),
                TextButton.icon(
                  key: const Key('quick-generate-release-notes'),
                  onPressed: canQuickGenerate
                      ? controller.generateReleaseNotes
                      : null,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                  ),
                  icon: isGenerating
                      ? const SizedBox(
                          width: 13,
                          height: 13,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.auto_awesome_outlined, size: 15),
                  label: Text(
                    isGenerating
                        ? tr('options.generating')
                        : tr('options.generate_ai'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            AnimatedOpacity(
              opacity: isSkipped ? 0.55 : 1,
              duration: const Duration(milliseconds: 160),
              child: TextField(
                controller: controller.releaseNotesController,
                enabled: !isSkipped,
                minLines: 3,
                maxLines: 5,
                style: AppCyberTheme.dataTextStyle(
                  size: 11.5,
                  color: AppCyberTheme.textPrimary,
                ),
                decoration: InputDecoration(
                  hintText: tr('options.release_note_hint'),
                  alignLabelWithHint: true,
                ),
              ),
            ),
          ],
        ),
      );
    });
  }
}

class _PlayImageOptions extends GetView<HomeController> {
  const _PlayImageOptions({required this.project});

  final ReleaseProject project;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      return _HudCardShell(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Tooltip(
              message: 'Gồm icon, feature graphic và ảnh chụp màn hình.',
              child: CheckboxListTile(
                dense: true,
                value: controller.uploadPlayListingImages.value,
                onChanged:
                    controller.playUploadChoice.value != PlayUploadChoice.skip
                    ? (value) {
                        controller.uploadPlayListingImages.value =
                            value ?? true;
                      }
                    : null,
                contentPadding: EdgeInsets.zero,
                title: Text(tr('options.upload_play_images')),
                controlAffinity: ListTileControlAffinity.leading,
              ),
            ),
            if (project.imageValidator != null) ...[
              CheckboxListTile(
                dense: true,
                value: controller.validatePlayImages.value,
                onChanged:
                    controller.playUploadChoice.value !=
                            PlayUploadChoice.skip &&
                        controller.uploadPlayListingImages.value
                    ? (value) {
                        controller.validatePlayImages.value = value ?? true;
                      }
                    : null,
                contentPadding: EdgeInsets.zero,
                title: Text(tr('options.validate_play_images')),
                controlAffinity: ListTileControlAffinity.leading,
              ),
              const SizedBox(height: 4),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: controller.runner.isBusy
                      ? null
                      : controller.validateImages,
                  icon: const Icon(Icons.image_search_outlined, size: 17),
                  label: Text(tr('options.check_images')),
                ),
              ),
              const SizedBox(height: 4),
            ],
          ],
        ),
      );
    });
  }
}

class _CustomScriptArguments extends GetView<HomeController> {
  const _CustomScriptArguments();

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller.customArgsController,
      style: AppCyberTheme.dataTextStyle(
        size: 11.5,
        color: AppCyberTheme.textPrimary,
      ),
      decoration: InputDecoration(
        labelText: tr('options.custom_script_args'),
        prefixIcon: const Icon(Icons.code_outlined),
      ),
    );
  }
}

class _AiReleaseNotesOptions extends StatefulWidget {
  const _AiReleaseNotesOptions();

  @override
  State<_AiReleaseNotesOptions> createState() => _AiReleaseNotesOptionsState();
}

class _AiReleaseNotesOptionsState extends State<_AiReleaseNotesOptions> {
  bool? _expandedOverride;

  HomeController get controller => Get.find<HomeController>();

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final hasKey = controller.hasGeminiApiKey.value;
      final expanded = _expandedOverride ?? !hasKey;
      final isGenerating = controller.isGeneratingReleaseNotes.value;
      final isBusy =
          isGenerating ||
          controller.isSendingTelegram.value ||
          controller.isConnectingGoogleDrive.value ||
          controller.isTestingGoogleDrive.value ||
          controller.isUploadingGoogleDriveApk.value ||
          controller.runner.isBusy;
      final canSave = hasKey && !isBusy;
      final canGenerate =
          controller.project.value != null &&
          (hasKey || controller.releaseNotesGenerator.hasFallbackModel) &&
          !controller.runner.isBusy &&
          !isBusy;

      return _HudCardShell(
        active: isBusy,
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _OptionsAccordionHeader(
              key: const Key('toggle-ai-config-accordion'),
              icon: Icons.auto_awesome_outlined,
              title: 'Gemini AI',
              expanded: expanded,
              statusIcon: hasKey
                  ? Icons.check_circle_outline
                  : Icons.key_outlined,
              statusLabel: hasKey ? 'Đã có key' : 'Chưa có key',
              statusHighlighted: hasKey,
              onToggle: () => setState(() => _expandedOverride = !expanded),
            ),
            if (expanded) ...[
              const SizedBox(height: 10),
              TextField(
                controller: controller.geminiApiKeyController,
                obscureText: true,
                enableSuggestions: false,
                autocorrect: false,
                style: AppCyberTheme.dataTextStyle(
                  size: 11.5,
                  color: AppCyberTheme.textPrimary,
                ),
                decoration: const InputDecoration(
                  labelText: 'Gemini API key',
                  prefixIcon: Icon(Icons.key_outlined),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: controller.releaseNotePromptController,
                minLines: 3,
                maxLines: 5,
                style: AppCyberTheme.dataTextStyle(
                  size: 11.3,
                  color: AppCyberTheme.textPrimary,
                ),
                decoration: const InputDecoration(
                  labelText: 'Prompt tuỳ chỉnh',
                  alignLabelWithHint: true,
                  prefixIcon: Icon(Icons.edit_note_outlined),
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: canSave ? controller.saveGeminiApiKey : null,
                    icon: const Icon(Icons.save_outlined),
                    label: const Text('Lưu API key'),
                  ),
                  FilledButton.icon(
                    onPressed: canGenerate
                        ? controller.generateReleaseNotes
                        : null,
                    icon: isGenerating
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.auto_awesome_outlined),
                    label: const Text('Tạo'),
                  ),
                ],
              ),
            ],
            if (controller.releaseNoteAiStatus.value.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                controller.releaseNoteAiStatus.value,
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

class _GoogleDriveFallbackOptions extends StatefulWidget {
  const _GoogleDriveFallbackOptions();

  @override
  State<_GoogleDriveFallbackOptions> createState() =>
      _GoogleDriveFallbackOptionsState();
}

class _GoogleDriveFallbackOptionsState
    extends State<_GoogleDriveFallbackOptions> {
  bool? _showOAuthOverride;

  HomeController get controller => Get.find<HomeController>();

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final settings = controller.googleDriveReleaseSettings.value;
      final isDriveBusy =
          controller.isConnectingGoogleDrive.value ||
          controller.isTestingGoogleDrive.value ||
          controller.isUploadingGoogleDriveApk.value;
      final isBusy =
          controller.isGeneratingReleaseNotes.value ||
          controller.isSendingTelegram.value ||
          isDriveBusy ||
          controller.runner.isBusy;
      final hasTelegramConfiguration =
          controller.hasTelegramBotToken.value &&
          controller.hasTelegramChatId.value;
      final hasDriveConfiguration =
          controller.hasGoogleDriveOAuthClientId.value &&
          controller.hasGoogleDriveCredentials.value;
      final showOAuth = _showOAuthOverride ?? false;
      final canToggleDriveFallback =
          !isBusy &&
          (!settings.useDriveFallbackEnabled ||
              (hasTelegramConfiguration && hasDriveConfiguration));
      final canToggleDriveTelegramLink =
          !isBusy &&
          (!settings.sendApkLinkToTelegramEnabled ||
              (hasTelegramConfiguration && hasDriveConfiguration));
      final canUploadApkToDrive =
          controller.project.value != null && hasDriveConfiguration && !isBusy;

      return _HudCardShell(
        active: isDriveBusy,
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.cloud_sync_outlined, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    tr('options.drive_title'),
                    style: AppCyberTheme.dataTextStyle(
                      size: 11.8,
                      color: AppCyberTheme.textPrimary,
                      weight: FontWeight.w700,
                    ),
                  ),
                ),
                _MetaChip(
                  icon: controller.hasGoogleDriveCredentials.value
                      ? Icons.check_circle_outline
                      : Icons.link_off_outlined,
                  label: controller.hasGoogleDriveCredentials.value
                      ? tr('common.connected')
                      : tr('common.disconnected'),
                  highlighted: controller.hasGoogleDriveCredentials.value,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Tooltip(
              message: trBi(
                'APK lớn hơn 50 MB sẽ upload lên Drive rồi gửi link.',
                'APKs over 50 MB are uploaded to Drive and shared via link.',
              ),
              child: SwitchListTile.adaptive(
                dense: true,
                value: settings.useDriveFallbackEnabled,
                onChanged: canToggleDriveFallback
                    ? controller.setGoogleDriveFallbackEnabled
                    : null,
                contentPadding: EdgeInsets.zero,
                title: Text(tr('options.drive_fallback')),
              ),
            ),
            Tooltip(
              message: trBi(
                'Tự gửi link APK trên Drive qua Telegram sau deploy.',
                'Send Google Drive APK link to Telegram after deploy.',
              ),
              child: SwitchListTile.adaptive(
                dense: true,
                value: settings.sendApkLinkToTelegramEnabled,
                onChanged: canToggleDriveTelegramLink
                    ? controller.setGoogleDriveApkLinkTelegramEnabled
                    : null,
                contentPadding: EdgeInsets.zero,
                title: Text(tr('options.drive_send_telegram')),
              ),
            ),
            CheckboxListTile(
              dense: true,
              value: settings.includeReleaseNotesInTelegramLink,
              onChanged: !isBusy && settings.sendApkLinkToTelegramEnabled
                  ? (value) => controller
                        .setGoogleDriveLinkReleaseNotesIncluded(value ?? false)
                  : null,
              contentPadding: EdgeInsets.zero,
              title: Text(tr('options.drive_include_notes')),
              controlAffinity: ListTileControlAffinity.leading,
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: canUploadApkToDrive
                      ? controller.buildOrUploadReleaseApkToGoogleDrive
                      : null,
                  icon: controller.isUploadingGoogleDriveApk.value
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.cloud_upload_outlined, size: 17),
                  label: const Text('Build/Upload APK'),
                ),
                TextButton.icon(
                  key: const Key('toggle-drive-oauth-accordion'),
                  onPressed: () =>
                      setState(() => _showOAuthOverride = !showOAuth),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  icon: Icon(
                    showOAuth
                        ? Icons.expand_less_rounded
                        : Icons.settings_outlined,
                    size: 16,
                  ),
                  label: Text(
                    showOAuth ? 'Ẩn cấu hình OAuth' : 'Cấu hình OAuth',
                  ),
                ),
              ],
            ),
            if (showOAuth) ...[
              const Divider(height: 18),
              TextField(
                controller: controller.googleDriveOAuthClientIdController,
                enabled: !isBusy,
                enableSuggestions: false,
                autocorrect: false,
                style: AppCyberTheme.dataTextStyle(
                  size: 11.5,
                  color: AppCyberTheme.textPrimary,
                ),
                decoration: const InputDecoration(
                  labelText: 'Google OAuth Client ID',
                  prefixIcon: Icon(Icons.key_outlined),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: controller.googleDriveOAuthClientSecretController,
                obscureText: true,
                enabled: !isBusy,
                enableSuggestions: false,
                autocorrect: false,
                style: AppCyberTheme.dataTextStyle(
                  size: 11.5,
                  color: AppCyberTheme.textPrimary,
                ),
                decoration: const InputDecoration(
                  labelText: 'Client Secret (tuỳ chọn)',
                  prefixIcon: Icon(Icons.password_outlined),
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: !isBusy
                        ? controller.saveGoogleDriveConfiguration
                        : null,
                    icon: const Icon(Icons.save_outlined),
                    label: const Text('Lưu Drive'),
                  ),
                  FilledButton.tonalIcon(
                    onPressed:
                        controller.hasGoogleDriveOAuthClientId.value && !isBusy
                        ? controller.connectGoogleDrive
                        : null,
                    icon: controller.isConnectingGoogleDrive.value
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.link_outlined),
                    label: const Text('Kết nối Drive'),
                  ),
                  OutlinedButton.icon(
                    onPressed: hasDriveConfiguration && !isBusy
                        ? controller.testGoogleDriveConnection
                        : null,
                    icon: controller.isTestingGoogleDrive.value
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.wifi_tethering_outlined),
                    label: const Text('Thử Drive'),
                  ),
                  OutlinedButton.icon(
                    onPressed:
                        controller.hasGoogleDriveCredentials.value && !isBusy
                        ? controller.disconnectGoogleDrive
                        : null,
                    icon: const Icon(Icons.link_off_outlined),
                    label: const Text('Ngắt kết nối'),
                  ),
                ],
              ),
            ],
            if (controller.googleDriveReleaseStatus.value.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                controller.googleDriveReleaseStatus.value,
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

class _ReleaseAutoHealOptions extends StatefulWidget {
  const _ReleaseAutoHealOptions();

  @override
  State<_ReleaseAutoHealOptions> createState() =>
      _ReleaseAutoHealOptionsState();
}

class _ReleaseAutoHealOptionsState extends State<_ReleaseAutoHealOptions> {
  bool _expanded = false;
  List<CliAgentAvailability>? _cliAvailability;
  bool _probingClis = false;

  HomeController get controller => Get.find<HomeController>();

  Future<void> _probeClis() async {
    if (_probingClis) return;
    setState(() => _probingClis = true);
    try {
      final detected = await CliAgentReleaseFixProvider.detectInstalledClis();
      if (mounted) setState(() => _cliAvailability = detected);
    } finally {
      if (mounted) setState(() => _probingClis = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final healer = controller.releaseHealer;
    if (healer == null) return const SizedBox.shrink();

    return Obx(() {
      final cfg = healer.settings.value;
      final ledgerCount = healer.ledger.records.length;

      return _HudCardShell(
        active: healer.isHealing.value,
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _OptionsAccordionHeader(
              key: const Key('toggle-auto-heal-accordion'),
              icon: Icons.auto_fix_high_outlined,
              title: trBi('Tự sửa lỗi Release', 'Release Auto-Heal'),
              expanded: _expanded,
              statusIcon: cfg.enabled
                  ? Icons.verified_outlined
                  : Icons.pause_circle_outline,
              statusLabel: cfg.enabled
                  ? cfg.autonomyMode.displayLabel
                  : trBi('Đang tắt', 'Off'),
              statusHighlighted: cfg.enabled,
              onToggle: () {
                setState(() => _expanded = !_expanded);
                if (_expanded && _cliAvailability == null) {
                  unawaited(_probeClis());
                }
              },
            ),
            if (_expanded) ...[
              const SizedBox(height: 8),
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: cfg.enabled,
                title: Text(
                  trBi(
                    'Bật tự sửa & ghi nhận loại lỗi',
                    'Enable self-healing & error ledger',
                  ),
                ),
                subtitle: Text(
                  trBi(
                    'Tự xử lý trùng build, Gradle, Podfile, Fastlane. Luôn loại trừ lỗi quyền store.',
                    'Heals duplicate build, Gradle, Podfile, Fastlane. Always excludes store permissions.',
                  ),
                ),
                onChanged: (v) =>
                    healer.updateSettings(cfg.copyWith(enabled: v)),
              ),
              const SizedBox(height: 6),
              Text(
                trBi('Chế độ tự động (Phân tầng rủi ro)', 'Autonomy mode'),
                style: Theme.of(context).textTheme.labelMedium,
              ),
              const SizedBox(height: 6),
              DropdownButtonFormField<ReleaseHealAutonomyMode>(
                key: const Key('auto-heal-mode-dropdown'),
                initialValue: cfg.autonomyMode,
                isDense: true,
                decoration: const InputDecoration(
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                ),
                items: [
                  for (final mode in ReleaseHealAutonomyMode.values)
                    DropdownMenuItem(
                      value: mode,
                      child: Text(mode.displayLabel),
                    ),
                ],
                onChanged: !cfg.enabled
                    ? null
                    : (mode) {
                        if (mode != null) {
                          healer.updateSettings(
                            cfg.copyWith(autonomyMode: mode),
                          );
                        }
                      },
              ),
              const SizedBox(height: 10),
              Text(
                trBi('Nguồn AI sửa lỗi source (Tier 2)', 'Tier 2 AI Provider'),
                style: Theme.of(context).textTheme.labelMedium,
              ),
              const SizedBox(height: 6),
              DropdownButtonFormField<ReleaseAiFixProviderKind>(
                key: const Key('auto-heal-ai-provider-dropdown'),
                initialValue: cfg.aiProvider,
                isDense: true,
                decoration: const InputDecoration(
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                ),
                items: [
                  for (final kind in ReleaseAiFixProviderKind.values)
                    DropdownMenuItem(
                      value: kind,
                      child: Text(_providerOptionLabel(kind)),
                    ),
                ],
                onChanged: !cfg.enabled
                    ? null
                    : (kind) {
                        if (kind != null) {
                          healer.updateSettings(cfg.copyWith(aiProvider: kind));
                        }
                      },
              ),
              if (_cliAvailability != null) ...[
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final cli in _cliAvailability!)
                      _MetaChip(
                        icon: cli.isInstalled
                            ? Icons.check_circle_outline
                            : Icons.remove_circle_outline,
                        label: '${cli.commandName}: ${cli.isInstalled ? 'OK' : 'chưa có'}',
                        highlighted: cli.isInstalled,
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      trBi(
                        'Số lượt tự sửa tối đa / bước: ${cfg.effectiveMaxRetries}',
                        'Max retries / step: ${cfg.effectiveMaxRetries}',
                      ),
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                  ),
                  SegmentedButton<int>(
                    showSelectedIcon: false,
                    style: const ButtonStyle(
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    segments: const [
                      ButtonSegment(value: 1, label: Text('1')),
                      ButtonSegment(value: 2, label: Text('2')),
                      ButtonSegment(value: 3, label: Text('3')),
                    ],
                    selected: {cfg.effectiveMaxRetries},
                    onSelectionChanged: !cfg.enabled
                        ? null
                        : (s) => healer.updateSettings(
                            cfg.copyWith(maxRetriesPerStep: s.first),
                          ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: cfg.rollbackOnFailedAiRetry,
                onChanged: !cfg.enabled
                    ? null
                    : (v) => healer.updateSettings(
                        cfg.copyWith(rollbackOnFailedAiRetry: v ?? true),
                      ),
                title: Text(
                  trBi(
                    'Tự hoàn tác file nếu retry bản vá AI vẫn lỗi',
                    'Auto-rollback files if AI patch retry fails',
                  ),
                ),
              ),
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: cfg.autoCommitHealedAndroidChanges,
                onChanged: !cfg.enabled
                    ? null
                    : (v) => healer.updateSettings(
                        cfg.copyWith(
                          autoCommitHealedAndroidChanges: v ?? true,
                        ),
                      ),
                title: Text(
                  trBi(
                    'Tự commit & push khi auto-heal sửa version/source Android',
                    'Auto-commit & push healed Android version/source edits',
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    key: const Key('open-release-error-ledger-from-options'),
                    onPressed: () => showReleaseErrorLedger(
                      context,
                      projectPath: controller.project.value?.path,
                    ),
                    icon: const Icon(Icons.troubleshoot_outlined, size: 16),
                    label: Text(
                      trBi(
                        'Mở Sổ lỗi ($ledgerCount)',
                        'Open Error Ledger ($ledgerCount)',
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: _probingClis ? null : _probeClis,
                    icon: const Icon(Icons.refresh_outlined, size: 15),
                    label: Text(trBi('Quét CLI', 'Scan CLIs')),
                  ),
                ],
              ),
            ],
          ],
        ),
      );
    });
  }

  String _providerOptionLabel(ReleaseAiFixProviderKind kind) {
    final availability = _cliAvailability
        ?.where((c) => c.kind == kind)
        .firstOrNull;
    if (availability != null) {
      return '${kind.displayLabel} (${availability.isInstalled ? 'đã cài' : 'chưa có'})';
    }
    return kind.displayLabel;
  }
}

class _IosExportComplianceOptions extends StatefulWidget {
  const _IosExportComplianceOptions();

  @override
  State<_IosExportComplianceOptions> createState() =>
      _IosExportComplianceOptionsState();
}

class _IosExportComplianceOptionsState
    extends State<_IosExportComplianceOptions> {
  bool? _expandedOverride;

  HomeController get controller => Get.find<HomeController>();

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      AppLocaleService.currentLanguage;
      final inspection = controller.currentProjectIosCompliance.value;
      final missing = inspection?.needsFix == true;
      final hasIos = inspection?.hasIosProject == true;
      final isBusy = controller.isFixingIosCompliance.value;
      final expanded = _expandedOverride ?? missing;

      final statusLabel = inspection == null
          ? trBi('Chưa kiểm tra', 'Not checked')
          : switch (inspection.state) {
              IosExportComplianceState.missing => trBi(
                'Thiếu khai báo',
                'Missing',
              ),
              IosExportComplianceState.declaredFalse => trBi(
                'Đã khai báo (false)',
                'Declared (false)',
              ),
              IosExportComplianceState.declaredTrue => trBi(
                'Đã khai báo (true)',
                'Declared (true)',
              ),
              IosExportComplianceState.noIosProject => trBi(
                'Không có iOS',
                'No iOS',
              ),
              IosExportComplianceState.invalidPlist => trBi(
                'Info.plist lỗi',
                'Invalid plist',
              ),
            };
      final statusIcon = switch (inspection?.state) {
        IosExportComplianceState.missing => Icons.warning_amber_rounded,
        IosExportComplianceState.declaredFalse ||
        IosExportComplianceState.declaredTrue => Icons.verified_outlined,
        IosExportComplianceState.invalidPlist => Icons.error_outline,
        _ => Icons.verified_user_outlined,
      };

      return _HudCardShell(
        active: missing || isBusy,
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _OptionsAccordionHeader(
              key: const Key('toggle-ios-compliance-accordion'),
              icon: Icons.verified_user_outlined,
              title: trBi(
                'iOS Export Compliance',
                'iOS Export Compliance',
              ),
              expanded: expanded,
              statusIcon: statusIcon,
              statusLabel: statusLabel,
              statusHighlighted: missing || (hasIos && !missing),
              onToggle: () => setState(() => _expandedOverride = !expanded),
            ),
            if (expanded) ...[
              const SizedBox(height: 8),
              Text(
                trBi(
                  'Tự động thêm ITSAppUsesNonExemptEncryption=false vào ios/Runner/Info.plist cho dự án chưa khai báo để tránh lỗi Missing Compliance trên TestFlight (không ghi đè dự án đã khai báo).',
                  'Automatically adds ITSAppUsesNonExemptEncryption=false to ios/Runner/Info.plist when missing so TestFlight never flags Missing Compliance (preserves existing declarations).',
                ),
                style: AppCyberTheme.dataTextStyle(
                  size: 10.6,
                  color: AppCyberTheme.textMuted,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.tonalIcon(
                    key: const Key('fix-current-ios-compliance-button'),
                    onPressed:
                        isBusy || controller.project.value == null
                        ? null
                        : controller.fixCurrentProjectIosMissingCompliance,
                    icon: isBusy
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.auto_fix_high_outlined, size: 16),
                    label: Text(
                      trBi('Fix dự án hiện tại', 'Fix current project'),
                    ),
                  ),
                  OutlinedButton.icon(
                    key: const Key('fix-all-ios-compliance-button'),
                    onPressed: isBusy
                        ? null
                        : controller.fixAllProjectsIosMissingCompliance,
                    icon: const Icon(Icons.playlist_add_check_outlined, size: 16),
                    label: Text(
                      trBi('Quét & fix tất cả dự án', 'Scan & fix all projects'),
                    ),
                  ),
                ],
              ),
              if (controller.iosComplianceStatus.value.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  controller.iosComplianceStatus.value,
                  style: AppCyberTheme.dataTextStyle(
                    size: 10.6,
                    color: AppCyberTheme.textMuted,
                    weight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ],
        ),
      );
    });
  }
}
