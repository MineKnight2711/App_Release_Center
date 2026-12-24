import 'package:app_management_center/app/l10n/app_l10n.dart';

/// Subscription tier for the current AMC user account.
enum ProTier { free, proMonthly, proYearly, proLifetime, founderLifetime }

extension ProTierMeta on ProTier {
  String get value => switch (this) {
    ProTier.free => 'free',
    ProTier.proMonthly => 'pro_monthly',
    ProTier.proYearly => 'pro_yearly',
    ProTier.proLifetime => 'pro_lifetime',
    ProTier.founderLifetime => 'founder_lifetime',
  };

  String get label => switch (this) {
    ProTier.free => tr('pro.tier_free'),
    ProTier.proMonthly => tr('pro.tier_monthly'),
    ProTier.proYearly => tr('pro.tier_yearly'),
    ProTier.proLifetime => tr('pro.tier_lifetime'),
    ProTier.founderLifetime => tr('pro.tier_founder'),
  };

  String get shortBadge => switch (this) {
    ProTier.free => 'FREE',
    ProTier.founderLifetime => 'PRO',
    _ => 'PRO',
  };

  bool get isProTier => this != ProTier.free;
  bool get isLifetime =>
      this == ProTier.proLifetime || this == ProTier.founderLifetime;

  static ProTier fromValue(Object? raw) {
    final value = raw?.toString().trim().toLowerCase() ?? '';
    return switch (value) {
      'pro_monthly' => ProTier.proMonthly,
      'pro_yearly' => ProTier.proYearly,
      'pro_lifetime' => ProTier.proLifetime,
      'founder_lifetime' => ProTier.founderLifetime,
      _ => ProTier.free,
    };
  }
}

/// Commercial pricing plan presented in the Paywall & Admin key generator.
class ProPlanOffer {
  const ProPlanOffer({
    required this.id,
    required this.tier,
    required this.title,
    required this.subtitle,
    required this.priceVnd,
    required this.periodLabel,
    this.durationDays,
    this.badgeText,
    this.highlighted = false,
  });

  final String id;
  final ProTier tier;
  final String title;
  final String subtitle;
  final int priceVnd;
  final String periodLabel;
  final int? durationDays;
  final String? badgeText;
  final bool highlighted;

  String get formattedPrice {
    final digits = priceVnd.toString();
    final buffer = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      final remaining = digits.length - i;
      buffer.write(digits[i]);
      if (remaining > 1 && remaining % 3 == 1) {
        buffer.write('.');
      }
    }
    return '$buffer' 'đ';
  }

  static const List<ProPlanOffer> defaults = [
    ProPlanOffer(
      id: 'pro_monthly',
      tier: ProTier.proMonthly,
      title: 'Pro Tháng',
      subtitle: 'Linh hoạt trải nghiệm trọn bộ giao diện cao cấp',
      priceVnd: 49000,
      periodLabel: '/ tháng',
      durationDays: 30,
    ),
    ProPlanOffer(
      id: 'pro_yearly',
      tier: ProTier.proYearly,
      title: 'Pro Năm',
      subtitle: 'Tiết kiệm 32% so với gói tháng',
      priceVnd: 399000,
      periodLabel: '/ năm',
      durationDays: 365,
      badgeText: 'Phổ biến',
      highlighted: true,
    ),
    ProPlanOffer(
      id: 'pro_lifetime',
      tier: ProTier.proLifetime,
      title: 'Pro Trọn đời',
      subtitle: 'Thanh toán 1 lần, mở khóa vĩnh viễn mọi theme Pro',
      priceVnd: 899000,
      periodLabel: 'một lần',
      badgeText: 'Tốt nhất',
    ),
  ];

  static ProPlanOffer byId(String id) {
    return defaults.firstWhere(
      (offer) => offer.id == id,
      orElse: () => defaults[1],
    );
  }
}

/// Effective Pro entitlement state for the signed-in account.
class ProEntitlement {
  const ProEntitlement({
    required this.tier,
    this.source = 'default',
    this.expiresAt,
    this.grantedAt,
    this.note = '',
  });

  static const free = ProEntitlement(tier: ProTier.free);

  final ProTier tier;
  final String source;
  final DateTime? expiresAt;
  final DateTime? grantedAt;
  final String note;

