part of '../home_view.dart';

/// Semantic categories used to organize all standalone AMC modules in the
/// Tools Hub dashboard instead of one giant overflowing dropdown.
enum _AppToolGroup {
  devQa(Icons.developer_board_outlined),
  systemSecurity(Icons.shield_outlined),
  workPersonal(Icons.widgets_outlined);

  const _AppToolGroup(this.icon);

  final IconData icon;

  String get title => switch (this) {
    _AppToolGroup.devQa => tr('tools.group_dev_qa'),
    _AppToolGroup.systemSecurity => tr('tools.group_system_security'),
    _AppToolGroup.workPersonal => tr('tools.group_work_personal'),
  };
}

/// Single source of truth describing one standalone AMC module for the
/// Activity Rail, Tools Hub grid, Desktop Settings pin manager, and
/// `_ShellWorkspaceHost`.
class _AppToolEntry {
  const _AppToolEntry({
    required this.id,
    required this.group,
    required this.icon,
    required this.title,
    required this.shortLabel,
    required this.subtitle,
    required this.keywords,
    required this.open,
    required this.buildEmbedded,
    this.keepAlive = true,
  });

  final String id;
  final _AppToolGroup group;
  final IconData icon;
  final String title;
  final String shortLabel;
  final String subtitle;
  final List<String> keywords;
  final bool keepAlive;
  final Future<void> Function(BuildContext context) open;
  final Widget Function(BuildContext context, AppShellController shell)
  buildEmbedded;

  Color accentColor(AppPalette palette) {
    return switch (group) {
      _AppToolGroup.devQa => palette.accent,
      _AppToolGroup.systemSecurity => palette.success,
      _AppToolGroup.workPersonal => palette.info,
    };
  }
}

