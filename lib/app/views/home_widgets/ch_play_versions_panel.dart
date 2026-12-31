part of '../home_view.dart';

class _StoreVersionsPanel extends GetView<HomeController> {
  const _StoreVersionsPanel();

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxHeight < 140;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildToolbar(compact: compact),
            SizedBox(height: compact ? 6 : 10),
            Expanded(
              child: Obx(() {
                final selectedProject = controller.project.value;
                if (selectedProject == null) {
                  return const _StoreVersionsEmptyState(
                    icon: Icons.folder_open_outlined,
                    message: 'Chọn một dự án để xem phiên bản trên store.',
                  );
                }

                final chPlayProjects = _selectedChPlayProjects(
                  selectedProject.path,
                );
                final appStoreProjects = _selectedAppStoreProjects(
                  selectedProject.path,
                );

                final hasAppStoreP8 = appStoreProjects.any(
                  (project) => project.hasSavedRequiredCredentials,
                );

                final cards = <Widget>[
                  if (chPlayProjects.isEmpty && appStoreProjects.isEmpty)
                    _StoreVersionsSetupPrompt(
                      project: selectedProject,
                      compact: compact,
                    ),
                  for (final project in chPlayProjects)
                    _ChPlayProjectCard(project: project, compact: compact),
                  for (final project in appStoreProjects)
                    _AppStoreProjectCard(project: project, compact: compact),
                  if (!hasAppStoreP8)
                    _ArfLocalIosBuildCard(
                      project: selectedProject,
                      compact: compact,
                      hasAppStoreEntryWithoutP8: appStoreProjects.isNotEmpty,
                    ),
                ];

                if (compact) {
                  final cardWidth = cards.length > 1
                      ? ((constraints.maxWidth - 8) / 2)
                            .clamp(238.0, 280.0)
                            .toDouble()
                      : constraints.maxWidth;
                  return ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: EdgeInsets.zero,
                    itemCount: cards.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (context, index) {
                      return SizedBox(
                        width: cardWidth,
                        child: SingleChildScrollView(child: cards[index]),
                      );
                    },
                  );
                }

                final isClay = AppCyberTheme.palette.isClay;
                return ListView(
                  padding: isClay
                      ? const EdgeInsets.fromLTRB(3, 3, 3, 6)
                      : EdgeInsets.zero,
                  children: [
                    for (final card in cards) ...[
                      card,
                      SizedBox(height: isClay ? 10 : 8),
                    ],
                  ],
                );
              }),
            ),
          ],
        );
      },
    );
  }

  Widget _buildToolbar({required bool compact}) {
    return Row(
      children: [
        Expanded(child: _buildCurrentProjectLabel(compact: compact)),
        _buildRefreshButton(compact: compact),
      ],
    );
  }

  Widget _buildCurrentProjectLabel({required bool compact}) {
    return Obx(() {
      final selectedProject = controller.project.value;
      if (selectedProject == null) {
        return Text(
          'Chưa chọn dự án',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppCyberTheme.uiTextStyle(
            size: compact ? 11.2 : 12.0,
            color: AppCyberTheme.textMuted,
            weight: FontWeight.w600,
          ),
        );
      }

      final count =
          _selectedChPlayProjects(selectedProject.path).length +
          _selectedAppStoreProjects(selectedProject.path).length;
      return Row(
        children: [
          Icon(
            Icons.inventory_2_outlined,
            size: 16,
            color: count > 0
                ? AppCyberTheme.electricBlue
                : AppCyberTheme.textMuted,
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              count == 0
                  ? '${selectedProject.name} - chưa thiết lập'
                  : '${selectedProject.name} - $count store',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppCyberTheme.uiTextStyle(
                size: compact ? 11.2 : 12.0,
                color: count > 0
                    ? AppCyberTheme.textPrimary
                    : AppCyberTheme.textMuted,
                weight: FontWeight.w700,
              ),
            ),
          ),
        ],
      );
    });
  }

  Widget _buildRefreshButton({required bool compact}) {
    return Obx(() {
      final refreshing =
          controller.isRefreshingChPlay.value ||
          controller.isRefreshingAppStore.value;
      final selectedProject = controller.project.value;
      final selectedCount = selectedProject == null
          ? 0
          : _selectedChPlayProjects(selectedProject.path).length +
                _selectedAppStoreProjects(selectedProject.path).length;
      final disabled =
          controller.runner.isBusy || refreshing || selectedCount == 0;
      final icon = refreshing
          ? const SizedBox.square(
              dimension: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.refresh_outlined);
      if (compact) {
        return IconButton(
          tooltip: 'Làm mới dự án đang chọn',
          visualDensity: VisualDensity.compact,
          onPressed: disabled ? null : _refreshSelectedStoreProjects,
          icon: icon,
        );
      }
      return OutlinedButton.icon(
        onPressed: disabled ? null : _refreshSelectedStoreProjects,
        icon: icon,
        label: const Text('Làm mới'),
      );
    });
  }

  List<ChPlayProject> _selectedChPlayProjects(String selectedPath) {
    return controller.chPlayProjects
        .where((project) => _sameStoreProjectPath(project.path, selectedPath))
        .toList(growable: false);
  }

  List<AppStoreProject> _selectedAppStoreProjects(String selectedPath) {
    return controller.appStoreProjects
        .where((project) => _sameStoreProjectPath(project.path, selectedPath))
        .toList(growable: false);
  }

  Future<void> _refreshSelectedStoreProjects() async {
    final selectedProject = controller.project.value;
    if (selectedProject == null) return;

    await controller.refreshArfAvailability();
    for (final project in _selectedChPlayProjects(selectedProject.path)) {
      await controller.refreshChPlayProject(project);
    }
    for (final project in _selectedAppStoreProjects(selectedProject.path)) {
      await controller.refreshAppStoreProject(project);
    }
  }
}

class _StoreVersionsSetupPrompt extends StatelessWidget {
  const _StoreVersionsSetupPrompt({
    required this.project,
    required this.compact,
  });

  final ReleaseProject project;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (compact) {
      return _HudCardShell(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
        child: Row(
          children: [
            const Icon(Icons.add_task_outlined, size: 17),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '${project.name}: no store setup',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppCyberTheme.dataTextStyle(
                  size: 11,
                  color: AppCyberTheme.textPrimary,
                  weight: FontWeight.w800,
                ),
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              key: const Key('store-versions-setup-current-project'),
              onPressed: () => _runProjectSetupWizard(context),
              icon: const Icon(Icons.add_task_outlined, size: 16),
              label: const Text('Thiết lập'),
            ),
          ],
        ),
      );
    }

    return _HudCardShell(
      padding: const EdgeInsets.all(12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: AppCyberTheme.electricBlue.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(7),
                ),
                child: Icon(
                  Icons.add_task_outlined,
                  size: 16,
                  color: AppCyberTheme.electricBlue,
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  '${project.name} chưa thiết lập store nào',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppCyberTheme.uiTextStyle(
                    size: 12.2,
                    color: AppCyberTheme.textPrimary,
                    weight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            tr('store.no_stores_hint'),
            style: AppCyberTheme.uiTextStyle(
              size: 11.2,
              color: AppCyberTheme.textMuted,
              weight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              key: const Key('store-versions-setup-current-project'),
              onPressed: () => _runProjectSetupWizard(context),
              icon: const Icon(Icons.add_task_outlined),
              label: const Text('Thiết lập store'),
            ),
          ),
        ],
      ),
    );
  }
}

class _StoreVersionsEmptyState extends StatelessWidget {
  const _StoreVersionsEmptyState({required this.icon, required this.message});

  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18, color: AppCyberTheme.textMuted),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              message,
              textAlign: TextAlign.center,
              style: AppCyberTheme.uiTextStyle(
                size: 12.0,
                color: AppCyberTheme.textMuted,
                weight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

bool _sameStoreProjectPath(String first, String second) {
  final left = p.normalize(first);
  final right = p.normalize(second);
  if (Platform.isWindows) {
    return left.toLowerCase() == right.toLowerCase();
  }
  return left == right;
}

Future<void> _showStoreProjectError(
  BuildContext context, {
  required String title,
  required Object error,
}) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        backgroundColor: AppCyberTheme.panelBackgroundStrong,
        surfaceTintColor: Colors.transparent,
        title: Text(title),
        content: Text(error.toString()),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('OK'),
          ),
        ],
      );
    },
  );
}

class _StoreVersionCell {
  const _StoreVersionCell({
    required this.label,
    required this.value,
    this.valueColor,
  });

  final String label;
  final String value;
  final Color? valueColor;
}

/// Content-hugging version comparison strip replacing oversized Expanded boxes.
class _StoreVersionStrip extends StatelessWidget {
  const _StoreVersionStrip({required this.cells});

