import 'package:app_management_center/app/l10n/app_l10n.dart';
import 'package:app_management_center/app/theme/cyber_theme.dart';
import 'package:flutter/material.dart';

import '../models/migration_models.dart';

/// Shows the exact publisher Android SDK license texts from `repository2-3.xml`
/// and requires explicit user review & acceptance before `sdkmanager` installs
/// Android SDK packages.
Future<Set<String>?> showAndroidLicenseReviewDialog(
  BuildContext context, {
  required List<AndroidLicenseAgreement> licenses,
}) {
  return showDialog<Set<String>>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _AndroidLicenseReviewDialog(licenses: licenses),
  );
}

class _AndroidLicenseReviewDialog extends StatefulWidget {
  const _AndroidLicenseReviewDialog({required this.licenses});

  final List<AndroidLicenseAgreement> licenses;

  @override
  State<_AndroidLicenseReviewDialog> createState() =>
      _AndroidLicenseReviewDialogState();
}

class _AndroidLicenseReviewDialogState
    extends State<_AndroidLicenseReviewDialog> {
  final Set<String> _acceptedIds = <String>{};
  int _selectedIndex = 0;

  bool get _allAccepted =>
      widget.licenses.every((l) => _acceptedIds.contains(l.id));

  @override
  Widget build(BuildContext context) {
    final palette = AppCyberTheme.palette;
    final current = widget.licenses[_selectedIndex];

    return Dialog(
      key: const Key('migration-android-license-dialog'),
      backgroundColor: AppCyberTheme.panelBackgroundStrong,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: palette.dialogBorder),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820, maxHeight: 620),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(18, 14, 14, 14),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: palette.line)),
              ),
              child: Row(
                children: [
                  Icon(Icons.gavel_outlined, size: 20, color: palette.accent),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          trBi(
                            'Đọc và chấp nhận License Android SDK',
                            'Review & Accept Android SDK Licenses',
                          ),
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          trBi(
                            'Cần đọc và xác nhận toàn bộ ${widget.licenses.length} điều khoản dưới đây trước khi AMC tải & cài gói vào Android SDK root.',
                            'Review and accept all ${widget.licenses.length} agreements below before AMC installs Android SDK packages.',
                          ),
                          style: AppCyberTheme.uiTextStyle(
                            size: 11.5,
                            color: palette.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(null),
                    icon: const Icon(Icons.close, size: 18),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: 240,
                    child: Container(
                      decoration: BoxDecoration(
                        border: Border(right: BorderSide(color: palette.line)),
                      ),
                      child: ListView.builder(
                        padding: const EdgeInsets.all(8),
                        itemCount: widget.licenses.length,
                        itemBuilder: (context, idx) {
                          final lic = widget.licenses[idx];
                          final selected = idx == _selectedIndex;
                          final accepted = _acceptedIds.contains(lic.id);
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(8),
                              onTap: () => setState(() => _selectedIndex = idx),
                              child: Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: selected
                                      ? palette.accent.withValues(alpha: 0.14)
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: selected
                                        ? palette.accent.withValues(alpha: 0.5)
                                        : palette.line,
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      accepted
                                          ? Icons.check_circle_rounded
                                          : Icons.radio_button_unchecked,
                                      size: 16,
                                      color: accepted
                                          ? palette.success
                                          : palette.textMuted,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            lic.title,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: AppCyberTheme.uiTextStyle(
                                              size: 11.8,
                                              weight: FontWeight.w600,
                                            ),
                                          ),
                                          if (lic.packageIds.isNotEmpty)
                                            Text(
                                              lic.packageIds.join(', '),
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: AppCyberTheme.dataTextStyle(
                                                size: 10,
                                                color: palette.textMuted,
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            border: Border(
                              bottom: BorderSide(color: palette.line),
                            ),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  current.title,
                                  style: Theme.of(context).textTheme.titleSmall
                                      ?.copyWith(fontWeight: FontWeight.w700),
                                ),
                              ),
                              Checkbox(
                                key: Key('license-accept-${current.id}'),
                                value: _acceptedIds.contains(current.id),
                                onChanged: (v) {
                                  setState(() {
                                    if (v == true) {
                                      _acceptedIds.add(current.id);
                                    } else {
                                      _acceptedIds.remove(current.id);
                                    }
                                  });
                                },
                              ),
                              Text(
                                trBi('Đồng ý điều khoản này', 'Accept'),
                                style: AppCyberTheme.uiTextStyle(
                                  size: 12,
                                  weight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Expanded(
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.all(14),
                            child: SelectableText(
                              current.body.isEmpty
                                  ? current.id
                                  : current.body,
                              style: AppCyberTheme.dataTextStyle(
                                size: 11.4,
                                color: palette.textPrimary,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: palette.line)),
              ),
              child: Row(
                children: [
                  TextButton(
                    onPressed: () {
                      setState(() {
                        for (final l in widget.licenses) {
                          _acceptedIds.add(l.id);
                        }
                      });
                    },
                    child: Text(
                      trBi(
                        'Đánh dấu đã đọc tất cả (${widget.licenses.length})',
                        'Accept all (${widget.licenses.length})',
                      ),
                    ),
                  ),
                  const Spacer(),
                  OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(null),
                    child: Text(trBi('Huỷ', 'Cancel')),
                  ),
                  const SizedBox(width: 10),
                  FilledButton.icon(
                    key: const Key('migration-android-license-confirm'),
                    onPressed: _allAccepted
                        ? () => Navigator.of(context).pop(_acceptedIds)
                        : null,
                    icon: const Icon(Icons.check_rounded, size: 17),
                    label: Text(
                      trBi(
                        'Chấp nhận & Tiếp tục cài',
                        'Accept & Install SDK',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
