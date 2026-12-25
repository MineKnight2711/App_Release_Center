import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../../services/ch_play_credential_store_service.dart';
import '../models/git_repo_entry.dart';
import '../models/git_repo_state.dart';

class GitHubAccountStatus {
  const GitHubAccountStatus({
    required this.authenticated,
    this.login = '',
    this.scopes = const [],
    this.error,
  });

  final bool authenticated;
  final String login;
  final List<String> scopes;
  final String? error;
}

class GitHubRepoAccessStatus {
  const GitHubRepoAccessStatus({
    required this.accessible,
    this.canPush = false,
    this.isPrivate = false,
    this.defaultBranch = '',
    this.error,
  });

  final bool accessible;
  final bool canPush;
  final bool isPrivate;
  final String defaultBranch;
  final String? error;
}

class GitHubPullRequestResult {
  const GitHubPullRequestResult({
    required this.number,
    required this.htmlUrl,
    required this.title,
    required this.head,
    required this.base,
    this.alreadyExisted = false,
  });

  final int number;
  final String htmlUrl;
  final String title;
  final String head;
  final String base;
  final bool alreadyExisted;
}

/// Manages GitHub PAT storage (OS keychain) and REST API operations for
/// verifying repo permissions and creating/locating Pull Requests across BOTH
/// Direct and Mac App Store AMC builds.
class GitHubPrService {
  GitHubPrService({
    SecureKeyValueStore? secureStore,
    http.Client? httpClient,
    Uri? apiBaseUri,
  }) : _secureStore = secureStore ?? FlutterSecureKeyValueStore(),
       _http = httpClient ?? http.Client(),
       _apiBase = apiBaseUri ?? Uri.parse('https://api.github.com');

  static const _tokenKey = 'amc.git_manager.github_pat';

  final SecureKeyValueStore _secureStore;
  final http.Client _http;
  final Uri _apiBase;

  Future<String?> readToken() async {
    final raw = await _secureStore.read(key: _tokenKey);
    final trimmed = raw?.trim() ?? '';
    return trimmed.isEmpty ? null : trimmed;
  }

  Future<void> saveToken(String token) async {
    final trimmed = token.trim();
    if (trimmed.isEmpty) {
      await _secureStore.delete(key: _tokenKey);
      return;
    }
    await _secureStore.write(key: _tokenKey, value: trimmed);
  }

  Future<void> clearToken() => _secureStore.delete(key: _tokenKey);

  Map<String, String> _headers(String token) => {
    'Accept': 'application/vnd.github+json',
    'Authorization': 'Bearer $token',
    'X-GitHub-Api-Version': '2022-11-28',
    'User-Agent': 'AMC-Git-Manager',
    'Content-Type': 'application/json',
  };

  /// Verifies the stored (or supplied) GitHub token and returns account login
  /// and granted OAuth scopes.
  Future<GitHubAccountStatus> verifyAuth({String? token}) async {
    final activeToken = (token ?? await readToken())?.trim() ?? '';
    if (activeToken.isEmpty) {
      return const GitHubAccountStatus(
        authenticated: false,
        error: 'Chưa cấu hình GitHub token.',
      );
    }
    try {
      final response = await _http.get(
        _apiBase.resolve('/user'),
        headers: _headers(activeToken),
      );
      if (response.statusCode == 200) {
        final map = jsonDecode(response.body) as Map<String, Object?>;
        final rawScopes = response.headers['x-oauth-scopes'] ?? '';
        final scopes = rawScopes
            .split(',')
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toList(growable: false);
        return GitHubAccountStatus(
          authenticated: true,
          login: (map['login'] as String?) ?? '',
          scopes: scopes,
        );
      }
      return GitHubAccountStatus(
        authenticated: false,
        error: _extractApiError(response, fallback: 'Token GitHub không hợp lệ'),
      );
    } catch (e) {
      return GitHubAccountStatus(
        authenticated: false,
        error: 'Không kết nối được GitHub: $e',
      );
    }
  }

  /// Checks whether the signed-in GitHub token has read/push access to [repo].
  Future<GitHubRepoAccessStatus> checkRepoAccess(
    GitRepoIdentity repo, {
    String? token,
  }) async {
    final activeToken = (token ?? await readToken())?.trim() ?? '';
    if (activeToken.isEmpty) {
      return const GitHubRepoAccessStatus(
        accessible: false,
        error: 'Cần đăng nhập GitHub token để kiểm tra quyền truy cập repo.',
      );
    }
    try {
      final response = await _http.get(
        _apiBase.resolve('/repos/${repo.owner}/${repo.repo}'),
        headers: _headers(activeToken),
      );
      if (response.statusCode == 200) {
        final map = jsonDecode(response.body) as Map<String, Object?>;
        final perms = map['permissions'] is Map
            ? Map<String, Object?>.from(map['permissions'] as Map)
            : const <String, Object?>{};
        return GitHubRepoAccessStatus(
          accessible: true,
          canPush: perms['push'] == true || perms['admin'] == true,
          isPrivate: map['private'] == true,
          defaultBranch: (map['default_branch'] as String?) ?? '',
        );
      }
      return GitHubRepoAccessStatus(
        accessible: false,
        error: _extractApiError(
          response,
          fallback: 'Không có quyền truy cập ${repo.fullName}',
        ),
      );
    } catch (e) {
      return GitHubRepoAccessStatus(
        accessible: false,
        error: 'Lỗi kiểm tra quyền GitHub: $e',
      );
    }
  }