/// All standalone modules currently available in this AMC desktop session.
List<_AppToolEntry> _availableAppTools() {
  return [
    _AppToolEntry(
      id: 'gitManager',
      group: _AppToolGroup.devQa,
      icon: Icons.account_tree_outlined,
      title: tr('tools.git_manager_title'),
      shortLabel: tr('tools.git_manager_short'),
      subtitle: tr('tools.git_manager_sub'),
      keywords: const [
        'git',
        'repo',
        'github',
        'branch',
        'commit',
        'diff',
        'push',
        'pull',
        'pr',
        'stash',
        'merge',
        'clone',
      ],
      open: showGitManager,
      buildEmbedded: (context, shell) => const GitManagerView(embedded: true),
    ),
    _AppToolEntry(
      id: 'apiTool',
      group: _AppToolGroup.devQa,
      icon: Icons.api_outlined,
      title: 'API Tool',
      shortLabel: 'API Tool',
      subtitle: tr('tools.api_tool_sub'),
      keywords: const ['http', 'rest', 'postman', 'curl', 'request'],
      open: showApiToolDialog,
      buildEmbedded: (context, shell) => _ApiToolDialog(
        embedded: true,
        onClose: () => shell.closeTool('apiTool'),
      ),
    ),
    _AppToolEntry(
      id: 'apiMonitor',
      group: _AppToolGroup.devQa,
      icon: Icons.query_stats_outlined,
      title: 'API Monitor',
      shortLabel: 'Monitor',
      subtitle: tr('tools.api_monitor_sub'),
      keywords: const ['dashboard', 'giam sat', 'uptime', 'status'],
      open: showApiMonitorDialog,
      buildEmbedded: (context, shell) {
        final fallbackUrl = Get.isRegistered<ApiMonitorService>()
            ? Get.find<ApiMonitorService>().dashboardUrl.value.trim()
            : ApiMonitorService.defaultDashboardUrl;
        return _ApiMonitorWorkspace(
          embedded: true,
          initialUrl: shell.apiMonitorInitialUrl.value ?? fallbackUrl,
          onClose: () => shell.closeTool('apiMonitor'),
        );
      },
    ),
    _AppToolEntry(
      id: 'bundleCheck',
      group: _AppToolGroup.devQa,
      icon: Icons.fact_check_outlined,
      title: tr('tools.bundle_check_title'),
      shortLabel: 'AAB',
      subtitle: tr('tools.bundle_check_sub'),
      keywords: const ['aab', 'apk', 'bundle', 'chu ky', 'release', 'android'],
      open: showBundleCheck,
      buildEmbedded: (context, shell) => const BundleCheckView(embedded: true),
    ),
    _AppToolEntry(
      id: 'flutterMigration',
      group: _AppToolGroup.devQa,
      icon: Icons.upgrade_rounded,
      title: tr('tools.flutter_migration_title'),
      shortLabel: tr('tools.flutter_migration_short'),
      subtitle: tr('tools.flutter_migration_sub'),
      keywords: const [
        'migration',
        'migrate',
        'nang cap',
        'flutter',
        'android',
        'gradle',
        'agp',
        'kotlin',
        'jdk',
        '3.50.3',
        'material_ui',
        'cupertino_ui',
        'l10n',
      ],
      open: showFlutterMigration,
      buildEmbedded: (context, shell) => FlutterMigrationView(
        embedded: true,
        onClose: () => shell.closeTool('flutterMigration'),
      ),
    ),
    _AppToolEntry(
      id: 'releaseErrorLedger',
      group: _AppToolGroup.devQa,
      icon: Icons.troubleshoot_outlined,
      title: trBi('Sổ lỗi Release', 'Release Error Ledger'),
      shortLabel: trBi('Sổ lỗi', 'Errors'),
      subtitle: trBi(
        'Thống kê loại lỗi build/upload, lịch sử tự sửa và rollback',
        'Classified build/upload error ledger, auto-heal history & rollback',
      ),
      keywords: const [
        'error',
        'loi',
        'ledger',
        'heal',
        'auto',
        'gradle',
        'podfile',
        'fastlane',
        'release',
      ],
      open: (context) => showReleaseErrorLedger(
        context,
        projectPath: Get.find<HomeController>().project.value?.path,
      ),
      buildEmbedded: (context, shell) => ReleaseErrorLedgerView(
        embedded: true,
        initialProjectPath: Get.find<HomeController>().project.value?.path,
        onClose: () => shell.closeTool('releaseErrorLedger'),
      ),
    ),
    _AppToolEntry(
      id: 'planStudio',
      group: _AppToolGroup.workPersonal,
      icon: Icons.view_kanban_outlined,
      title: tr('tools.plan_studio_title'),
      shortLabel: 'Plan',
      subtitle: tr('tools.plan_studio_sub'),
      keywords: const ['kanban', 'plan', 'task', 'note', 'cong viec', 'nhac'],
      open: (context) => showPlanStudio(
        context,
        projectPath: Get.find<HomeController>().project.value?.path,
      ),
      buildEmbedded: (context, shell) => PlanStudioView(
        embedded: true,
        initialProjectPath:
            shell.planProjectPath.value ??
            Get.find<HomeController>().project.value?.path,
        initialItemId: shell.planInitialItemId.value,
        onClose: () => shell.closeTool('planStudio'),
      ),
    ),
    _AppToolEntry(
      id: 'diskCleaner',
      group: _AppToolGroup.systemSecurity,
      icon: Icons.cleaning_services_outlined,
      title: tr('tools.disk_cleaner_title'),
      shortLabel: tr('tools.disk_cleaner_short'),
      subtitle: tr('tools.disk_cleaner_sub'),
      keywords: const [
        'disk',
        'o cung',
        'windows',
        'macos',
        'android',
        'ios',
        'adb',
        'cache',
        'anh trung',
        'bo nho',
      ],
      open: showDiskCleaner,
      buildEmbedded: (context, shell) {
        final tabIdx = shell.diskCleanerInitialTab.value;
        final initialTab = tabIdx == DiskCleanerTab.mobile.index
            ? DiskCleanerTab.mobile
            : ((Platform.isMacOS || Platform.isWindows)
                  ? DiskCleanerTab.computer
                  : DiskCleanerTab.mobile);
        return DiskCleanerView(embedded: true, initialTab: initialTab);
      },
    ),
    _AppToolEntry(
      id: 'mailCleaner',
      group: _AppToolGroup.systemSecurity,
      icon: Icons.mark_email_unread_outlined,
      title: tr('tools.mail_cleaner_title'),
      shortLabel: tr('tools.mail_cleaner_short'),
      subtitle: tr('tools.mail_cleaner_sub'),
      keywords: const ['mail', 'email', 'imap', 'gmail', 'thu rac'],
      open: showMailCleaner,
      buildEmbedded: (context, shell) => const MailCleanerView(embedded: true),
    ),
    _AppToolEntry(
      id: 'safe',
      group: _AppToolGroup.systemSecurity,
      icon: Icons.lock_outline_rounded,
      title: tr('tools.safe_title'),
      shortLabel: tr('tools.safe_title'),
      subtitle: tr('tools.safe_sub'),
      keywords: const ['vault', 'mat khau', 'secret', 'key', 'env'],
      keepAlive: false,
      open: showSafe,
      buildEmbedded: (context, shell) => const SafeView(embedded: true),
    ),
    _AppToolEntry(
      id: 'appGuard',
      group: _AppToolGroup.systemSecurity,
      icon: Icons.app_blocking_outlined,
      title: tr('tools.app_guard_title'),
      shortLabel: tr('tools.app_guard_short'),
      subtitle: tr('tools.app_guard_sub'),
      keywords: const ['guard', 'lock', 'khoa', 'bao mat'],
      keepAlive: false,
      open: showAppGuard,
      buildEmbedded: (context, shell) => const AppGuardView(embedded: true),
    ),
    _AppToolEntry(
      id: 'flowFin',
      group: _AppToolGroup.workPersonal,
      icon: Icons.account_balance_wallet_outlined,
      title: 'FlowFin',
      shortLabel: 'FlowFin',
      subtitle: tr('tools.flowfin_sub'),
      keywords: const ['tai chinh', 'vi', 'chi tieu', 'ngan sach'],
      open: showFlowFinDialog,
      buildEmbedded: (context, shell) => _FlowFinDialog(
        embedded: true,
        onClose: () => shell.closeTool('flowFin'),
      ),
    ),
    if (Get.isRegistered<GoldRepository>())
      _AppToolEntry(
        id: 'goldPrice',
        group: _AppToolGroup.workPersonal,
        icon: Icons.monetization_on_outlined,
        title: tr('tools.gold_price_title'),
        shortLabel: tr('tools.gold_price_short'),
        subtitle: tr('tools.gold_price_sub'),
        keywords: const ['vang', 'sjc', 'xang', 'petrolimex', 'widget'],
        open: showGoldPrices,
        buildEmbedded: (context, shell) => _EmbeddedGoldWorkspace(
          initialAssetName: shell.marketInitialAsset.value,
          onClose: () => shell.closeTool('goldPrice'),
        ),
      ),
    if (Get.isRegistered<FeatureAnalyticsService>() &&
        Get.find<FeatureAnalyticsService>().canView.value)
      _AppToolEntry(
        id: 'analytics',
        group: _AppToolGroup.workPersonal,
        icon: Icons.insights_outlined,
        title: tr('tools.analytics_title'),
        shortLabel: tr('tools.analytics_short'),
        subtitle: tr('tools.analytics_sub'),
        keywords: const ['analytics', 'thong ke', 'su dung', 'dashboard'],
        open: showFeatureAnalytics,
        buildEmbedded: (context, shell) => AnalyticsView(
          service: Get.find<FeatureAnalyticsService>(),
          embedded: true,
        ),
      ),
  ];
}

