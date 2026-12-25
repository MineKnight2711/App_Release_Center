import '../models/git_repo_entry.dart';

/// Canonical seed list of the 21 repositories specified in
/// `PLAN_AMC_GIT_MANAGER.md` (12 Mobile App, 3 Mini App, 2 Kiosk, 3 Legacy,
/// 1 Extended).
///
/// Maintenance status always initializes to [GitMaintenanceStatus.unknown]
/// until updated inside AMC. Only eMed Plus (#10) and eMed Go (#20) start with
/// [GitDeploymentStatus.deployed].
class GitCatalogSeed {
  const GitCatalogSeed._();

  static List<GitRepoEntry> entries() {
    GitRepoEntry make({
      required String name,
      required GitRepoGroup group,
      required String url,
      String? suggestedRelativePath,
      GitDeploymentStatus deployment = GitDeploymentStatus.unknown,
      String notes = '',
    }) {
      final key = GitRepoIdentity.canonicalKeyOf(url)!;
      return GitRepoEntry(
        key: key,
        name: name,
        group: group,
        remoteUrl: url,
        suggestedRelativePath: suggestedRelativePath,
        maintenanceStatus: GitMaintenanceStatus.unknown,
        deploymentStatus: deployment,
        notes: notes,
      );
    }

    return [
      // 1-12: Mobile App
      make(
        name: 'AutoBis',
        group: GitRepoGroup.mobileApp,
        url: 'https://github.com/escovietnam-vn/autobis_app',
      ),
      make(
        name: 'MP Car',
        group: GitRepoGroup.mobileApp,
        url: 'https://github.com/escovietnam-vn/mp_car_app',
      ),
      make(
        name: 'Numbala',
        group: GitRepoGroup.mobileApp,
        url: 'https://github.com/escovietnam-vn/numbala',
      ),
      make(
        name: 'VNeCheck HKD',
        group: GitRepoGroup.mobileApp,
        url: 'https://github.com/escovietnam-vn/vnecheck_hkd_app',
        suggestedRelativePath: 'flutter/vnecheck_hkd_app',
      ),
      make(
        name: 'VNeCheck',
        group: GitRepoGroup.mobileApp,
        url: 'https://github.com/escovietnam-vn/vnecheck_mobile_new.git',
        suggestedRelativePath: 'flutter/vnecheck_mobile_new',
      ),
      make(
        name: 'VMed Pro',
        group: GitRepoGroup.mobileApp,
        url: 'https://github.com/escovietnam-vn/vmed_pro.git',
        suggestedRelativePath: 'flutter/vmed_pro',
      ),
      make(
        name: 'Ký số CCCD',
        group: GitRepoGroup.mobileApp,
        url: 'https://github.com/escovietnam-vn/kysocccd',
        suggestedRelativePath: 'flutter/kysocccd',
      ),
      make(
        name: 'SIGLand',
        group: GitRepoGroup.mobileApp,
        url: 'https://github.com/escovietnam-vn/sigland_mobile.git',
        suggestedRelativePath: 'flutter/sigland_mobile',
      ),
      make(
        name: 'CheckR',
        group: GitRepoGroup.mobileApp,
        url: 'https://github.com/escovietnam-vn/checkr_mobile.git',
      ),
      make(
        name: 'eMed Plus',
        group: GitRepoGroup.mobileApp,
        url: 'https://github.com/escovietnam-vn/emed_plus_new',
        suggestedRelativePath: 'flutter/emed_plus_new',
        deployment: GitDeploymentStatus.deployed,
        notes: 'Đã triển khai cho trạm y tế xã, trung tâm y tế và bệnh viện tuyến tỉnh.',
      ),
      make(
        name: 'VNetrip 4.0',
        group: GitRepoGroup.mobileApp,
        url: 'https://github.com/MineKnight2711/VNetrip_4_0',
        suggestedRelativePath: 'flutter/VNetrip_4_0',
      ),
      make(
        name: 'FizaHUB Mobile',
        group: GitRepoGroup.mobileApp,
        url: 'https://github.com/escovietnam-vn/fizahub_app.git',
        suggestedRelativePath: 'flutter/fizahub_app',
        notes: 'Repo Mobile riêng (tách với FizaHUB Mini App & Legacy).',
      ),

      // 13-15: Mini App
      make(
        name: 'FizaHUB Mini App',
        group: GitRepoGroup.miniApp,
        url: 'https://github.com/escovietnam-vn/fizahub_miniapp.git',
        suggestedRelativePath: 'miniapp/fizahub_miniapp',
        notes: 'Repo Mini App riêng (tách với FizaHUB Mobile & Legacy).',
      ),
      make(
        name: 'VNetrip Mini App',
        group: GitRepoGroup.miniApp,
        url: 'https://github.com/escovietnam-vn/vnetrip_miniapp',
        suggestedRelativePath: 'miniapp/vnetrip_miniapp',
      ),
      make(
        name: 'eMed Mini App',
        group: GitRepoGroup.miniApp,
        url: 'https://github.com/escovietnam-vn/emed_miniapp',
        suggestedRelativePath: 'miniapp/emed_miniapp_with_sdk/emed_miniapp',
      ),

      // 16-17: Kiosk
      make(
        name: 'GEMR Kiosk',
        group: GitRepoGroup.kiosk,
        url: 'https://github.com/escovietnam-vn/GEMR_Kiosk',
        suggestedRelativePath: 'flutter/GEMR_Kiosk',
      ),
      make(
        name: 'eMed Kiosk',
        group: GitRepoGroup.kiosk,
        url: 'https://github.com/escovietnam-vn/kios_emed',
      ),

      // 18-20: Legacy
      make(
        name: 'VNeCheck Legacy',
        group: GitRepoGroup.legacy,
        url: 'https://github.com/escovietnam-vn/echeck',
      ),
      make(
        name: 'FizaHUB Legacy',
        group: GitRepoGroup.legacy,
        url: 'https://github.com/escovietnam-vn/fizahub_mobile',
        suggestedRelativePath: 'flutter/fizahub_mobile',
        notes: 'Repo Legacy riêng (tách với FizaHUB Mobile & Mini App).',
      ),
      make(
        name: 'eMed Go',
        group: GitRepoGroup.legacy,
        url: 'https://github.com/escovietnam-vn/emed_go',
        deployment: GitDeploymentStatus.deployed,
        notes: 'Đã triển khai cho phòng khám tư (nhóm Legacy liên quan eMed Plus & eMed v1).',
      ),

      // 21: Mở rộng
      make(
        name: 'VNetrip Shop',
        group: GitRepoGroup.extended,
        url: 'https://github.com/escovietnam-vn/vnetrip_shop',
        suggestedRelativePath: 'flutter/vnetrip_shop',
        notes: 'Nhóm Mở rộng (loại ứng dụng cụ thể chờ xác nhận).',
      ),
    ];
  }
}