  bool isActive([DateTime? now]) {
    if (!tier.isProTier) return false;
    if (tier.isLifetime || expiresAt == null) return true;
    return expiresAt!.isAfter(now ?? DateTime.now());
  }

  int? remainingDays([DateTime? now]) {
    if (!isActive(now) || expiresAt == null || tier.isLifetime) return null;
    final diff = expiresAt!.difference(now ?? DateTime.now());
    return (diff.inHours / 24).ceil().clamp(1, 99999);
  }

  Map<String, Object?> toJson() => {
    'tier': tier.value,
    'source': source,
    'expiresAt': expiresAt?.toUtc().toIso8601String(),
    'grantedAt': grantedAt?.toUtc().toIso8601String(),
    'note': note,
  };

  factory ProEntitlement.fromJson(Map<String, Object?> json) {
    return ProEntitlement(
      tier: ProTierMeta.fromValue(json['tier']),
      source: json['source']?.toString() ?? 'server',
      expiresAt: _parseDate(json['expiresAt']),
      grantedAt: _parseDate(json['grantedAt']),
      note: json['note']?.toString() ?? '',
    );
  }
}

/// Bank receiving details used to generate standard EMVCo VietQR payloads.
class VietQrPaymentConfig {
  const VietQrPaymentConfig({
    this.bankBin = '',
    this.bankShortName = '',
    this.accountNumber = '',
    this.accountName = '',
    this.supportContact = '',
  });

  final String bankBin;
  final String bankShortName;
  final String accountNumber;
  final String accountName;
  final String supportContact;

  bool get isConfigured =>
      bankBin.trim().isNotEmpty && accountNumber.trim().isNotEmpty;

  Map<String, Object?> toJson() => {
    'bankBin': bankBin,
    'bankShortName': bankShortName,
    'accountNumber': accountNumber,
    'accountName': accountName,
    'supportContact': supportContact,
  };

  factory VietQrPaymentConfig.fromJson(Map<String, Object?> json) {
    return VietQrPaymentConfig(
      bankBin: json['bankBin']?.toString().trim() ?? '',
      bankShortName: json['bankShortName']?.toString().trim() ?? '',
      accountNumber: json['accountNumber']?.toString().trim() ?? '',
      accountName: json['accountName']?.toString().trim() ?? '',
      supportContact: json['supportContact']?.toString().trim() ?? '',
    );
  }
}

/// Admin record of an issued Pro License Key.
class ProLicenseKeyRecord {
  const ProLicenseKeyRecord({
    required this.id,
    required this.codePrefix,
    required this.planId,
    this.durationDays,
    this.note = '',
    this.status = 'active',
    this.createdAt,
    this.redeemedByEmail = '',
    this.redeemedAt,
    this.rawCode,
  });

  final String id;
  final String codePrefix;
  final String planId;
  final int? durationDays;
  final String note;
  final String status;
  final DateTime? createdAt;
  final String redeemedByEmail;
  final DateTime? redeemedAt;

  /// Only populated immediately after creation so the admin can copy & share it.
  final String? rawCode;

  bool get isActive => status == 'active';
  bool get isRedeemed => status == 'redeemed';
  bool get isRevoked => status == 'revoked';

  factory ProLicenseKeyRecord.fromJson(Map<String, Object?> json) {
    return ProLicenseKeyRecord(
      id: json['id']?.toString() ?? '',
      codePrefix: json['codePrefix']?.toString() ?? '',
      planId: json['planId']?.toString() ?? 'pro_yearly',
      durationDays: json['durationDays'] is num
          ? (json['durationDays'] as num).toInt()
          : null,
      note: json['note']?.toString() ?? '',
      status: json['status']?.toString() ?? 'active',
      createdAt: _parseDate(json['createdAt']),
      redeemedByEmail: json['redeemedByEmail']?.toString() ?? '',
      redeemedAt: _parseDate(json['redeemedAt']),
      rawCode: json['code']?.toString(),
    );
  }
}

DateTime? _parseDate(Object? value) {
  final raw = value?.toString().trim();
  if (raw == null || raw.isEmpty) return null;
  return DateTime.tryParse(raw)?.toLocal();
}
