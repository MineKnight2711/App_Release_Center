import 'package:app_management_center/app/l10n/app_l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

class PrivacyPolicyLink extends StatelessWidget {
  const PrivacyPolicyLink({super.key});

  @override
  Widget build(BuildContext context) {
    final title = trBi('Chính sách riêng tư', 'Privacy Policy');
    final url = Uri.https(
      'mineknight2711.github.io',
      '/App_Release_Center/',
    ).replace(fragment: trBi('privacy-vi', 'privacy-en'));

    return TextButton.icon(
      onPressed: () async {
        try {
          if (await launchUrl(url, mode: LaunchMode.externalApplication)) {
            return;
          }
        } on PlatformException {
          // Let the user copy the URL if the system cannot open a browser.
        }
        if (!context.mounted) return;
        await showDialog<void>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text(title),
            content: SelectableText(url.toString()),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: Text(trBi('Đóng', 'Close')),
              ),
            ],
          ),
        );
      },
      icon: const Icon(Icons.open_in_new, size: 16),
      label: Text(title),
    );
  }
}