  final List<_StoreVersionCell> cells;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: palette.isClay
            ? palette.clayWell
            : (palette.isGlass
                ? AppCyberTheme.glassWellFill(palette)
                : palette.panelStrong.withValues(
                    alpha: palette.isDark ? 0.85 : 0.72,
                  )),
        borderRadius: BorderRadius.circular(
          palette.isClay ? 13 : (palette.isGlass ? 11 : 8),
        ),
        border: palette.isClay
            ? null
            : Border.all(
                color: palette.isGlass
                    ? palette.glassRimTop.withValues(
                        alpha: palette.isDark ? 0.22 : 0.75,
                      )
                    : palette.line,
              ),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: IntrinsicHeight(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < cells.length; i++) ...[
                if (i > 0)
                  Container(
                    width: 1,
                    margin: const EdgeInsets.symmetric(horizontal: 10),
                    color: palette.line.withValues(alpha: 0.75),
                  ),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      cells[i].label,
                      style: AppCyberTheme.uiTextStyle(
                        size: 10.2,
                        color: AppCyberTheme.textMuted,
                        weight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      cells[i].value,
                      style: AppCyberTheme.dataTextStyle(
                        size: 12.6,
                        color:
                            cells[i].valueColor ??
                            (cells[i].value == '-'
                                ? AppCyberTheme.textMuted
                                : AppCyberTheme.textPrimary),
                        weight: FontWeight.w800,
                      ).copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _StoreStatusBadge extends StatelessWidget {
  const _StoreStatusBadge({
    required this.icon,
    required this.label,
    required this.tone,
  });

  final IconData icon;
  final String label;
  final Color tone;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: palette.isClay ? 0.16 : 0.14),
        borderRadius: BorderRadius.circular(999),
        border: palette.isClay
            ? null
            : Border.all(color: tone.withValues(alpha: 0.45)),
        boxShadow: palette.isClay
            ? [
                BoxShadow(
                  color: tone.withValues(alpha: palette.isDark ? 0.24 : 0.16),
                  blurRadius: 10,
                  offset: const Offset(0, 3),
                ),
              ]
            : const [],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13.5, color: tone),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppCyberTheme.uiTextStyle(
                size: 11.2,
                color: tone,
                weight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StoreDangerDeleteButton extends StatelessWidget {
  const _StoreDangerDeleteButton({
    required this.tooltip,
    required this.onPressed,
  });

  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 1,
          height: 22,
          margin: const EdgeInsets.symmetric(horizontal: 4),
          color: palette.line.withValues(alpha: 0.7),
        ),
        Tooltip(
          message: tooltip,
          child: SizedBox(
            width: 36,
            height: 36,
            child: OutlinedButton(
              onPressed: onPressed,
              style: OutlinedButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: const Size(36, 36),
                foregroundColor: palette.danger,
                side: BorderSide(
                  color: onPressed == null
                      ? palette.line.withValues(alpha: 0.5)
                      : palette.danger.withValues(alpha: 0.42),
                ),
              ),
              child: const Icon(Icons.delete_outline, size: 17),
            ),
          ),
        ),
      ],
    );
  }
}

class _StoreVersionInlinePair extends StatelessWidget {
  const _StoreVersionInlinePair({
    required this.localValue,
    required this.remoteLabel,
    required this.remoteValue,
  });

  final String localValue;
  final String remoteLabel;
  final String remoteValue;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 64,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'M $localValue',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppCyberTheme.dataTextStyle(
              size: 9.5,
              color: AppCyberTheme.textPrimary,
              weight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            '$remoteLabel $remoteValue',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppCyberTheme.dataTextStyle(
              size: 9.5,
              color: AppCyberTheme.textMuted,
              weight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _ChPlayProjectCard extends GetView<HomeController> {
  const _ChPlayProjectCard({required this.project, this.compact = false});

  final ChPlayProject project;
  final bool compact;

  Color _statusTone(ChPlayComparisonStatus status, AppPalette palette) {
    return switch (status) {
      ChPlayComparisonStatus.upToDate => palette.success,
      ChPlayComparisonStatus.localAhead ||
      ChPlayComparisonStatus.localBehind => palette.warning,
      ChPlayComparisonStatus.failed ||
      ChPlayComparisonStatus.missingCredentials ||
      ChPlayComparisonStatus.missingLocalVersion => palette.danger,
      ChPlayComparisonStatus.notChecked => palette.textMuted,
    };
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      AppLocaleService.currentLanguage;
      final currentSnapshot =
          controller.chPlaySnapshots[project.id] ??
          const ChPlayVersionSnapshot();
      final isRefreshing = currentSnapshot.isRefreshing;

      if (compact) {
        return _buildCompact(context, currentSnapshot, isRefreshing);
      }

      final palette = AppCyberTheme.palette;
      final tone = _statusTone(currentSnapshot.status, palette);
      final localColor = switch (currentSnapshot.status) {
        ChPlayComparisonStatus.upToDate => palette.success,
        ChPlayComparisonStatus.localAhead => palette.warning,
        _ => null,
      };
      final appIdText = project.applicationId.isEmpty
          ? trBi('Chưa có app ID', 'No app ID')
          : project.applicationId;
      final footerParts = <String>[
        project.hasSavedGooglePlayJson
            ? tr('store.json_saved')
            : trBi('Chưa lưu JSON', 'No JSON saved'),
        if (project.hasSavedSigningCredentials) tr('store.signing_key'),
        _formatCheckedAt(currentSnapshot.lastCheckedAt),
      ];

      return KeyedSubtree(
        key: Key('store-version-chplay-${project.id}'),
        child: _HudCardShell(
          padding: const EdgeInsets.fromLTRB(12, 11, 12, 10),
          active: isRefreshing,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final headerLeft = Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    alignment: Alignment.center,
                    decoration: palette.isClay
                        ? BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Color.alphaBlend(
                                  Colors.white.withValues(alpha: 0.12),
                                  palette.success,
                                ),
                                palette.success,
                              ],
                            ),
                            borderRadius: BorderRadius.circular(10),
                            boxShadow: [
                              BoxShadow(
                                color: palette.success.withValues(
                                  alpha: palette.isDark ? 0.28 : 0.24,
                                ),
                                blurRadius: 8,
                                spreadRadius: -2,
                                offset: const Offset(0, 3),
                              ),
                            ],
                          )
                        : (palette.isGlass
                            ? BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [
                                    palette.success.withValues(
                                      alpha: palette.isDark ? 0.34 : 0.24,
                                    ),
                                    palette.success.withValues(
                                      alpha: palette.isDark ? 0.16 : 0.10,
                                    ),
                                  ],
                                ),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: palette.success.withValues(
                                    alpha: palette.isDark ? 0.55 : 0.45,
                                  ),
                                ),
                              )
                            : BoxDecoration(
                                color: palette.successSoft,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: palette.successBorder,
                                ),
                              )),
                    child: CustomPaint(
                      foregroundPainter: palette.isClay
                          ? ClayInnerRimPainter(
                              radius: 10,
                              highlightColor: Colors.white.withValues(
                                alpha: 0.32,
                              ),
                              shadowColor: Colors.black.withValues(alpha: 0.18),
                              depth: 0.38,
                            )
                          : null,
                      child: Center(
                        child: Icon(
                          Icons.android_rounded,
                          size: 19,
                          color: palette.isClay
                              ? Colors.white
                              : palette.success,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          project.name == p.basename(project.path)
                              ? 'CH Play'
                              : 'CH Play · ${project.name}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppCyberTheme.uiTextStyle(
                            size: 13,
                            color: AppCyberTheme.textPrimary,
                            weight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                appIdText,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppCyberTheme.dataTextStyle(
                                  size: 10.8,
                                  color: AppCyberTheme.textMuted,
                                ),
                              ),
                            ),
                            Flexible(
                              child: Text(
                                ' · ${project.track}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppCyberTheme.dataTextStyle(
                                  size: 10.6,
                                  color: AppCyberTheme.textMuted.withValues(
                                    alpha: 0.78,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              );

              final versionAndStatus = Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _StoreVersionStrip(
                    cells: [
                      _StoreVersionCell(
                        label: tr('store.local_version'),
                        value: currentSnapshot.localDisplay,
                        valueColor: localColor,
                      ),
                      _StoreVersionCell(
                        label: tr('store.on_store'),
                        value: currentSnapshot.storeDisplay,
                      ),
                    ],
                  ),
                  _StoreStatusBadge(
                    icon: _chPlayStatusIcon(currentSnapshot.status),
                    label: _chPlayStatusLabel(currentSnapshot.status),
                    tone: tone,
                  ),
                ],
              );

              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: double.infinity,
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 10,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: constraints.maxWidth,
                          ),
                          child: headerLeft,
                        ),
                        versionAndStatus,
                      ],
                    ),
                  ),
                  if (currentSnapshot.message.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      currentSnapshot.message,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppCyberTheme.uiTextStyle(
                        size: 11.2,
                        color: AppCyberTheme.textMuted,
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Divider(
                    height: 1,
                    color: palette.line.withValues(
                      alpha: palette.isClay ? 0.32 : 0.6,
                    ),
                  ),
                  const SizedBox(height: 9),
                  SizedBox(
                    width: double.infinity,
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              project.hasSavedGooglePlayJson
                                  ? Icons.lock_outlined
                                  : Icons.lock_open_outlined,
                              size: 13.5,
                              color: project.hasSavedGooglePlayJson
                                  ? palette.success
                                  : AppCyberTheme.textMuted,
                            ),
                            const SizedBox(width: 5),
                            Flexible(
                              child: Text(
                                footerParts.join(' · '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppCyberTheme.uiTextStyle(
                                  size: 11.2,
                                  color: AppCyberTheme.textMuted,
                                ),
                              ),
                            ),
                          ],
                        ),
                        _ChPlayProjectActions(project: project),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      );
    });
  }

  Widget _buildCompact(
    BuildContext context,
    ChPlayVersionSnapshot snapshot,
    bool isRefreshing,
  ) {
    return KeyedSubtree(
      key: Key('store-version-chplay-${project.id}'),
      child: _HudCardShell(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 6),
        active: isRefreshing,
        child: Row(
          children: [
            Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: AppCyberTheme.palette.successSoft,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: AppCyberTheme.palette.successBorder),
              ),
              child: Icon(
                Icons.android_outlined,
                size: 16,
                color: AppCyberTheme.palette.success,
              ),
            ),
            const SizedBox(width: 7),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'CH Play',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppCyberTheme.dataTextStyle(
                      size: 11.2,
                      color: AppCyberTheme.textPrimary,
                      weight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    project.applicationId.isEmpty
                        ? _chPlayStatusLabel(snapshot.status)
                        : project.applicationId,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppCyberTheme.dataTextStyle(
                      size: 9.8,
                      color: AppCyberTheme.textMuted,
                      weight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 7),
            _StoreVersionInlinePair(
              localValue: snapshot.localDisplay,
              remoteLabel: 'S',
              remoteValue: snapshot.storeDisplay,
            ),
            _ChPlayProjectActions(project: project, compact: true),
          ],
        ),
      ),
    );
  }
}

