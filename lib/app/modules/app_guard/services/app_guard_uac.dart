import 'dart:convert';
import 'dart:io';

typedef AppGuardProcessRunner =
    Future<ProcessResult> Function(String executable, List<String> arguments);

/// Whether Windows asks for the account password before giving out
/// administrator rights.
///
/// With the default UAC setting an administrator only clicks "Yes", and
/// administrator rights end App Guard, delete its settings or stop any
/// service. Asking for the password is what makes the lock mean something on
/// an account that is an administrator — which a Windows Home owner's
/// account almost always is.
class AppGuardUac {
  AppGuardUac({AppGuardProcessRunner? run}) : _run = run ?? Process.run;

  static const key =
      r'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System';

  /// ConsentPromptBehaviorAdmin: 1 asks for credentials on the secure
  /// desktop; 5 is the Windows default (consent only).
  static const credentials = 1;
  static const windowsDefault = 5;

  final AppGuardProcessRunner _run;

  bool get supported => Platform.isWindows;

  static int? parse(String output) {
    final match = RegExp(
      r'ConsentPromptBehaviorAdmin\s+REG_DWORD\s+0x([0-9a-fA-F]+)',
    ).firstMatch(output);
    return match == null ? null : int.tryParse(match.group(1)!, radix: 16);
  }

  Future<bool> requiresPassword() async {
    if (!supported) return false;
    final result = await _run('reg', [
      'query',
      key,
      '/v',
      'ConsentPromptBehaviorAdmin',
    ]);
    if (result.exitCode != 0) return false;
    final value = parse('${result.stdout}');
    return value == 1 || value == 3;
  }

  /// Changes the setting through one UAC prompt. Throws when the prompt was
  /// declined or the write failed.
  Future<void> setRequiresPassword(bool required) async {
    final value = required ? credentials : windowsDefault;
    const path =
        r'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System';
    final script = [
      "Set-ItemProperty -LiteralPath '$path' -Name ConsentPromptBehaviorAdmin -Value $value -Type DWord",
      "Set-ItemProperty -LiteralPath '$path' -Name PromptOnSecureDesktop -Value 1 -Type DWord",
    ].join('; ');
    final encoded = base64Encode([
      for (final unit in script.codeUnits) ...[unit & 0xff, unit >> 8],
    ]);
    final result = await _run('powershell.exe', [
      '-NoProfile',
      '-Command',
      "\$p = Start-Process powershell.exe -Verb RunAs -Wait -PassThru "
          "-WindowStyle Hidden -ArgumentList '-NoProfile','-EncodedCommand','$encoded'; "
          'exit \$p.ExitCode',
    ]);
    if (result.exitCode != 0 || await requiresPassword() != required) {
      throw const AppGuardUacException(
        'Windows chưa đổi cài đặt UAC (có thể yêu cầu quyền quản trị đã bị từ chối).',
      );
    }
  }
}

class AppGuardUacException implements Exception {
  const AppGuardUacException(this.message);
  final String message;
  @override
  String toString() => message;
}