  /// Creates a Pull Request on GitHub (`POST /repos/{owner}/{repo}/pulls`).
  ///
  /// If an open PR already exists for `head` -> `base`, cleanly locates and
  /// returns it with [GitHubPullRequestResult.alreadyExisted] set to `true`.
  Future<GitHubPullRequestResult> createPullRequest({
    required GitRepoIdentity repo,
    required String title,
    required String head,
    required String base,
    String body = '',
    bool draft = false,
    String? token,
  }) async {
    final activeToken = (token ?? await readToken())?.trim() ?? '';
    if (activeToken.isEmpty) {
      throw const GitOperationException(
        'Chưa nhập GitHub Personal Access Token để tạo Pull Request.',
        code: 'github_auth_required',
      );
    }
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty) {
      throw const GitOperationException('Tiêu đề PR không được để trống.');
    }

    final response = await _http.post(
      _apiBase.resolve('/repos/${repo.owner}/${repo.repo}/pulls'),
      headers: _headers(activeToken),
      body: jsonEncode({
        'title': cleanTitle,
        'head': head.trim(),
        'base': base.trim(),
        'body': body,
        'draft': draft,
      }),
    );

    if (response.statusCode == 201 || response.statusCode == 200) {
      final data = jsonDecode(response.body) as Map<String, Object?>;
      return GitHubPullRequestResult(
        number: (data['number'] as num?)?.toInt() ?? 0,
        htmlUrl: (data['html_url'] as String?) ?? '',
        title: (data['title'] as String?) ?? cleanTitle,
        head: head.trim(),
        base: base.trim(),
      );
    }

    // Detect "A pull request already exists for ..." (HTTP 422) and fetch it.
    if (response.statusCode == 422) {
      final existing = await findOpenPullRequest(
        repo: repo,
        head: head,
        base: base,
        token: activeToken,
      );
      if (existing != null) return existing;
    }

    throw GitOperationException(
      _extractApiError(response, fallback: 'Không tạo được Pull Request'),
      code: 'github_pr_failed',
    );
  }

  Future<GitHubPullRequestResult?> findOpenPullRequest({
    required GitRepoIdentity repo,
    required String head,
    required String base,
    String? token,
  }) async {
    final activeToken = (token ?? await readToken())?.trim() ?? '';
    if (activeToken.isEmpty) return null;
    final headQuery = head.contains(':') ? head.trim() : '${repo.owner}:${head.trim()}';
    final uri = _apiBase
        .resolve('/repos/${repo.owner}/${repo.repo}/pulls')
        .replace(
          queryParameters: {
            'state': 'open',
            'head': headQuery,
            'base': base.trim(),
          },
        );
    final res = await _http.get(uri, headers: _headers(activeToken));
    if (res.statusCode != 200) return null;
    final decoded = jsonDecode(res.body);
    if (decoded is! List || decoded.isEmpty) return null;
    final first = Map<String, Object?>.from(decoded.first as Map);
    return GitHubPullRequestResult(
      number: (first['number'] as num?)?.toInt() ?? 0,
      htmlUrl: (first['html_url'] as String?) ?? '',
      title: (first['title'] as String?) ?? '',
      head: head.trim(),
      base: base.trim(),
      alreadyExisted: true,
    );
  }

  String _extractApiError(http.Response response, {required String fallback}) {
    try {
      final body = jsonDecode(response.body);
      if (body is Map) {
        final msg = (body['message'] as String?)?.trim() ?? '';
        final errors = body['errors'];
        final detail = errors is List
            ? errors
                  .whereType<Map>()
                  .map((e) => (e['message'] as String?)?.trim() ?? '')
                  .where((m) => m.isNotEmpty)
                  .join('; ')
            : '';
        if (detail.isNotEmpty && msg.isNotEmpty) {
          return '$msg ($detail) [HTTP ${response.statusCode}]';
        }
        if (msg.isNotEmpty) return '$msg [HTTP ${response.statusCode}]';
      }
    } catch (_) {}
    return '$fallback (HTTP ${response.statusCode})';
  }
}