class _ChPlayProjectActions extends GetView<HomeController> {
  const _ChPlayProjectActions({required this.project, this.compact = false});

  final ChPlayProject project;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final isRunning = controller.runner.isBusy;
      final isRefreshing =
          controller.chPlaySnapshots[project.id]?.isRefreshing ?? false;
      if (compact) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: 'Làm mới',
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints.tightFor(width: 34, height: 34),
              padding: EdgeInsets.zero,
              onPressed: isRunning || isRefreshing
                  ? null
                  : () => controller.refreshChPlayProject(project),
              icon: isRefreshing
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh_outlined, size: 18),
            ),
            const SizedBox(width: 4),
            IconButton(
              tooltip: 'Thông tin đăng nhập',
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints.tightFor(width: 34, height: 34),
              padding: EdgeInsets.zero,
              onPressed: () => _showChPlayCredentialsDialog(context, project),
              icon: const Icon(Icons.vpn_key_outlined, size: 18),
            ),
            const SizedBox(width: 4),
            PopupMenuButton<String>(
              tooltip: 'Thêm',
              icon: const Icon(Icons.more_horiz, size: 18),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 34, height: 34),
              onSelected: (value) {
                if (value == 'edit') {
                  unawaited(_editChPlayProject(context, project));
                } else if (value == 'delete' && !isRunning) {
                  unawaited(_confirmDeleteChPlayProject(context, project));
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'edit', child: Text('Sửa dự án')),
                PopupMenuItem(
                  value: 'delete',
                  enabled: !isRunning,
                  child: const Text('Xoá dự án'),
                ),
              ],
            ),
          ],
        );
      }

      final buttonStyle = OutlinedButton.styleFrom(
        minimumSize: const Size(0, 36),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 0),
        visualDensity: VisualDensity.standard,
      );

      return Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Tooltip(
            message: 'Làm mới',
            child: OutlinedButton.icon(
              style: buttonStyle,
              onPressed: isRunning || isRefreshing
                  ? null
                  : () => controller.refreshChPlayProject(project),
              icon: isRefreshing
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh_outlined, size: 16),
              label: const Text('Làm mới'),
            ),
          ),
          Tooltip(
            message: 'Thông tin đăng nhập',
            child: OutlinedButton.icon(
              style: buttonStyle,
              onPressed: () => _showChPlayCredentialsDialog(context, project),
              icon: const Icon(Icons.vpn_key_outlined, size: 16),
              label: const Text('Key'),
            ),
          ),
          Tooltip(
            message: 'Sửa dự án',
            child: OutlinedButton.icon(
              style: buttonStyle,
              onPressed: () => _editChPlayProject(context, project),
              icon: const Icon(Icons.edit_outlined, size: 16),
              label: const Text('Sửa'),
            ),
          ),
          _StoreDangerDeleteButton(
            tooltip: 'Xoá dự án',
            onPressed: isRunning
                ? null
                : () => _confirmDeleteChPlayProject(context, project),
          ),
        ],
      );
    });
  }

  Future<void> _editChPlayProject(
    BuildContext context,
    ChPlayProject project,
  ) async {
    final updated = await _showChPlayProjectDialog(context, project: project);
    if (updated == null) return;

    await controller.saveChPlayProject(updated);
  }

  Future<void> _confirmDeleteChPlayProject(
    BuildContext context,
    ChPlayProject project,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: AppCyberTheme.panelBackgroundStrong,
          surfaceTintColor: Colors.transparent,
          title: const Text('Xoá dự án'),
          content: Text('Bỏ ${project.name} khỏi danh sách quản lý CH Play?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Huỷ'),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              icon: const Icon(Icons.delete_outline),
              label: const Text('Xoá'),
            ),
          ],
        );
      },
    );

    if (confirmed == true) {
      await controller.deleteChPlayProject(project);
    }
  }
}

class _AppStoreProjectCard extends GetView<HomeController> {
  const _AppStoreProjectCard({required this.project, this.compact = false});

  final AppStoreProject project;
  final bool compact;

  Color _statusTone(AppStoreComparisonStatus status, AppPalette palette) {
    return switch (status) {
      AppStoreComparisonStatus.upToDate => palette.success,
      AppStoreComparisonStatus.localAhead ||
      AppStoreComparisonStatus.localBehind => palette.warning,
      AppStoreComparisonStatus.failed ||
      AppStoreComparisonStatus.missingCredentials ||
      AppStoreComparisonStatus.missingBundleId ||
      AppStoreComparisonStatus.missingLocalVersion => palette.danger,
      AppStoreComparisonStatus.notChecked => palette.textMuted,
    };
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final currentSnapshot =
          controller.appStoreSnapshots[project.id] ??
          const AppStoreVersionSnapshot();
      final isRefreshing = currentSnapshot.isRefreshing;

      if (compact) {
        return _buildCompact(context, currentSnapshot, isRefreshing);
      }

      final palette = AppCyberTheme.palette;
      final tone = _statusTone(currentSnapshot.status, palette);
      final localColor = switch (currentSnapshot.status) {
        AppStoreComparisonStatus.upToDate => palette.success,
        AppStoreComparisonStatus.localAhead => palette.warning,
        _ => null,
      };
      final bundleIdText = project.bundleId.isEmpty
          ? 'Chưa có bundle ID'
          : project.bundleId;
      final extraTags = <String>[
        project.platform,
        if (project.hasSavedTeamId) 'Team ID',
        if (project.inHouse) 'In-house',
      ];
      final sharedSource = controller.sharedCredentialSourceFor(project);
      final sharedDependents = controller.sharedCredentialDependentsOf(
        project.id,
      );
      final credentialLabel = sharedSource != null
          ? 'Dùng chung P8 với ${sharedSource.name}'
          : project.hasSavedRequiredCredentials
          ? (sharedDependents.isEmpty
                ? 'API key đã lưu'
                : sharedDependents.length == 1
                ? 'API key đã lưu · chia sẻ: ${sharedDependents.single.name}'
                : 'API key đã lưu · chia sẻ: ${sharedDependents.length} dự án')
          : 'Chưa lưu key';
      final footerParts = <String>[
        credentialLabel,
        if (currentSnapshot.appStoreState != null)
          currentSnapshot.appStoreState!,
        _formatCheckedAt(currentSnapshot.lastCheckedAt),
      ];

      return KeyedSubtree(
        key: Key('store-version-appstore-${project.id}'),
        child: _HudCardShell(
          padding: const EdgeInsets.fromLTRB(12, 11, 12, 10),
          active: isRefreshing,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final headerLeft = Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    alignment: Alignment.center,
                    decoration: palette.isClay
                        ? BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Color.alphaBlend(
                                  Colors.white.withValues(alpha: 0.12),
                                  palette.info,
                                ),
                                palette.info,
                              ],
                            ),
                            borderRadius: BorderRadius.circular(10),
                            boxShadow: [
                              BoxShadow(
                                color: palette.info.withValues(
                                  alpha: palette.isDark ? 0.3 : 0.24,
                                ),
                                blurRadius: 8,
                                spreadRadius: -2,
                                offset: const Offset(0, 3),
                              ),
                            ],
                          )
                        : (palette.isGlass
                            ? BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [
                                    palette.info.withValues(
                                      alpha: palette.isDark ? 0.36 : 0.24,
                                    ),
                                    palette.info.withValues(
                                      alpha: palette.isDark ? 0.16 : 0.10,
                                    ),
                                  ],
                                ),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: palette.info.withValues(
                                    alpha: palette.isDark ? 0.55 : 0.45,
                                  ),
                                ),
                              )
                            : BoxDecoration(
                                color: palette.infoSoft,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: palette.infoBorder),
                              )),
                    child: CustomPaint(
                      foregroundPainter: palette.isClay
                          ? ClayInnerRimPainter(
                              radius: 10,
                              highlightColor: Colors.white.withValues(
                                alpha: 0.32,
                              ),
                              shadowColor: Colors.black.withValues(alpha: 0.18),
                              depth: 0.38,
                            )
                          : null,
                      child: Center(
                        child: Icon(
                          Icons.phone_iphone_rounded,
                          size: 19,
                          color: palette.isClay ? Colors.white : palette.info,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          project.name == p.basename(project.path)
                              ? 'App Store'
                              : 'App Store · ${project.name}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppCyberTheme.uiTextStyle(
                            size: 13,
                            color: AppCyberTheme.textPrimary,
                            weight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                bundleIdText,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppCyberTheme.dataTextStyle(
                                  size: 10.8,
                                  color: AppCyberTheme.textMuted,
                                ),
                              ),
                            ),
                            if (extraTags.isNotEmpty)
                              Flexible(
                                child: Text(
                                  ' · ${extraTags.join(' · ')}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppCyberTheme.dataTextStyle(
                                    size: 10.6,
                                    color: AppCyberTheme.textMuted.withValues(
                                      alpha: 0.78,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              );

              final versionAndStatus = Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _StoreVersionStrip(
                    cells: [
                      _StoreVersionCell(
                        label: tr('store.local_version'),
                        value: currentSnapshot.localDisplay,
                        valueColor: localColor,
                      ),
                      _StoreVersionCell(
                        label: 'TestFlight',
                        value: currentSnapshot.testFlightDisplay,
                      ),
                      _StoreVersionCell(
                        label: 'App Store',
                        value: currentSnapshot.liveVersion ?? '-',
                      ),
                    ],
                  ),
                  _StoreStatusBadge(
                    icon: _appStoreStatusIcon(currentSnapshot.status),
                    label: _appStoreStatusLabel(currentSnapshot.status),
                    tone: tone,
                  ),
                ],
              );

              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: double.infinity,
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 10,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: constraints.maxWidth,
                          ),
                          child: headerLeft,
                        ),
                        versionAndStatus,
                      ],
                    ),
                  ),
                  if (currentSnapshot.message.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      currentSnapshot.message,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppCyberTheme.uiTextStyle(
                        size: 11.2,
                        color: AppCyberTheme.textMuted,
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Divider(
                    height: 1,
                    color: palette.line.withValues(
                      alpha: palette.isClay ? 0.32 : 0.6,
                    ),
                  ),
                  const SizedBox(height: 9),
                  SizedBox(
                    width: double.infinity,
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              sharedSource != null
                                  ? Icons.link_rounded
                                  : project.hasSavedRequiredCredentials
                                  ? Icons.lock_outlined
                                  : Icons.lock_open_outlined,
                              size: 13.5,
                              color: project.hasSavedRequiredCredentials
                                  ? palette.info
                                  : AppCyberTheme.textMuted,
                            ),
                            const SizedBox(width: 5),
                            Flexible(
                              child: Text(
                                footerParts.join(' · '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppCyberTheme.uiTextStyle(
                                  size: 11.2,
                                  color: AppCyberTheme.textMuted,
                                ),
                              ),
                            ),
                          ],
                        ),
                        _AppStoreProjectActions(project: project),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      );
    });
  }

  Widget _buildCompact(
    BuildContext context,
    AppStoreVersionSnapshot snapshot,
    bool isRefreshing,
  ) {
    return KeyedSubtree(
      key: Key('store-version-appstore-${project.id}'),
      child: _HudCardShell(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 6),
        active: isRefreshing,
        child: Row(
          children: [
            Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: AppCyberTheme.palette.infoSoft,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: AppCyberTheme.palette.infoBorder),
              ),
              child: Icon(
                Icons.phone_iphone_outlined,
                size: 16,
                color: AppCyberTheme.palette.info,
              ),
            ),
            const SizedBox(width: 7),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'App Store',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppCyberTheme.dataTextStyle(
                      size: 11.2,
                      color: AppCyberTheme.textPrimary,
                      weight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    project.bundleId.isEmpty
                        ? _appStoreStatusLabel(snapshot.status)
                        : project.bundleId,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppCyberTheme.dataTextStyle(
                      size: 9.8,
                      color: AppCyberTheme.textMuted,
                      weight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 7),
            _StoreVersionInlinePair(
              localValue: snapshot.localDisplay,
              remoteLabel: 'TF',
              remoteValue: snapshot.testFlightDisplay,
            ),
            _AppStoreProjectActions(project: project, compact: true),
          ],
        ),
      ),
    );
  }
}

