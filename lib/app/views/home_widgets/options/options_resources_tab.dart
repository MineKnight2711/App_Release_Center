part of '../../home_view.dart';

enum _ResourceCatalogViewFilter { all, resources, passwords }

class _ResourceOptions extends StatelessWidget {
  const _ResourceOptions();

  @override
  Widget build(BuildContext context) {
    return const Column(
      key: Key('resource-options'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _PanelTitle(icon: Icons.inventory_2_outlined, title: 'Tài nguyên'),
        SizedBox(height: 10),
        _SafeScanHint(),
        SizedBox(height: 10),
        _ResourceCatalogOptions(),
      ],
    );
  }
}

/// Where collecting a project's env files and keys went: the safe's folder
/// scan, which covers many projects at once and keeps them encrypted.
class _SafeScanHint extends StatelessWidget {
  const _SafeScanHint();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return KeyedSubtree(
      key: const Key('resource-safe-hint'),
      child: _HudCardShell(
        padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
        child: Row(
          children: [
            Icon(
              Icons.lock_outline_rounded,
              size: 18,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Gom .env, keystore, service account? Dùng Két sắt → Dò thư mục: '
                'dò nhiều project một lúc và cất đã mã hoá.',
                style: theme.textTheme.bodySmall,
              ),
            ),
            TextButton(
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              onPressed: () => showSafe(context),
              child: const Text('Mở két'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ResourceCatalogOptions extends StatefulWidget {
  const _ResourceCatalogOptions();

  @override
  State<_ResourceCatalogOptions> createState() =>
      _ResourceCatalogOptionsState();
}

class _ResourceCatalogOptionsState extends State<_ResourceCatalogOptions> {
  _ResourceCatalogViewFilter _viewFilter = _ResourceCatalogViewFilter.all;

  HomeController get controller => Get.find<HomeController>();

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final resources = controller.filteredResourceCatalogItems;
      final passwords = controller.filteredResourcePasswordEntries;
      final hasProject = controller.canUseResourceCatalog;
      final isBusy = controller.isResourceCatalogBusy;
      final showResources =
          _viewFilter == _ResourceCatalogViewFilter.all ||
          _viewFilter == _ResourceCatalogViewFilter.resources;
      final showPasswords =
          _viewFilter == _ResourceCatalogViewFilter.all ||
          _viewFilter == _ResourceCatalogViewFilter.passwords;

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _HudCardShell(
            active: isBusy,
            padding: const EdgeInsets.all(10),
            child: Column(
              children: [
                if (hasProject) ...[
                  _ResourceSectionFilterBar(
                    selected: _viewFilter,
                    resourceCount: resources.length,
                    passwordCount: passwords.length,
                    onSelected: (value) => setState(() => _viewFilter = value),
                  ),
                  const SizedBox(height: 8),
                ],
                TextField(
                  key: const Key('resource-catalog-search'),
                  controller: controller.resourceCatalogSearchController,
                  enabled: hasProject,
                  style: AppCyberTheme.dataTextStyle(
                    size: 11.3,
                    color: AppCyberTheme.textPrimary,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Tìm trong danh mục',
                    prefixIcon: Icon(Icons.search_outlined),
                  ),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<ResourceCatalogKind?>(
                  key: const Key('resource-catalog-kind-filter'),
                  initialValue: controller.selectedResourceCatalogKind.value,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Loại',
                    prefixIcon: Icon(Icons.category_outlined),
                  ),
                  items: [
                    const DropdownMenuItem<ResourceCatalogKind?>(
                      value: null,
                      child: Text(
                        'Mọi loại',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    for (final kind in ResourceCatalogKind.values)
                      DropdownMenuItem<ResourceCatalogKind?>(
                        value: kind,
                        child: Text(
                          kind.label,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: hasProject
                      ? controller.setResourceCatalogKindFilter
                      : null,
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        key: const Key('resource-catalog-add-resource'),
                        onPressed: hasProject && !isBusy
                            ? () => _editResource(context)
                            : null,
                        icon: const Icon(Icons.add_link_outlined, size: 17),
                        label: const Text(
                          'Tài nguyên',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.icon(
                        key: const Key('resource-catalog-add-password'),
                        onPressed: hasProject && !isBusy
                            ? () => _editPassword(context)
                            : null,
                        icon: const Icon(Icons.password_outlined, size: 17),
                        label: const Text(
                          'Mật khẩu',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const Key('resource-catalog-import'),
                        onPressed: hasProject && !isBusy
                            ? controller.importResourceCatalogExcel
                            : null,
                        icon: controller.isImportingResourceCatalog.value
                            ? const SizedBox.square(
                                dimension: 15,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.upload_file_outlined, size: 17),
                        label: const Text('Nhập'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const Key('resource-catalog-export'),
                        onPressed: hasProject && !isBusy
                            ? controller.exportResourceCatalogExcel
                            : null,
                        icon: controller.isExportingResourceCatalog.value
                            ? const SizedBox.square(
                                dimension: 15,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.download_outlined, size: 17),
                        label: const Text('Xuất'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (controller.resourceCatalogStatus.value.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              controller.resourceCatalogStatus.value,
              style: AppCyberTheme.dataTextStyle(
                size: 10.6,
                color: AppCyberTheme.textMuted,
                weight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: 10),
          if (!hasProject)
            const _ResourceEmptyState(
              icon: Icons.folder_open_outlined,
              label: 'Chọn một dự án để quản lý danh mục',
            )
          else ...[
            if (showResources) ...[
              _ResourceCatalogSectionHeader(
                icon: Icons.link_outlined,
                label: 'Tài nguyên',
                count: resources.length,
              ),
              const SizedBox(height: 8),
              if (resources.isEmpty)
                const _ResourceEmptyState(
                  icon: Icons.link_off_outlined,
                  label: 'Danh mục chưa có tài nguyên nào',
                )
              else
                for (final item in resources)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _ResourceCatalogItemTile(
                      item: item,
                      onEdit: () => _editResource(context, item),
                    ),
                  ),
            ],
            if (showResources && showPasswords) const SizedBox(height: 4),
            if (showPasswords) ...[
              _ResourceCatalogSectionHeader(
                icon: Icons.password_outlined,
                label: 'Mật khẩu',
                count: passwords.length,
              ),
              const SizedBox(height: 8),
              if (passwords.isEmpty)
                const _ResourceEmptyState(
                  icon: Icons.no_encryption_outlined,
                  label: 'Chưa có mật khẩu nào',
                )
              else
                for (final entry in passwords)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _ResourcePasswordEntryTile(
                      entry: entry,
                      onEdit: () => _editPassword(context, entry),
                    ),
                  ),
            ],
          ],
        ],
      );
    });
  }

  Future<void> _editResource(
    BuildContext context, [
    ResourceCatalogItem? item,
  ]) async {
    final result = await showDialog<ResourceCatalogItem>(
      context: context,
      builder: (_) => _ResourceCatalogItemDialog(item: item),
    );
    if (result != null) {
      await controller.upsertResourceCatalogItem(result);
    }
  }

  Future<void> _editPassword(
    BuildContext context, [
    ResourcePasswordEntry? entry,
  ]) async {
    final result = await showDialog<_ResourcePasswordDialogResult>(
      context: context,
      builder: (_) => _ResourcePasswordEntryDialog(entry: entry),
    );
    if (result != null) {
      await controller.upsertResourcePasswordEntry(
        result.entry,
        password: result.password,
      );
    }
  }
}

class _ResourceSectionFilterBar extends StatelessWidget {
  const _ResourceSectionFilterBar({
    required this.selected,
    required this.resourceCount,
    required this.passwordCount,
    required this.onSelected,
  });

  final _ResourceCatalogViewFilter selected;
  final int resourceCount;
  final int passwordCount;
  final ValueChanged<_ResourceCatalogViewFilter> onSelected;

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    return Container(
      key: const Key('resource-view-filter'),
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: AppCyberTheme.panelBackgroundStrong.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: palette.line),
      ),
      child: Row(
        children: [
          _filterChip(
            key: const Key('resource-filter-all'),
            filter: _ResourceCatalogViewFilter.all,
            label: 'Tất cả (${resourceCount + passwordCount})',
          ),
          const SizedBox(width: 4),
          _filterChip(
            key: const Key('resource-filter-resources'),
            filter: _ResourceCatalogViewFilter.resources,
            label: 'Tài nguyên ($resourceCount)',
          ),
          const SizedBox(width: 4),
          _filterChip(
            key: const Key('resource-filter-passwords'),
            filter: _ResourceCatalogViewFilter.passwords,
            label: 'Mật khẩu ($passwordCount)',
          ),
        ],
      ),
    );
  }

  Widget _filterChip({
    required Key key,
    required _ResourceCatalogViewFilter filter,
    required String label,
  }) {
    final active = selected == filter;
    final palette = AppCyberTheme.palette;
    return Expanded(
      child: InkWell(
        key: key,
        borderRadius: BorderRadius.circular(6),
        onTap: () => onSelected(filter),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active
                ? palette.accent.withValues(alpha: 0.18)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: active
                  ? palette.accent.withValues(alpha: 0.55)
                  : Colors.transparent,
            ),
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppCyberTheme.uiTextStyle(
              size: 10.6,
              weight: active ? FontWeight.w700 : FontWeight.w600,
              color: active ? palette.accent : AppCyberTheme.textMuted,
            ),
          ),
        ),
      ),
    );
  }
}

class _ResourceCatalogSectionHeader extends StatelessWidget {
  const _ResourceCatalogSectionHeader({
    required this.icon,
    required this.label,
    required this.count,
  });

  final IconData icon;
  final String label;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 16, color: AppCyberTheme.textMuted),
        const SizedBox(width: 6),
        Text(
          label,
          style: AppCyberTheme.dataTextStyle(
            size: 11.3,
            color: AppCyberTheme.textPrimary,
            weight: FontWeight.w800,
          ),
        ),
        const SizedBox(width: 6),
        _MetaChip(icon: Icons.tag_outlined, label: count.toString()),
      ],
    );
  }
}

class _ResourceEmptyState extends StatelessWidget {
  const _ResourceEmptyState({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return _HudCardShell(
      padding: const EdgeInsets.all(10),
      child: Row(
        children: [
          Icon(icon, size: 17),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: AppCyberTheme.dataTextStyle(
                size: 10.8,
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

class _ResourceCatalogItemTile extends GetView<HomeController> {
  const _ResourceCatalogItemTile({required this.item, required this.onEdit});

  final ResourceCatalogItem item;
  final VoidCallback onEdit;

  static const _actionConstraints = BoxConstraints.tightFor(
    width: 30,
    height: 30,
  );

  @override
  Widget build(BuildContext context) {
    final location = item.hasUrl ? item.url : item.localPath;

    return _HudCardShell(
      padding: const EdgeInsets.fromLTRB(10, 9, 8, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(_resourceCatalogKindIcon(item.kind), size: 17),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  item.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppCyberTheme.dataTextStyle(
                    size: 11.2,
                    color: AppCyberTheme.textPrimary,
                    weight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _MetaChip(
                icon: _resourceCatalogKindIcon(item.kind),
                label: item.kind.label,
                highlighted: true,
              ),
              if (item.environment.trim().isNotEmpty)
                _MetaChip(
                  icon: Icons.public_outlined,
                  label: item.environment,
                ),
              if (item.owner.trim().isNotEmpty)
                _MetaChip(icon: Icons.person_outline, label: item.owner),
            ],
          ),
          if (location.trim().isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              location,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppCyberTheme.dataTextStyle(
                size: 10.4,
                color: AppCyberTheme.textMuted,
                weight: FontWeight.w600,
              ),
            ),
          ],
          if (item.tags.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              item.tags.join(', '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppCyberTheme.dataTextStyle(
                size: 10.2,
                color: AppCyberTheme.textMuted,
              ),
            ),
          ],
          const SizedBox(height: 6),
          Divider(height: 1, color: AppCyberTheme.palette.line),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              IconButton(
                tooltip: 'Mở tài nguyên',
                padding: EdgeInsets.zero,
                constraints: _actionConstraints,
                visualDensity: VisualDensity.compact,
                onPressed: location.trim().isEmpty
                    ? null
                    : () => controller.openResourceCatalogItem(item),
                icon: const Icon(Icons.open_in_new_outlined, size: 17),
              ),
              IconButton(
                tooltip: 'Sao chép tài nguyên',
                padding: EdgeInsets.zero,
                constraints: _actionConstraints,
                visualDensity: VisualDensity.compact,
                onPressed: location.trim().isEmpty
                    ? null
                    : () => controller.copyResourceCatalogValue(location),
                icon: const Icon(Icons.copy_outlined, size: 17),
              ),
              IconButton(
                tooltip: 'Sửa tài nguyên',
                padding: EdgeInsets.zero,
                constraints: _actionConstraints,
                visualDensity: VisualDensity.compact,
                onPressed: onEdit,
                icon: const Icon(Icons.edit_outlined, size: 17),
              ),
              IconButton(
                tooltip: 'Xoá tài nguyên',
                padding: EdgeInsets.zero,
                constraints: _actionConstraints,
                visualDensity: VisualDensity.compact,
                onPressed: () => controller.deleteResourceCatalogItem(item),
                icon: const Icon(Icons.delete_outline, size: 17),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ResourcePasswordEntryTile extends GetView<HomeController> {
  const _ResourcePasswordEntryTile({required this.entry, required this.onEdit});

  final ResourcePasswordEntry entry;
  final VoidCallback onEdit;

  static const _actionConstraints = BoxConstraints.tightFor(
    width: 30,
    height: 30,
  );

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final revealed = controller.revealedResourcePasswordIds.contains(
        entry.id,
      );
      final password = controller.revealedResourcePasswords[entry.id] ?? '';

      return _HudCardShell(
        padding: const EdgeInsets.fromLTRB(10, 9, 8, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.password_outlined, size: 17),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    entry.site,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppCyberTheme.dataTextStyle(
                      size: 11.2,
                      color: AppCyberTheme.textPrimary,
                      weight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Table(
              columnWidths: const {
                0: FixedColumnWidth(92),
                1: FlexColumnWidth(),
              },
              defaultVerticalAlignment: TableCellVerticalAlignment.middle,
              children: [
                _passwordTableRow('URL', entry.loginUrl),
                _passwordTableRow('Tài khoản', entry.username),
                _passwordTableRow('Mật khẩu', revealed ? password : '********'),
                if (entry.environment.trim().isNotEmpty)
                  _passwordTableRow('Môi trường', entry.environment),
                if (entry.owner.trim().isNotEmpty)
                  _passwordTableRow('Người phụ trách', entry.owner),
                if (entry.twoFactorLocation.trim().isNotEmpty)
                  _passwordTableRow('2FA', entry.twoFactorLocation),
              ],
            ),
            if (entry.tags.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                entry.tags.join(', '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppCyberTheme.dataTextStyle(
                  size: 10.2,
                  color: AppCyberTheme.textMuted,
                ),
              ),
            ],
            const SizedBox(height: 6),
            Divider(height: 1, color: AppCyberTheme.palette.line),
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                IconButton(
                  tooltip: 'Mở trang đăng nhập',
                  padding: EdgeInsets.zero,
                  constraints: _actionConstraints,
                  visualDensity: VisualDensity.compact,
                  onPressed: entry.hasLoginUrl
                      ? () => controller.openResourcePasswordLogin(entry)
                      : null,
                  icon: const Icon(Icons.open_in_new_outlined, size: 17),
                ),
                IconButton(
                  tooltip: 'Sao chép mật khẩu',
                  padding: EdgeInsets.zero,
                  constraints: _actionConstraints,
                  visualDensity: VisualDensity.compact,
                  onPressed: () => controller.copyResourcePassword(entry),
                  icon: const Icon(Icons.copy_outlined, size: 17),
                ),
                IconButton(
                  tooltip: revealed ? 'Ẩn mật khẩu' : 'Hiện mật khẩu',
                  padding: EdgeInsets.zero,
                  constraints: _actionConstraints,
                  visualDensity: VisualDensity.compact,
                  onPressed: () => revealed
                      ? controller.hideResourcePassword(entry.id)
                      : controller.revealResourcePassword(entry),
                  icon: Icon(
                    revealed
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                    size: 17,
                  ),
                ),
                IconButton(
                  tooltip: 'Sửa mật khẩu',
                  padding: EdgeInsets.zero,
                  constraints: _actionConstraints,
                  visualDensity: VisualDensity.compact,
                  onPressed: onEdit,
                  icon: const Icon(Icons.edit_outlined, size: 17),
                ),
                IconButton(
                  tooltip: 'Xoá mật khẩu',
                  padding: EdgeInsets.zero,
                  constraints: _actionConstraints,
                  visualDensity: VisualDensity.compact,
                  onPressed: () =>
                      controller.deleteResourcePasswordEntry(entry),
                  icon: const Icon(Icons.delete_outline, size: 17),
                ),
              ],
            ),
          ],
        ),
      );
    });
  }

  TableRow _passwordTableRow(String label, String value) {
    return TableRow(
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(
            label,
            style: AppCyberTheme.dataTextStyle(
              size: 10,
              color: AppCyberTheme.textMuted,
              weight: FontWeight.w700,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(
            value.trim().isEmpty ? '-' : value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppCyberTheme.dataTextStyle(
              size: 10.4,
              color: AppCyberTheme.textPrimary,
              weight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}

class _ResourceCatalogItemDialog extends StatefulWidget {
  const _ResourceCatalogItemDialog({this.item});

  final ResourceCatalogItem? item;

  @override
  State<_ResourceCatalogItemDialog> createState() =>
      _ResourceCatalogItemDialogState();
}

class _ResourceCatalogItemDialogState
    extends State<_ResourceCatalogItemDialog> {
  late ResourceCatalogKind _kind;
  late final TextEditingController _titleController;
  late final TextEditingController _urlController;
  late final TextEditingController _pathController;
  late final TextEditingController _environmentController;
  late final TextEditingController _ownerController;
  late final TextEditingController _notesController;
  late final TextEditingController _tagsController;

  @override
  void initState() {
    super.initState();
    final item = widget.item;
    _kind = item?.kind ?? ResourceCatalogKind.summaryLink;
    _titleController = TextEditingController(text: item?.title ?? '');
    _urlController = TextEditingController(text: item?.url ?? '');
    _pathController = TextEditingController(text: item?.localPath ?? '');
    _environmentController = TextEditingController(
      text: item?.environment ?? '',
    );
    _ownerController = TextEditingController(text: item?.owner ?? '');
    _notesController = TextEditingController(text: item?.notes ?? '');
    _tagsController = TextEditingController(text: item?.tags.join(', ') ?? '');
  }

  @override
  void dispose() {
    _titleController.dispose();
    _urlController.dispose();
    _pathController.dispose();
    _environmentController.dispose();
    _ownerController.dispose();
    _notesController.dispose();
    _tagsController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.item == null ? 'Tài nguyên mới' : 'Sửa tài nguyên'),
      content: SingleChildScrollView(
        child: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<ResourceCatalogKind>(
                initialValue: _kind,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Loại',
                  prefixIcon: Icon(Icons.category_outlined),
                ),
                items: [
                  for (final kind in ResourceCatalogKind.values)
                    DropdownMenuItem<ResourceCatalogKind>(
                      value: kind,
                      child: Text(kind.label),
                    ),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _kind = value);
                },
              ),
              const SizedBox(height: 8),
              _dialogField(_titleController, 'Tiêu đề', Icons.title_outlined),
              const SizedBox(height: 8),
              _dialogField(_urlController, 'URL', Icons.link_outlined),
              const SizedBox(height: 8),
              _dialogField(
                _pathController,
                'Đường dẫn máy',
                Icons.folder_outlined,
              ),
              const SizedBox(height: 8),
              _dialogField(
                _environmentController,
                'Môi trường',
                Icons.public_outlined,
              ),
              const SizedBox(height: 8),
              _dialogField(
                _ownerController,
                'Người phụ trách',
                Icons.person_outline,
              ),
              const SizedBox(height: 8),
              _dialogField(_notesController, 'Ghi chú', Icons.notes_outlined),
              const SizedBox(height: 8),
              _dialogField(_tagsController, 'Tag', Icons.tag_outlined),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Huỷ'),
        ),
        FilledButton(onPressed: _save, child: const Text('Lưu')),
      ],
    );
  }

  Widget _dialogField(
    TextEditingController controller,
    String label,
    IconData icon,
  ) {
    return TextField(
      controller: controller,
      decoration: InputDecoration(labelText: label, prefixIcon: Icon(icon)),
    );
  }

  void _save() {
    Navigator.of(context).pop(
      ResourceCatalogItem(
        id: widget.item?.id ?? '',
        kind: _kind,
        title: _titleController.text,
        url: _urlController.text,
        localPath: _pathController.text,
        environment: _environmentController.text,
        owner: _ownerController.text,
        notes: _notesController.text,
        tags: _tagsController.text.split(','),
        updatedAt: widget.item?.updatedAt ?? DateTime.now().toUtc(),
      ),
    );
  }
}

class _ResourcePasswordEntryDialog extends StatefulWidget {
  const _ResourcePasswordEntryDialog({this.entry});

  final ResourcePasswordEntry? entry;

  @override
  State<_ResourcePasswordEntryDialog> createState() =>
      _ResourcePasswordEntryDialogState();
}

class _ResourcePasswordEntryDialogState
    extends State<_ResourcePasswordEntryDialog> {
  late final TextEditingController _siteController;
  late final TextEditingController _urlController;
  late final TextEditingController _usernameController;
  late final TextEditingController _passwordController;
  late final TextEditingController _environmentController;
  late final TextEditingController _ownerController;
  late final TextEditingController _twoFactorController;
  late final TextEditingController _notesController;
  late final TextEditingController _tagsController;

  @override
  void initState() {
    super.initState();
    final entry = widget.entry;
    _siteController = TextEditingController(text: entry?.site ?? '');
    _urlController = TextEditingController(text: entry?.loginUrl ?? '');
    _usernameController = TextEditingController(text: entry?.username ?? '');
    _passwordController = TextEditingController();
    _environmentController = TextEditingController(
      text: entry?.environment ?? '',
    );
    _ownerController = TextEditingController(text: entry?.owner ?? '');
    _twoFactorController = TextEditingController(
      text: entry?.twoFactorLocation ?? '',
    );
    _notesController = TextEditingController(text: entry?.notes ?? '');
    _tagsController = TextEditingController(text: entry?.tags.join(', ') ?? '');
  }

  @override
  void dispose() {
    _siteController.dispose();
    _urlController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _environmentController.dispose();
    _ownerController.dispose();
    _twoFactorController.dispose();
    _notesController.dispose();
    _tagsController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.entry == null ? 'Mật khẩu mới' : 'Sửa mật khẩu'),
      content: SingleChildScrollView(
        child: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _dialogField(_siteController, 'Trang', Icons.language_outlined),
              const SizedBox(height: 8),
              _dialogField(
                _urlController,
                'URL đăng nhập',
                Icons.link_outlined,
              ),
              const SizedBox(height: 8),
              _dialogField(
                _usernameController,
                'Tài khoản/email',
                Icons.person_outline,
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _passwordController,
                obscureText: true,
                enableSuggestions: false,
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: 'Mật khẩu',
                  prefixIcon: Icon(Icons.password_outlined),
                ),
              ),
              const SizedBox(height: 8),
              _dialogField(
                _environmentController,
                'Môi trường',
                Icons.public_outlined,
              ),
              const SizedBox(height: 8),
              _dialogField(
                _ownerController,
                'Người phụ trách',
                Icons.person_outline,
              ),
              const SizedBox(height: 8),
              _dialogField(
                _twoFactorController,
                'Nơi lấy mã 2FA',
                Icons.verified_user_outlined,
              ),
              const SizedBox(height: 8),
              _dialogField(_notesController, 'Ghi chú', Icons.notes_outlined),
              const SizedBox(height: 8),
              _dialogField(_tagsController, 'Tag', Icons.tag_outlined),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Huỷ'),
        ),
        FilledButton(onPressed: _save, child: const Text('Lưu')),
      ],
    );
  }

  Widget _dialogField(
    TextEditingController controller,
    String label,
    IconData icon,
  ) {
    return TextField(
      controller: controller,
      decoration: InputDecoration(labelText: label, prefixIcon: Icon(icon)),
    );
  }

  void _save() {
    final existing = widget.entry;
    final rawPassword = _passwordController.text;
    Navigator.of(context).pop(
      _ResourcePasswordDialogResult(
        entry: ResourcePasswordEntry(
          id: existing?.id ?? '',
          secretKey: existing?.secretKey ?? '',
          site: _siteController.text,
          loginUrl: _urlController.text,
          username: _usernameController.text,
          environment: _environmentController.text,
          owner: _ownerController.text,
          twoFactorLocation: _twoFactorController.text,
          notes: _notesController.text,
          tags: _tagsController.text.split(','),
          updatedAt: existing?.updatedAt ?? DateTime.now().toUtc(),
        ),
        password: existing != null && rawPassword.isEmpty ? null : rawPassword,
      ),
    );
  }
}

class _ResourcePasswordDialogResult {
  const _ResourcePasswordDialogResult({
    required this.entry,
    required this.password,
  });

  final ResourcePasswordEntry entry;
  final String? password;
}

IconData _resourceCatalogKindIcon(ResourceCatalogKind kind) {
  return switch (kind) {
    ResourceCatalogKind.summaryLink => Icons.dashboard_customize_outlined,
    ResourceCatalogKind.googleSheet => Icons.table_chart_outlined,
    ResourceCatalogKind.driveFolder => Icons.drive_folder_upload_outlined,
    ResourceCatalogKind.driveFile => Icons.insert_drive_file_outlined,
    ResourceCatalogKind.resourceDocument => Icons.inventory_2_outlined,
    ResourceCatalogKind.figma => Icons.design_services_outlined,
    ResourceCatalogKind.playConsole => Icons.shop_2_outlined,
    ResourceCatalogKind.appStoreConnect => Icons.app_shortcut_outlined,
    ResourceCatalogKind.cicd => Icons.account_tree_outlined,
    ResourceCatalogKind.repository => Icons.source_outlined,
    ResourceCatalogKind.backendAdmin => Icons.admin_panel_settings_outlined,
    ResourceCatalogKind.apiDocs => Icons.integration_instructions_outlined,
    ResourceCatalogKind.analyticsCrash => Icons.monitor_heart_outlined,
    ResourceCatalogKind.authProvider => Icons.verified_user_outlined,
    ResourceCatalogKind.payment => Icons.payments_outlined,
    ResourceCatalogKind.deepLinkDomain => Icons.link_outlined,
    ResourceCatalogKind.signingCertificate => Icons.workspace_premium_outlined,
    ResourceCatalogKind.qaDevice => Icons.devices_outlined,
    ResourceCatalogKind.testAccount => Icons.manage_accounts_outlined,
    ResourceCatalogKind.legal => Icons.policy_outlined,
    ResourceCatalogKind.releaseRunbook => Icons.fact_check_outlined,
    ResourceCatalogKind.other => Icons.bookmark_border_outlined,
  };
}
