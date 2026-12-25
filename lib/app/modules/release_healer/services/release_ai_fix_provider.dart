import 'package:app_management_center/app/modules/release_healer/models/release_healer_models.dart';

/// Contract implemented by Tier 2 AI remediation backends (built-in Gemini API
/// and optional local CLI coding agents such as Claude Code, Gemini CLI, Codex).
abstract interface class ReleaseAiFixProvider {
  ReleaseAiFixProviderKind get kind;

  Future<ReleaseFixProposal?> diagnoseAndPropose({
    required ReleaseHealContext context,
    required ReleaseErrorDiagnosis diagnosis,
    required String rawOutput,
    required ReleaseHealerSettings settings,
  });
}