class _AppStoreProjectActions extends GetView<HomeController> {
  const _AppStoreProjectActions({required this.project, this.compact = false});

  final AppStoreProject project;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final isRunning = controller.runner.isBusy;
      final isRefreshing =
          controller.appStoreSnapshots[project.id]?.isRefreshing ?? false;
      final shareableSources = !project.hasSavedRequiredCredentials
          ? controller.shareableAppStoreCredentialSourcesFor(project)
          : const <AppStoreProject>[];
      if (compact) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: 'Release TestFlight / App Store',
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints.tightFor(width: 34, height: 34),
              padding: EdgeInsets.zero,
              onPressed: isRunning
                  ? null
                  : () => showIosReleaseDialog(context, controller, project),
              icon: const Icon(Icons.rocket_launch_outlined, size: 18),
            ),
            const SizedBox(width: 4),
            IconButton(
              tooltip: 'Làm mới',
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints.tightFor(width: 34, height: 34),
              padding: EdgeInsets.zero,
              onPressed: isRunning || isRefreshing
                  ? null
                  : () => controller.refreshAppStoreProject(project),
              icon: isRefreshing
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh_outlined, size: 18),
            ),
            if (shareableSources.isNotEmpty) ...[
              const SizedBox(width: 4),
              _buildAppStoreQuickShareControl(
                controller: controller,
                project: project,
                sources: shareableSources,
                compact: true,
                disabled: isRunning || isRefreshing,
              ),
            ],
            const SizedBox(width: 4),
            IconButton(
              tooltip: 'Thông tin đăng nhập',
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints.tightFor(width: 34, height: 34),
              padding: EdgeInsets.zero,
              onPressed: () => _showAppStoreCredentialsDialog(context, project),
              icon: const Icon(Icons.vpn_key_outlined, size: 18),
            ),
            const SizedBox(width: 4),
            PopupMenuButton<String>(
              tooltip: 'Thêm',
              icon: const Icon(Icons.more_horiz, size: 18),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 34, height: 34),
              onSelected: (value) {
                if (value == 'edit') {
                  unawaited(_editAppStoreProject(context, project));
                } else if (value == 'delete' && !isRunning) {
                  unawaited(_confirmDeleteAppStoreProject(context, controller, project));
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'edit', child: Text('Sửa dự án')),
                PopupMenuItem(
                  value: 'delete',
                  enabled: !isRunning,
                  child: const Text('Xoá dự án'),
                ),
              ],
            ),
          ],
        );
      }

      final buttonStyle = OutlinedButton.styleFrom(
        minimumSize: const Size(0, 36),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 0),
        visualDensity: VisualDensity.standard,
      );

      return Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Tooltip(
            message: 'Release TestFlight / App Store',
            child: FilledButton.tonalIcon(
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 36),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
              ),
              onPressed: isRunning
                  ? null
                  : () => showIosReleaseDialog(context, controller, project),
              icon: const Icon(Icons.rocket_launch_outlined, size: 16),
              label: const Text('Release'),
            ),
          ),
          if (shareableSources.isNotEmpty)
            _buildAppStoreQuickShareControl(
              controller: controller,
              project: project,
              sources: shareableSources,
              compact: false,
              disabled: isRunning || isRefreshing,
            ),
          Tooltip(
            message: 'Làm mới',
            child: OutlinedButton.icon(
              style: buttonStyle,
              onPressed: isRunning || isRefreshing
                  ? null
                  : () => controller.refreshAppStoreProject(project),
              icon: isRefreshing
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh_outlined, size: 16),
              label: const Text('Làm mới'),
            ),
          ),
          Tooltip(
            message: 'Thông tin đăng nhập',
            child: OutlinedButton.icon(
              style: buttonStyle,
              onPressed: () => _showAppStoreCredentialsDialog(context, project),
              icon: const Icon(Icons.vpn_key_outlined, size: 16),
              label: const Text('Key'),
            ),
          ),
          Tooltip(
            message: 'Sửa dự án',
            child: OutlinedButton.icon(
              style: buttonStyle,
              onPressed: () => _editAppStoreProject(context, project),
              icon: const Icon(Icons.edit_outlined, size: 16),
              label: const Text('Sửa'),
            ),
          ),
          _StoreDangerDeleteButton(
            tooltip: 'Xoá dự án',
            onPressed: isRunning
                ? null
                : () => _confirmDeleteAppStoreProject(context, controller, project),
          ),
        ],
      );
    });
  }

  Future<void> _editAppStoreProject(
    BuildContext context,
    AppStoreProject project,
  ) async {
    final updated = await _showAppStoreProjectDialog(context, project: project);
    if (updated == null) return;

    await controller.saveAppStoreProject(updated);
  }

}

Widget _buildAppStoreQuickShareControl({
  required HomeController controller,
  required AppStoreProject project,
  required List<AppStoreProject> sources,
  required bool compact,
  required bool disabled,
}) {
  final key = Key('appstore-quick-share-p8-${project.id}');
  if (sources.length == 1) {
    final source = sources.single;
    final tooltip = 'Dùng chung cấu hình P8 với ${source.name}';
    if (compact) {
      return IconButton(
        key: key,
        tooltip: tooltip,
        visualDensity: VisualDensity.compact,
        constraints: const BoxConstraints.tightFor(width: 34, height: 34),
        padding: EdgeInsets.zero,
        onPressed: disabled
            ? null
            : () => unawaited(_applyAppStoreQuickShare(controller, project, source)),
        icon: const Icon(Icons.link_outlined, size: 18),
      );
    }
    return Tooltip(
      message: tooltip,
      child: FilledButton.tonalIcon(
        key: key,
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 36),
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 0),
        ),
        onPressed: disabled
            ? null
            : () => unawaited(_applyAppStoreQuickShare(controller, project, source)),
        icon: const Icon(Icons.link_outlined, size: 16),
        label: const Text('Dùng chung P8'),
      ),
    );
  }

  return PopupMenuButton<AppStoreProject>(
    key: key,
    enabled: !disabled,
    tooltip: 'Dùng chung cấu hình P8 với dự án khác',
    onSelected: (source) => unawaited(_applyAppStoreQuickShare(controller, project, source)),
    itemBuilder: (_) => [
      for (final source in sources)
        PopupMenuItem<AppStoreProject>(
          value: source,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Dùng chung với ${source.name}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              if (source.bundleId.isNotEmpty)
                Text(
                  source.bundleId,
                  style: AppCyberTheme.dataTextStyle(
                    size: 10.2,
                    color: AppCyberTheme.textMuted,
                  ),
                ),
            ],
          ),
        ),
    ],
    child: compact
        ? const SizedBox(
            width: 34,
            height: 34,
            child: Icon(Icons.link_outlined, size: 18),
          )
        : IgnorePointer(
            child: FilledButton.tonalIcon(
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 36),
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 0,
                ),
              ),
              onPressed: disabled ? null : () {},
              icon: const Icon(Icons.link_outlined, size: 16),
              label: const Text('Dùng chung P8'),
            ),
          ),
  );
}

Future<void> _applyAppStoreQuickShare(
  HomeController controller,
  AppStoreProject project,
  AppStoreProject source,
) async {
  try {
    await controller.shareAppStoreCredentials(
      target: project,
      source: source,
    );
  } catch (error) {
    controller.runner.appendSystemLog('Dùng chung P8 lỗi: $error');
  }
}