_AppToolEntry? _findAppToolById(String id) {
  for (final tool in _availableAppTools()) {
    if (tool.id == id) return tool;
  }
  if (id == 'analytics' && Get.isRegistered<FeatureAnalyticsService>()) {
    return _AppToolEntry(
      id: 'analytics',
      group: _AppToolGroup.workPersonal,
      icon: Icons.insights_outlined,
      title: 'Thống kê sử dụng',
      shortLabel: 'Thống kê',
      subtitle: 'Mức sử dụng tính năng theo người dùng và nhóm trong AMC.',
      keywords: const ['analytics', 'thong ke', 'su dung', 'dashboard'],
      open: showFeatureAnalytics,
      buildEmbedded: (context, shell) => AnalyticsView(
        service: Get.find<FeatureAnalyticsService>(),
        embedded: true,
      ),
    );
  }
  return null;
}

List<SettingsPinnedToolOption> _settingsPinnedToolOptions() {
  return _availableAppTools()
      .map(
        (tool) => SettingsPinnedToolOption(
          id: tool.id,
          title: tool.title,
          subtitle: tool.subtitle,
          icon: tool.icon,
        ),
      )
      .toList(growable: false);
}

/// Keeps one [GoldController] and optional [FuelController] alive for the
/// lifetime of the embedded Giá vàng & xăng tab.
class _EmbeddedGoldWorkspace extends StatefulWidget {
  const _EmbeddedGoldWorkspace({this.initialAssetName, required this.onClose});

  final String? initialAssetName;
  final VoidCallback onClose;

  @override
  State<_EmbeddedGoldWorkspace> createState() => _EmbeddedGoldWorkspaceState();
}

class _EmbeddedGoldWorkspaceState extends State<_EmbeddedGoldWorkspace> {
  late final GoldController _goldController;
  FuelController? _fuelController;
  GoldWidgetService? _widgetService;

  @override
  void initState() {
    super.initState();
    _goldController = GoldController(Get.find<GoldRepository>());
    if (Get.isRegistered<FuelRepository>()) {
      _fuelController = FuelController(Get.find<FuelRepository>());
    }
    if (Get.isRegistered<GoldWidgetService>()) {
      _widgetService = Get.find<GoldWidgetService>();
    }
  }

  @override
  Widget build(BuildContext context) {
    final initialAsset = widget.initialAssetName == MarketAsset.fuel.name
        ? MarketAsset.fuel
        : widget.initialAssetName == MarketAsset.gold.name
        ? MarketAsset.gold
        : null;
    return GoldDialog(
      embedded: true,
      controller: _goldController,
      fuelController: _fuelController,
      initialAsset: initialAsset,
      widgetService: _widgetService,
      onClose: widget.onClose,
    );
  }
}
