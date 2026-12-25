part of '../home_view.dart';

class _ProjectTaskMeta {
  const _ProjectTaskMeta({
    required this.action,
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final _ExtendedAction action;
  final IconData icon;
  final String title;
  final String subtitle;
}

/// Dedicated 4th tab inside the Automation panel surfacing all 7 project-scoped
/// Git, Flutter, and Android CI/CD tasks as crisp, readable action cards
/// instead of burying them at the bottom of a clipped dropdown menu.
class _ProjectTasksPanel extends GetView<HomeController> {
  const _ProjectTasksPanel();

  List<_ProjectTaskMeta> _gitAndFlutterTasks() => <_ProjectTaskMeta>[
    _ProjectTaskMeta(
      action: _ExtendedAction.pullRemoteBranch,
      icon: Icons.call_received_outlined,
      title: tr('tasks.pull_branch'),
      subtitle: tr('tasks.pull_branch_sub'),
    ),
    _ProjectTaskMeta(
      action: _ExtendedAction.flutterClean,
      icon: Icons.cleaning_services_outlined,
      title: tr('tasks.flutter_clean'),
      subtitle: tr('tasks.flutter_clean_sub'),
    ),
    _ProjectTaskMeta(
      action: _ExtendedAction.flutterPubGet,
      icon: Icons.download_for_offline_outlined,
      title: tr('tasks.flutter_pub_get'),
      subtitle: tr('tasks.flutter_pub_get_sub'),
    ),
    _ProjectTaskMeta(
      action: _ExtendedAction.updateFastlaneWithGem,
      icon: Icons.system_update_alt_outlined,
      title: tr('tasks.update_fastlane'),
      subtitle: tr('tasks.update_fastlane_sub'),
    ),
  ];

  List<_ProjectTaskMeta> _androidSetupTasks() => <_ProjectTaskMeta>[
    _ProjectTaskMeta(
      action: _ExtendedAction.cloneAndroidCicd,
      icon: Icons.android_outlined,
      title: tr('tasks.clone_cicd'),
      subtitle: tr('tasks.clone_cicd_sub'),
    ),
    _ProjectTaskMeta(
      action: _ExtendedAction.cloneAndroidCicdFallback,
      icon: Icons.low_priority_outlined,
      title: tr('tasks.clone_cicd_fallback'),
      subtitle: tr('tasks.clone_cicd_fallback_sub'),
    ),
    _ProjectTaskMeta(
      action: _ExtendedAction.generateAndroidJks,
      icon: Icons.vpn_key_outlined,
      title: tr('tasks.generate_jks'),
      subtitle: tr('tasks.generate_jks_sub'),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      AppLocaleService.currentLanguage;
      final project = controller.project.value;
      final busy =
          controller.runner.isBusy ||
          controller.isGeneratingAndroidKeystore.value;
      final enabled = project != null && !busy;

      return LayoutBuilder(
        builder: (context, constraints) {
          final columns = constraints.maxWidth >= 560 ? 2 : 1;
          return SingleChildScrollView(
            key: const Key('project-tasks-panel'),
            padding: const EdgeInsets.only(right: 2, bottom: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _HudCardShell(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.account_tree_outlined,
                          size: 18,
                          color: AppCyberTheme.palette.accent,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                tr('tools.git_manager_title'),
                                style: Theme.of(context).textTheme.titleSmall
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                              Text(
                                tr('tools.git_manager_sub'),
                                style: AppCyberTheme.uiTextStyle(
                                  size: 11.5,
                                  color: AppCyberTheme.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.tonalIcon(
                          key: const Key('tasks-open-git-manager'),
                          onPressed: () => unawaited(showGitManager(context)),
                          icon: const Icon(Icons.open_in_new, size: 15),
                          label: Text(trBi('Mở Git Manager', 'Open Git Manager')),
                        ),
                      ],
                    ),
                  ),
                ),
                if (project == null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _HudCardShell(
                      padding: const EdgeInsets.all(10),
                      child: Row(
                        children: [
                          Icon(
                            Icons.info_outline,
                            size: 17,
                            color: AppCyberTheme.textMuted,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              tr('tasks.select_project_hint'),
                              style: AppCyberTheme.uiTextStyle(
                                size: 12,
                                color: AppCyberTheme.textMuted,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                _buildGroup(
                  context,
                  title: tr('tasks.group_flutter_git'),
                  icon: Icons.terminal_outlined,
                  tasks: _gitAndFlutterTasks(),
                  enabled: enabled,
                  columns: columns,
                ),
                const SizedBox(height: 14),
                _buildGroup(
                  context,
                  title: tr('tasks.group_android_cicd'),
                  icon: Icons.build_circle_outlined,
                  tasks: _androidSetupTasks(),
                  enabled: enabled,
                  columns: columns,
                ),
              ],
            ),
          );
        },
      );
    });
  }

  Widget _buildGroup(
    BuildContext context, {
    required String title,
    required IconData icon,
    required List<_ProjectTaskMeta> tasks,
    required bool enabled,
    required int columns,
  }) {
    final palette = AppCyberTheme.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 15, color: palette.accent),
            const SizedBox(width: 6),
            Text(
              title.toUpperCase(),
              style: AppCyberTheme.dataTextStyle(
                size: 10.4,
                color: AppCyberTheme.textMuted,
                weight: FontWeight.w800,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: 10,
            mainAxisSpacing: 10,
            mainAxisExtent: 84,
          ),
          itemCount: tasks.length,
          itemBuilder: (context, index) {
            final task = tasks[index];
            return _ProjectTaskCard(
              task: task,
              enabled: enabled,
              onTap: () => unawaited(_runExtendedAction(context, task.action)),
            );
          },
        ),
      ],
    );
  }
}

class _ProjectTaskCard extends StatelessWidget {
  const _ProjectTaskCard({
    required this.task,
    required this.enabled,
    required this.onTap,
  });

  final _ProjectTaskMeta task;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    return Opacity(
      opacity: enabled ? 1 : 0.48,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: Key('project-task-${task.action.name}'),
          borderRadius: BorderRadius.circular(9),
          onTap: enabled ? onTap : null,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: AppCyberTheme.gridShellDecoration(),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  width: 34,
                  height: 34,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: palette.accent.withValues(alpha: 0.13),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: palette.accent.withValues(alpha: 0.34),
                    ),
                  ),
                  child: Icon(task.icon, size: 18, color: palette.accent),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        task.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        task.subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppCyberTheme.uiTextStyle(
                          size: 11.3,
                          color: AppCyberTheme.textMuted,
                          height: 1.3,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Icon(
                  Icons.play_arrow_rounded,
                  size: 18,
                  color: enabled ? palette.accent : AppCyberTheme.textMuted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