Future<void> _confirmDeleteAppStoreProject(
  BuildContext context,
  HomeController controller,
  AppStoreProject project,
) async {
  final dependents = controller.sharedCredentialDependentsOf(project.id);
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        backgroundColor: AppCyberTheme.panelBackgroundStrong,
        surfaceTintColor: Colors.transparent,
        title: const Text('Xoá dự án'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Bỏ ${project.name} khỏi danh sách quản lý App Store?'),
            if (dependents.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                'Key P8 đang dùng chung (${dependents.map((d) => d.name).join(', ')}) '
                'sẽ tự động chuyển sang ${dependents.first.name} để không bị gián đoạn.',
                style: AppCyberTheme.dataTextStyle(
                  size: 11,
                  color: AppCyberTheme.palette.info,
                  weight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Huỷ'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            icon: const Icon(Icons.delete_outline),
            label: const Text('Xoá'),
          ),
        ],
      );
    },
  );

  if (confirmed == true) {
    await controller.deleteAppStoreProject(project);
  }
}

class _ArfLocalIosBuildCard extends GetView<HomeController> {
  const _ArfLocalIosBuildCard({
    required this.project,
    this.compact = false,
    this.hasAppStoreEntryWithoutP8 = false,
  });

  final ReleaseProject project;
  final bool compact;
  final bool hasAppStoreEntryWithoutP8;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      AppLocaleService.currentLanguage;
      final hasArf = controller.hasArfScript;
      final hasIos = project.hasIosDirectory;
      final isArfBusy = controller.arfRunner.isBusy;
      final isMainBusy = controller.runner.isBusy;
      final isRunningThis =
          controller.arfRunner.isRunning.value &&
          controller.arfRunner.activeScriptPath.value ==
              HomeController.arfLocalIosBuildActivePath;
      final canRun = hasArf && hasIos && !isArfBusy;
      final runningInParallel = isRunningThis && isMainBusy;

      final tooltipMessage = !hasArf
          ? tr('store.arf_ios_missing_hint')
          : !hasIos
          ? tr('store.arf_ios_no_ios_hint')
          : isRunningThis
          ? tr('store.arf_ios_running')
          : tr('store.arf_ios_title');

      if (compact) {
        return _buildCompact(
          hasArf: hasArf,
          hasIos: hasIos,
          isRunningThis: isRunningThis,
          canRun: canRun,
          tooltipMessage: tooltipMessage,
        );
      }

      final palette = AppCyberTheme.palette;
      final iconTone = hasArf && hasIos ? palette.info : palette.textMuted;
      final (statusIcon, statusLabel, statusTone) = isRunningThis
          ? (
              Icons.sync_rounded,
              runningInParallel
                  ? trBi('Đang build song song', 'Building in parallel')
                  : tr('store.arf_ios_running'),
              palette.info,
            )
          : !hasArf
          ? (
              Icons.block_outlined,
              tr('store.arf_ios_missing_badge'),
              palette.warning,
            )
          : !hasIos
          ? (
              Icons.folder_off_outlined,
              tr('store.arf_ios_no_ios_badge'),
              palette.textMuted,
            )
          : (
              Icons.check_circle_outline,
              tr('store.arf_ios_ready'),
              palette.success,
            );
      final description = !hasArf
          ? tr('store.arf_ios_missing_hint')
          : !hasIos
          ? tr('store.arf_ios_no_ios_hint')
          : tr('store.arf_ios_ready_hint');
      final footerIcon = !hasArf
          ? Icons.warning_amber_rounded
          : !hasIos
          ? Icons.folder_off_outlined
          : Icons.terminal_outlined;
      final footerIconColor = !hasArf
          ? palette.warning
          : !hasIos
          ? AppCyberTheme.textMuted
          : palette.info;
      final footerText = !hasArf
          ? tr('store.arf_ios_missing_footer')
          : !hasIos
          ? tr('store.arf_ios_no_ios_badge')
          : 'arf release --build-only --ios-only --open';

      return KeyedSubtree(
        key: const Key('store-version-arf-ios-card'),
        child: _HudCardShell(
          padding: const EdgeInsets.fromLTRB(12, 11, 12, 10),
          active: isRunningThis,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final headerLeft = Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    alignment: Alignment.center,
                    decoration: palette.isClay
                        ? BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Color.alphaBlend(
                                  Colors.white.withValues(alpha: 0.12),
                                  iconTone,
                                ),
                                iconTone,
                              ],
                            ),
                            borderRadius: BorderRadius.circular(10),
                            boxShadow: [
                              BoxShadow(
                                color: iconTone.withValues(
                                  alpha: palette.isDark ? 0.3 : 0.24,
                                ),
                                blurRadius: 8,
                                spreadRadius: -2,
                                offset: const Offset(0, 3),
                              ),
                            ],
                          )
                        : (palette.isGlass
                            ? BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [
                                    iconTone.withValues(
                                      alpha: palette.isDark ? 0.36 : 0.24,
                                    ),
                                    iconTone.withValues(
                                      alpha: palette.isDark ? 0.16 : 0.10,
                                    ),
                                  ],
                                ),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: iconTone.withValues(
                                    alpha: palette.isDark ? 0.55 : 0.45,
                                  ),
                                ),
                              )
                            : BoxDecoration(
                                color: hasArf && hasIos
                                    ? palette.infoSoft
                                    : palette.surfaceHighest.withValues(
                                        alpha: 0.5,
                                      ),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: hasArf && hasIos
                                      ? palette.infoBorder
                                      : palette.line,
                                ),
                              )),
                    child: CustomPaint(
                      foregroundPainter: palette.isClay
                          ? ClayInnerRimPainter(
                              radius: 10,
                              highlightColor: Colors.white.withValues(
                                alpha: 0.32,
                              ),
                              shadowColor: Colors.black.withValues(alpha: 0.18),
                              depth: 0.38,
                            )
                          : null,
                      child: Center(
                        child: Icon(
                          Icons.phone_iphone_rounded,
                          size: 19,
                          color: palette.isClay ? Colors.white : iconTone,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          tr('store.arf_ios_title'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppCyberTheme.uiTextStyle(
                            size: 13,
                            color: AppCyberTheme.textPrimary,
                            weight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          hasAppStoreEntryWithoutP8
                              ? tr('store.arf_ios_subtitle_no_p8')
                              : tr('store.arf_ios_subtitle'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppCyberTheme.dataTextStyle(
                            size: 10.8,
                            color: AppCyberTheme.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );

              final versionAndStatus = Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (project.pubspecVersion != null)
                    _StoreVersionStrip(
                      cells: [
                        _StoreVersionCell(
                          label: tr('store.local_version'),
                          value: project.pubspecVersion!,
                        ),
                      ],
                    ),
                  _StoreStatusBadge(
                    icon: statusIcon,
                    label: statusLabel,
                    tone: statusTone,
                  ),
                ],
              );

              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: double.infinity,
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 10,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: constraints.maxWidth,
                          ),
                          child: headerLeft,
                        ),
                        versionAndStatus,
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppCyberTheme.uiTextStyle(
                      size: 11.2,
                      color: !hasArf
                          ? palette.warning
                          : AppCyberTheme.textMuted,
                      weight: !hasArf ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Divider(
                    height: 1,
                    color: palette.line.withValues(
                      alpha: palette.isClay ? 0.32 : 0.6,
                    ),
                  ),
                  const SizedBox(height: 9),
                  SizedBox(
                    width: double.infinity,
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              footerIcon,
                              size: 13.5,
                              color: footerIconColor,
                            ),
                            const SizedBox(width: 5),
                            Flexible(
                              child: Text(
                                footerText,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: hasArf && hasIos
                                    ? AppCyberTheme.dataTextStyle(
                                        size: 10.6,
                                        color: AppCyberTheme.textMuted,
                                      )
                                    : AppCyberTheme.uiTextStyle(
                                        size: 11.2,
                                        color: AppCyberTheme.textMuted,
                                      ),
                              ),
                            ),
                          ],
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (controller.currentProjectMissingIosCompliance) ...[
                              Tooltip(
                                message: trBi(
                                  'Thêm ITSAppUsesNonExemptEncryption=false vào ios/Runner/Info.plist để tránh Missing Compliance',
                                  'Add ITSAppUsesNonExemptEncryption=false to ios/Runner/Info.plist to prevent Missing Compliance',
                                ),
                                child: OutlinedButton.icon(
                                  key: const Key('arf-fix-ios-compliance'),
                                  style: OutlinedButton.styleFrom(
                                    minimumSize: const Size(0, 36),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 0,
                                    ),
                                  ),
                                  onPressed:
                                      controller.isFixingIosCompliance.value
                                      ? null
                                      : controller
                                            .fixCurrentProjectIosMissingCompliance,
                                  icon: const Icon(
                                    Icons.verified_user_outlined,
                                    size: 15,
                                  ),
                                  label: Text(
                                    trBi(
                                      'Fix Compliance',
                                      'Fix Compliance',
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                            ],
                            if (isRunningThis ||
                                controller.arfRunner.logLines.isNotEmpty) ...[
                              OutlinedButton.icon(
                                key: const Key('view-arf-ios-local-log'),
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(0, 36),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 0,
                                  ),
                                ),
                                onPressed: () => controller.selectLogChannel(
                                  ConsoleLogChannel.arfIos,
                                ),
                                icon: const Icon(
                                  Icons.receipt_long_outlined,
                                  size: 15,
                                ),
                                label: Text(trBi('Log', 'Log')),
                              ),
                              const SizedBox(width: 6),
                            ],
                            if (isRunningThis) ...[
                              OutlinedButton.icon(
                                key: const Key('stop-arf-ios-local-build'),
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(0, 36),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 0,
                                  ),
                                ),
                                onPressed: controller.runArfLocalIosBuildStop,
                                icon: const Icon(
                                  Icons.stop_circle_outlined,
                                  size: 16,
                                ),
                                label: Text(tr('common.stop')),
                              ),
                              const SizedBox(width: 6),
                            ],
                            Tooltip(
                              message: tooltipMessage,
                              child: FilledButton.tonalIcon(
                                key: const Key(
                                  'store-version-arf-ios-local-build',
                                ),
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size(0, 36),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 0,
                                  ),
                                ),
                                onPressed: canRun
                                    ? () => controller.runArfLocalIosBuild()
                                    : null,
                                icon: isRunningThis
                                    ? const SizedBox(
                                        width: 15,
                                        height: 15,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(
                                        Icons.build_circle_outlined,
                                        size: 16,
                                      ),
                                label: Text(tr('store.arf_ios_button')),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      );
    });
  }

  Widget _buildCompact({
    required bool hasArf,
    required bool hasIos,
    required bool isRunningThis,
    required bool canRun,
    required String tooltipMessage,
  }) {
    final palette = AppCyberTheme.palette;
    return KeyedSubtree(
      key: const Key('store-version-arf-ios-card'),
      child: _HudCardShell(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 6),
        active: isRunningThis,
        child: Row(
          children: [
            Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: hasArf && hasIos
                    ? palette.infoSoft
                    : palette.surfaceHighest.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: hasArf && hasIos ? palette.infoBorder : palette.line,
                ),
              ),
              child: Icon(
                Icons.phone_iphone_outlined,
                size: 16,
                color: hasArf && hasIos ? palette.info : palette.textMuted,
              ),
            ),
            const SizedBox(width: 7),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr('store.arf_ios_button'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppCyberTheme.dataTextStyle(
                      size: 11.2,
                      color: AppCyberTheme.textPrimary,
                      weight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    !hasArf
                        ? tr('store.arf_ios_missing_hint')
                        : !hasIos
                        ? tr('store.arf_ios_no_ios_badge')
                        : tr('store.arf_ios_title'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppCyberTheme.dataTextStyle(
                      size: 9.8,
                      color: !hasArf
                          ? palette.warning
                          : AppCyberTheme.textMuted,
                      weight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 4),
            if (isRunningThis)
              IconButton(
                key: const Key('stop-arf-ios-local-build'),
                tooltip: tr('common.stop'),
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints.tightFor(
                  width: 34,
                  height: 34,
                ),
                padding: EdgeInsets.zero,
                onPressed: controller.runArfLocalIosBuildStop,
                icon: const Icon(Icons.stop_circle_outlined, size: 18),
              ),
            IconButton(
              key: const Key('store-version-arf-ios-local-build'),
              tooltip: tooltipMessage,
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints.tightFor(width: 34, height: 34),
              padding: EdgeInsets.zero,
              onPressed: canRun ? () => controller.runArfLocalIosBuild() : null,
              icon: isRunningThis
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.build_circle_outlined, size: 18),
            ),
          ],
        ),
      ),
    );
  }
}

Future<ChPlayProject?> _showChPlayProjectDialog(
  BuildContext context, {
  required ChPlayProject project,
  bool isNew = false,
}) async {
  final nameController = TextEditingController(text: project.displayName);
  final appIdController = TextEditingController(text: project.applicationId);
  final pathController = TextEditingController(text: project.path);
  final knownTracks = ['production', 'internal', 'alpha', 'beta'];
  var selectedTrack = knownTracks.contains(project.track)
      ? project.track
      : 'production';
  String? validationError;

  final result = await showDialog<ChPlayProject>(
    context: context,
    builder: (dialogContext) {
      return StatefulBuilder(
        builder: (context, setState) {
          return AlertDialog(
            backgroundColor: AppCyberTheme.panelBackgroundStrong,
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
              side: BorderSide(color: AppCyberTheme.palette.cardBorder),
            ),
            title: _PanelTitle(
              icon: Icons.shop_two_outlined,
              title: isNew ? 'Thêm CH Play' : 'Sửa CH Play',
            ),
            content: SizedBox(
              width: 460,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameController,
                    decoration: const InputDecoration(
                      labelText: 'Tên hiển thị',
                      prefixIcon: Icon(Icons.label_outline),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: pathController,
                    readOnly: true,
                    maxLines: 1,
                    decoration: const InputDecoration(
                      labelText: 'Đường dẫn dự án',
                      prefixIcon: Icon(Icons.folder_outlined),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: appIdController,
                    decoration: const InputDecoration(
                      labelText: 'Application ID',
                      hintText: 'com.company.app',
                      prefixIcon: Icon(Icons.badge_outlined),
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: selectedTrack,
                    decoration: const InputDecoration(
                      labelText: 'Track trên Play',
                      prefixIcon: Icon(Icons.flag_outlined),
                    ),
                    items: knownTracks
                        .map(
                          (track) => DropdownMenuItem(
                            value: track,
                            child: Text(track),
                          ),
                        )
                        .toList(),
                    onChanged: (value) {
                      if (value == null) return;
                      setState(() => selectedTrack = value);
                    },
                  ),
                  if (validationError != null) ...[
                    const SizedBox(height: 10),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        validationError!,
                        style: AppCyberTheme.dataTextStyle(
                          size: 11,
                          color: Theme.of(context).colorScheme.error,
                          weight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              OutlinedButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('Huỷ'),
              ),
              FilledButton.icon(
                onPressed: () {
                  final appId = appIdController.text.trim();
                  if (appId.isEmpty) {
                    setState(() {
                      validationError = 'Phải nhập Application ID.';
                    });
                    return;
                  }

                  Navigator.of(dialogContext).pop(
                    project.copyWith(
                      displayName: nameController.text.trim(),
                      applicationId: appId,
                      track: selectedTrack,
                    ),
                  );
                },
                icon: const Icon(Icons.save_outlined),
                label: const Text('Lưu'),
              ),
            ],
          );
        },
      );
    },
  );

  nameController.dispose();
  appIdController.dispose();
  pathController.dispose();
  return result;
}

Future<AppStoreProject?> _showAppStoreProjectDialog(
  BuildContext context, {
  required AppStoreProject project,
  bool isNew = false,
}) async {
  final nameController = TextEditingController(text: project.displayName);
  final bundleIdController = TextEditingController(text: project.bundleId);
  final pathController = TextEditingController(text: project.path);

  final result = await showDialog<AppStoreProject>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        backgroundColor: AppCyberTheme.panelBackgroundStrong,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: AppCyberTheme.palette.cardBorder),
        ),
        title: _PanelTitle(
          icon: Icons.phone_iphone_outlined,
          title: isNew ? 'Thêm App Store' : 'Sửa App Store',
        ),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameController,
                decoration: const InputDecoration(
                  labelText: 'Tên hiển thị',
                  prefixIcon: Icon(Icons.label_outline),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: pathController,
                readOnly: true,
                maxLines: 1,
                decoration: const InputDecoration(
                  labelText: 'Đường dẫn dự án',
                  prefixIcon: Icon(Icons.folder_outlined),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: bundleIdController,
                decoration: const InputDecoration(
                  labelText: 'Bundle ID',
                  hintText: 'com.company.app',
                  prefixIcon: Icon(Icons.badge_outlined),
                ),
              ),
            ],
          ),
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Huỷ'),
          ),
          FilledButton.icon(
            onPressed: () {
              Navigator.of(dialogContext).pop(
                project.copyWith(
                  displayName: nameController.text.trim(),
                  bundleId: bundleIdController.text.trim(),
                  platform: 'ios',
                ),
              );
            },
            icon: const Icon(Icons.save_outlined),
            label: const Text('Lưu'),
          ),
        ],
      );
    },
  );

  nameController.dispose();
  bundleIdController.dispose();
  pathController.dispose();
  return result;
}

Future<void> _showChPlayCredentialsDialog(
  BuildContext context,
  ChPlayProject project,
) async {
  final controller = Get.find<HomeController>();
  final credentials = await controller.readChPlayCredentials(project.id);
  if (!context.mounted) return;

  final jksController = TextEditingController(text: credentials.jksPath ?? '');
  final jksPasswordController = TextEditingController();
  final aliasController = TextEditingController(
    text: credentials.keyAlias ?? '',
  );
  final storePasswordController = TextEditingController(
    text: credentials.storePassword ?? '',
  );
  final keyPasswordController = TextEditingController(
    text: credentials.keyPassword ?? '',
  );
  var googlePlayJson = credentials.googlePlayJson;
  var jsonLabel = credentials.hasGooglePlayJson
      ? 'JSON service-account đã lưu'
      : '';
  final jsonController = TextEditingController(text: jsonLabel);
  var keyPasswordSameAsStore =
      credentials.keyPassword == null ||
      credentials.keyPassword == credentials.storePassword;
  var saveSecurely =
      project.hasSavedGooglePlayJson ||
      project.hasSavedSigningCredentials ||
      !credentials.hasGooglePlayJson;
  var forceRecreateJks = false;
  var isGeneratingJks = false;
  String? validationError;

  await showDialog<void>(
    context: context,
    builder: (dialogContext) {
      return StatefulBuilder(
        builder: (context, setState) {
          return AlertDialog(
            backgroundColor: AppCyberTheme.panelBackgroundStrong,
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
              side: BorderSide(color: AppCyberTheme.palette.cardBorder),
            ),
            title: const _PanelTitle(
              icon: Icons.vpn_key_outlined,
              title: 'Thông tin đăng nhập',
            ),
            content: SizedBox(
              width: 500,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      readOnly: true,
                      controller: jsonController,
                      decoration: InputDecoration(
                        labelText: 'Google Play JSON',
                        prefixIcon: const Icon(Icons.description_outlined),
                        suffixIcon: IconButton(
                          tooltip: 'Nhập JSON',
                          onPressed: () async {
                            final content = await controller
                                .pickGooglePlayJsonContent();
                            if (content == null) return;
                            setState(() {
                              googlePlayJson = content;
                              jsonLabel = 'Đã nhập JSON service-account';
                              jsonController.text = jsonLabel;
                              validationError = null;
                            });
                          },
                          icon: const Icon(Icons.file_upload_outlined),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: jksController,
                      readOnly: true,
                      decoration: InputDecoration(
                        labelText: 'JKS keystore',
                        prefixIcon: const Icon(Icons.inventory_2_outlined),
                        suffixIcon: IconButton(
                          tooltip: 'Nhập JKS',
                          onPressed: () async {
                            final path = await controller.pickJksPath();
                            if (path == null) return;
                            setState(() => jksController.text = path);
                          },
                          icon: const Icon(Icons.file_upload_outlined),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: jksPasswordController,
                      obscureText: true,
                      enableSuggestions: false,
                      autocorrect: false,
                      decoration: const InputDecoration(
                        labelText: 'Mật khẩu JKS',
                        prefixIcon: Icon(Icons.password_outlined),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: CheckboxListTile(
                            value: forceRecreateJks,
                            onChanged: isGeneratingJks
                                ? null
                                : (value) {
                                    setState(() {
                                      forceRecreateJks = value ?? false;
                                    });
                                  },
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Tạo lại JKS dù đã có'),
                            controlAffinity: ListTileControlAffinity.leading,
                          ),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          onPressed:
                              isGeneratingJks ||
                                  controller.runner.isBusy ||
                                  controller.isGeneratingAndroidKeystore.value
                              ? null
                              : () async {
                                  final manualPassword = jksPasswordController
                                      .text
                                      .trim();
                                  if (manualPassword.isNotEmpty &&
                                      manualPassword.length < 6) {
                                    setState(() {
                                      validationError =
                                          'Mật khẩu JKS phải từ 6 ký tự.';
                                    });
                                    return;
                                  }

                                  setState(() {
                                    isGeneratingJks = true;
                                    validationError = null;
                                  });
                                  final result = await controller
                                      .generateAndroidKeystore(
                                        projectPath: project.path,
                                        keyAlias: aliasController.text.trim(),
                                        storePassword: manualPassword,
                                        forceRecreate: forceRecreateJks,
                                      );
                                  if (!dialogContext.mounted) return;
                                  if (result != null) {
                                    setState(() {
                                      jksController.text = result.keystorePath;
                                      aliasController.text = result.keyAlias;
                                      jksPasswordController.text =
                                          result.storePassword;
                                      storePasswordController.text =
                                          result.storePassword;
                                      keyPasswordController.text =
                                          result.keyPassword;
                                      keyPasswordSameAsStore =
                                          result.keyPassword ==
                                          result.storePassword;
                                    });
                                  }
                                  setState(() {
                                    isGeneratingJks = false;
                                  });
                                },
                          icon: isGeneratingJks
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.vpn_key_outlined),
                          label: const Text('Tạo'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: aliasController,
                      decoration: const InputDecoration(
                        labelText: 'Key alias',
                        prefixIcon: Icon(Icons.alternate_email_outlined),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: storePasswordController,
                      obscureText: true,
                      decoration: const InputDecoration(
                        labelText: 'Mật khẩu store',
                        prefixIcon: Icon(Icons.password_outlined),
                      ),
                    ),
                    const SizedBox(height: 8),
                    CheckboxListTile(
                      value: keyPasswordSameAsStore,
                      onChanged: (value) {
                        setState(() {
                          keyPasswordSameAsStore = value ?? true;
                        });
                      },
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Mật khẩu key trùng mật khẩu store'),
                      controlAffinity: ListTileControlAffinity.leading,
                    ),
                    if (!keyPasswordSameAsStore) ...[
                      const SizedBox(height: 8),
                      TextField(
                        controller: keyPasswordController,
                        obscureText: true,
                        decoration: const InputDecoration(
                          labelText: 'Mật khẩu key',
                          prefixIcon: Icon(Icons.password_outlined),
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    CheckboxListTile(
                      value: saveSecurely,
                      onChanged: (value) {
                        setState(() => saveSecurely = value ?? true);
                      },
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Lưu an toàn cho lần chạy sau'),
                      controlAffinity: ListTileControlAffinity.leading,
                    ),
                    if (validationError != null) ...[
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          validationError!,
                          style: AppCyberTheme.dataTextStyle(
                            size: 11,
                            color: Theme.of(context).colorScheme.error,
                            weight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              OutlinedButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('Huỷ'),
              ),
              FilledButton.icon(
                onPressed: () async {
                  if (googlePlayJson == null ||
                      googlePlayJson!.trim().isEmpty) {
                    setState(() {
                      validationError =
                          'Phải có JSON service-account của Google Play.';
                    });
                    return;
                  }

                  final storePassword = storePasswordController.text.trim();
                  await controller.saveChPlayCredentials(
                    project: project,
                    credentials: ChPlayCredentials(
                      googlePlayJson: googlePlayJson,
                      jksPath: jksController.text.trim(),
                      keyAlias: aliasController.text.trim(),
                      storePassword: storePassword,
                      keyPassword: keyPasswordSameAsStore
                          ? storePassword
                          : keyPasswordController.text.trim(),
                    ),
                    saveSecurely: saveSecurely,
                  );
                  if (dialogContext.mounted) {
                    Navigator.of(dialogContext).pop();
                  }
                },
                icon: const Icon(Icons.save_outlined),
                label: const Text('Lưu'),
              ),
            ],
          );
        },
      );
    },
  );

  jsonController.dispose();
  jksController.dispose();
  jksPasswordController.dispose();
  aliasController.dispose();
  storePasswordController.dispose();
  keyPasswordController.dispose();
}

Future<void> _showAppStoreCredentialsDialog(
  BuildContext context,
  AppStoreProject project,
) async {
  final controller = Get.find<HomeController>();
  var activeProject = controller.findAppStoreProjectById(project.id) ?? project;
  final credentials = await controller.readAppStoreCredentials(
    activeProject.id,
  );
  if (!context.mounted) return;

  final keyIdController = TextEditingController(text: credentials.keyId ?? '');
  final issuerIdController = TextEditingController(
    text: credentials.issuerId ?? '',
  );
  final teamIdController = TextEditingController(
    text: credentials.teamId ?? '',
  );
  var p8PrivateKey = credentials.p8PrivateKey;
  var p8Label = credentials.hasP8PrivateKey ? 'Private key .p8 đã lưu' : '';
  final p8Controller = TextEditingController(text: p8Label);
  var inHouse = credentials.inHouse;
  var saveSecurely =
      activeProject.hasSavedRequiredCredentials ||
      !credentials.hasRequiredCredentials;
  var sharedSource = controller.sharedCredentialSourceFor(activeProject);
  final shareableSources = controller.shareableAppStoreCredentialSourcesFor(
    activeProject,
  );
  var isApplyingShare = false;
  String? validationError;

  await showDialog<void>(
    context: context,
    builder: (dialogContext) {
      return StatefulBuilder(
        builder: (context, setState) {
          final isLinked = sharedSource != null;
          final palette = AppCyberTheme.palette;
          final otherSources = shareableSources
              .where((s) => s.id != sharedSource?.id)
              .toList(growable: false);

          Future<void> applySharedSource(AppStoreProject source) async {
            if (isApplyingShare) return;
            setState(() {
              isApplyingShare = true;
              validationError = null;
            });
            try {
              await controller.shareAppStoreCredentials(
                target: activeProject,
                source: source,
              );
              if (dialogContext.mounted) {
                Navigator.of(dialogContext).pop();
              }
            } catch (error) {
              if (!dialogContext.mounted) return;
              setState(() {
                isApplyingShare = false;
                validationError = error.toString();
              });
            }
          }

          Future<void> detach({required bool keepCopy}) async {
            if (isApplyingShare) return;
            setState(() {
              isApplyingShare = true;
              validationError = null;
            });
            try {
              activeProject = await controller.detachSharedAppStoreCredentials(
                activeProject,
                keepCopy: keepCopy,
              );
              if (!dialogContext.mounted) return;
              setState(() {
                sharedSource = null;
                isApplyingShare = false;
                if (!keepCopy) {
                  p8PrivateKey = null;
                  p8Label = '';
                  p8Controller.clear();
                  keyIdController.clear();
                  issuerIdController.clear();
                  teamIdController.clear();
                  inHouse = false;
                } else {
                  p8Label = 'Private key .p8 đã tách riêng';
                  p8Controller.text = p8Label;
                }
                saveSecurely = true;
              });
            } catch (error) {
              if (!dialogContext.mounted) return;
              setState(() {
                isApplyingShare = false;
                validationError = error.toString();
              });
            }
          }

          return AlertDialog(
            backgroundColor: AppCyberTheme.panelBackgroundStrong,
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
              side: BorderSide(color: palette.cardBorder),
            ),
            title: const _PanelTitle(
              icon: Icons.vpn_key_outlined,
              title: 'Thông tin đăng nhập App Store',
            ),
            content: SizedBox(
              width: 520,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (isLinked) ...[
                      Container(
                        key: const Key('appstore-shared-credentials-banner'),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: palette.infoSoft,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: palette.infoBorder),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  Icons.link_rounded,
                                  size: 16,
                                  color: palette.info,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    'Đang dùng chung P8 với ${sharedSource!.name}',
                                    style: AppCyberTheme.uiTextStyle(
                                      size: 12,
                                      color: AppCyberTheme.textPrimary,
                                      weight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Mọi thay đổi P8 trên ${sharedSource!.name} sẽ tự đồng bộ cho ${activeProject.name}. '
                              'Muốn dùng P8 riêng mà không ảnh hưởng ${sharedSource!.name}, hãy tách bên dưới.',
                              style: AppCyberTheme.dataTextStyle(
                                size: 10.6,
                                color: AppCyberTheme.textMuted,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                OutlinedButton.icon(
                                  key: const Key('appstore-detach-keep-copy'),
                                  onPressed: isApplyingShare
                                      ? null
                                      : () => detach(keepCopy: true),
                                  icon: const Icon(Icons.copy_outlined, size: 15),
                                  label: const Text('Tách riêng (giữ bản sao)'),
                                ),
                                OutlinedButton.icon(
                                  key: const Key('appstore-detach-new-key'),
                                  onPressed: isApplyingShare
                                      ? null
                                      : () => detach(keepCopy: false),
                                  icon: const Icon(Icons.link_off_outlined, size: 15),
                                  label: const Text('Tách & nhập P8 mới'),
                                ),
                              ],
                            ),
                            if (otherSources.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: [
                                  for (final source in otherSources)
                                    ActionChip(
                                      key: Key(
                                        'appstore-dialog-share-from-${source.id}',
                                      ),
                                      avatar: const Icon(
                                        Icons.swap_horiz_rounded,
                                        size: 15,
                                      ),
                                      label: Text('Đổi sang ${source.name}'),
                                      onPressed: isApplyingShare
                                          ? null
                                          : () => applySharedSource(source),
                                    ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                    ] else if (shareableSources.isNotEmpty) ...[
                      Container(
                        key: const Key('appstore-quick-share-section'),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: palette.infoSoft.withValues(alpha: 0.7),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: palette.infoBorder),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  Icons.link_outlined,
                                  size: 16,
                                  color: palette.info,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    'Dùng chung P8 từ dự án khác (1 chạm)',
                                    style: AppCyberTheme.uiTextStyle(
                                      size: 11.8,
                                      color: AppCyberTheme.textPrimary,
                                      weight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Cùng tài khoản doanh nghiệp Apple Developer — không cần import lại file .p8.',
                              style: AppCyberTheme.dataTextStyle(
                                size: 10.5,
                                color: AppCyberTheme.textMuted,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                for (final source in shareableSources)
                                  FilledButton.tonalIcon(
                                    key: Key(
                                      'appstore-dialog-share-from-${source.id}',
                                    ),
                                    onPressed: isApplyingShare
                                        ? null
                                        : () => applySharedSource(source),
                                    icon: isApplyingShare
                                        ? const SizedBox(
                                            width: 14,
                                            height: 14,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          )
                                        : const Icon(
                                            Icons.link_outlined,
                                            size: 15,
                                          ),
                                    label: Text('Dùng chung với ${source.name}'),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(child: Divider(color: palette.line)),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            child: Text(
                              'Hoặc nhập P8 riêng',
                              style: AppCyberTheme.dataTextStyle(
                                size: 10.4,
                                color: AppCyberTheme.textMuted,
                              ),
                            ),
                          ),
                          Expanded(child: Divider(color: palette.line)),
                        ],
                      ),
                      const SizedBox(height: 10),
                    ],
                    IgnorePointer(
                      ignoring: isLinked,
                      child: Opacity(
                        opacity: isLinked ? 0.65 : 1,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            TextField(
                              readOnly: true,
                              controller: p8Controller,
                              decoration: InputDecoration(
                                labelText: '.p8 private key',
                                prefixIcon: const Icon(Icons.key_outlined),
                                suffixIcon: isLinked
                                    ? null
                                    : IconButton(
                                        tooltip: 'Nhập .p8',
                                        onPressed: () async {
                                          try {
                                            final content = await controller
                                                .pickAppStoreP8Content();
                                            if (!dialogContext.mounted ||
                                                content == null) {
                                              return;
                                            }
                                            setState(() {
                                              p8PrivateKey = content;
                                              p8Label =
                                                  'Đã nhập private key .p8';
                                              p8Controller.text = p8Label;
                                              validationError = null;
                                            });
                                          } on FormatException catch (error) {
                                            if (!dialogContext.mounted) return;
                                            setState(
                                              () => validationError =
                                                  error.message,
                                            );
                                          } catch (_) {
                                            if (!dialogContext.mounted) return;
                                            setState(() {
                                              validationError =
                                                  'Không đọc được file .p8. Hãy chọn lại file.';
                                            });
                                          }
                                        },
                                        icon: const Icon(
                                          Icons.file_upload_outlined,
                                        ),
                                      ),
                              ),
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              readOnly: isLinked,
                              controller: keyIdController,
                              decoration: const InputDecoration(
                                labelText: 'Key ID',
                                prefixIcon: Icon(Icons.badge_outlined),
                              ),
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              readOnly: isLinked,
                              controller: issuerIdController,
                              decoration: const InputDecoration(
                                labelText: 'Issuer ID',
                                prefixIcon: Icon(Icons.account_tree_outlined),
                              ),
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              readOnly: isLinked,
                              controller: teamIdController,
                              decoration: const InputDecoration(
                                labelText: 'Team ID',
                                hintText: 'Không bắt buộc',
                                prefixIcon: Icon(Icons.groups_2_outlined),
                              ),
                            ),
                            const SizedBox(height: 8),
                            CheckboxListTile(
                              value: inHouse,
                              onChanged: isLinked
                                  ? null
                                  : (value) {
                                      setState(() => inHouse = value ?? false);
                                    },
                              contentPadding: EdgeInsets.zero,
                              title: const Text('API key in-house'),
                              controlAffinity: ListTileControlAffinity.leading,
                            ),
                            if (!isLinked) ...[
                              const SizedBox(height: 8),
                              CheckboxListTile(
                                value: saveSecurely,
                                onChanged: (value) {
                                  setState(() => saveSecurely = value ?? true);
                                },
                                contentPadding: EdgeInsets.zero,
                                title: const Text(
                                  'Lưu an toàn cho lần chạy sau',
                                ),
                                controlAffinity:
                                    ListTileControlAffinity.leading,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    if (validationError != null) ...[
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          validationError!,
                          style: AppCyberTheme.dataTextStyle(
                            size: 11,
                            color: Theme.of(context).colorScheme.error,
                            weight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              OutlinedButton(
                onPressed: isApplyingShare
                    ? null
                    : () => Navigator.of(dialogContext).pop(),
                child: Text(isLinked ? 'Đóng' : 'Huỷ'),
              ),
              if (!isLinked)
                FilledButton.icon(
                  onPressed: isApplyingShare
                      ? null
                      : () async {
                          if (p8PrivateKey == null ||
                              p8PrivateKey!.trim().isEmpty) {
                            setState(() {
                              validationError = '.p8 private key is required.';
                            });
                            return;
                          }
                          if (keyIdController.text.trim().isEmpty ||
                              issuerIdController.text.trim().isEmpty) {
                            setState(() {
                              validationError =
                                  'Phải nhập Key ID và Issuer ID.';
                            });
                            return;
                          }

                          await controller.saveAppStoreCredentials(
                            project: activeProject,
                            credentials: AppStoreCredentials(
                              p8PrivateKey: p8PrivateKey,
                              keyId: keyIdController.text.trim(),
                              issuerId: issuerIdController.text.trim(),
                              teamId: teamIdController.text.trim(),
                              inHouse: inHouse,
                            ),
                            saveSecurely: saveSecurely,
                          );
                          if (dialogContext.mounted) {
                            Navigator.of(dialogContext).pop();
                          }
                        },
                  icon: const Icon(Icons.save_outlined),
                  label: const Text('Lưu'),
                ),
            ],
          );
        },
      );
    },
  );

  p8Controller.dispose();
  keyIdController.dispose();
  issuerIdController.dispose();
  teamIdController.dispose();
}

IconData _chPlayStatusIcon(ChPlayComparisonStatus status) {
  return switch (status) {
    ChPlayComparisonStatus.notChecked => Icons.hourglass_empty_outlined,
    ChPlayComparisonStatus.missingCredentials => Icons.key_off_outlined,
    ChPlayComparisonStatus.missingLocalVersion => Icons.error_outline,
    ChPlayComparisonStatus.upToDate => Icons.check_circle_outline,
    ChPlayComparisonStatus.localBehind => Icons.arrow_downward_outlined,
    ChPlayComparisonStatus.localAhead => Icons.arrow_upward_outlined,
    ChPlayComparisonStatus.failed => Icons.error_outline,
  };
}

String _chPlayStatusLabel(ChPlayComparisonStatus status) {
  return switch (status) {
    ChPlayComparisonStatus.notChecked => 'Chưa kiểm tra',
    ChPlayComparisonStatus.missingCredentials => 'Thiếu JSON',
    ChPlayComparisonStatus.missingLocalVersion => 'Version ở máy sai định dạng',
    ChPlayComparisonStatus.upToDate => 'Khớp store',
    ChPlayComparisonStatus.localBehind => 'Cũ hơn store',
    ChPlayComparisonStatus.localAhead => 'Mới hơn store',
    ChPlayComparisonStatus.failed => 'Lỗi',
  };
}

IconData _appStoreStatusIcon(AppStoreComparisonStatus status) {
  return switch (status) {
    AppStoreComparisonStatus.notChecked => Icons.hourglass_empty_outlined,
    AppStoreComparisonStatus.missingCredentials => Icons.key_off_outlined,
    AppStoreComparisonStatus.missingBundleId => Icons.badge_outlined,
    AppStoreComparisonStatus.missingLocalVersion => Icons.error_outline,
    AppStoreComparisonStatus.upToDate => Icons.check_circle_outline,
    AppStoreComparisonStatus.localBehind => Icons.arrow_downward_outlined,
    AppStoreComparisonStatus.localAhead => Icons.arrow_upward_outlined,
    AppStoreComparisonStatus.failed => Icons.error_outline,
  };
}

String _appStoreStatusLabel(AppStoreComparisonStatus status) {
  return switch (status) {
    AppStoreComparisonStatus.notChecked => 'Chưa kiểm tra',
    AppStoreComparisonStatus.missingCredentials => 'Thiếu key',
    AppStoreComparisonStatus.missingBundleId => 'Thiếu bundle ID',
    AppStoreComparisonStatus.missingLocalVersion =>
      'Version ở máy sai định dạng',
    AppStoreComparisonStatus.upToDate => 'Khớp store',
    AppStoreComparisonStatus.localBehind => 'Cũ hơn TestFlight',
    AppStoreComparisonStatus.localAhead => 'Mới hơn TestFlight',
    AppStoreComparisonStatus.failed => 'Lỗi',
  };
}

String _formatCheckedAt(DateTime? value) {
  if (value == null) return 'Chưa kiểm tra lần nào';

  String two(int number) => number.toString().padLeft(2, '0');
  return '${value.year}-${two(value.month)}-${two(value.day)} '
      '${two(value.hour)}:${two(value.minute)}';
}
