#if AMC_MAC_STORE
import Foundation
import libgit2

struct StoreGitFailure: LocalizedError {
  let code: String
  let message: String
  var errorDescription: String? { message }
}

private final class CredentialBox {
  let token: String
  init(_ token: String) { self.token = token }
}

private final class StringCollector {
  var value = ""
}

private final class StashCollector {
  var items: [[String: Any]] = []
}

private func storeGitCredentialCallback(
  out: UnsafeMutablePointer<UnsafeMutablePointer<git_credential>?>?,
  url: UnsafePointer<CChar>?,
  usernameFromUrl: UnsafePointer<CChar>?,
  allowedTypes: UInt32,
  payload: UnsafeMutableRawPointer?
) -> Int32 {
  guard let payload = payload,
        (allowedTypes & GIT_CREDENTIAL_USERPASS_PLAINTEXT.rawValue) != 0 else {
    return GIT_PASSTHROUGH.rawValue
  }
  let box = Unmanaged<CredentialBox>.fromOpaque(payload).takeUnretainedValue()
  if box.token.isEmpty { return GIT_PASSTHROUGH.rawValue }
  return git_credential_userpass_plaintext_new(out, "x-access-token", box.token)
}

private func storeGitDiffLineCallback(
  delta: UnsafePointer<git_diff_delta>?,
  hunk: UnsafePointer<git_diff_hunk>?,
  line: UnsafePointer<git_diff_line>?,
  payload: UnsafeMutableRawPointer?
) -> Int32 {
  guard let line = line?.pointee, let payload = payload else { return 0 }
  let collector = Unmanaged<StringCollector>.fromOpaque(payload).takeUnretainedValue()
  let origin = Character(UnicodeScalar(UInt8(bitPattern: line.origin)))
  if origin == "+" || origin == "-" || origin == " " {
    collector.value.append(origin)
  }
  if let ptr = line.content, line.content_len > 0 {
    let data = Data(bytes: ptr, count: line.content_len)
    if let text = String(data: data, encoding: .utf8) {
      collector.value.append(text)
    }
  }
  return 0
}

private func storeGitStashCallback(
  index: Int,
  message: UnsafePointer<CChar>?,
  stashId: UnsafePointer<git_oid>?,
  payload: UnsafeMutableRawPointer?
) -> Int32 {
  guard let payload = payload else { return 0 }
  let collector = Unmanaged<StashCollector>.fromOpaque(payload).takeUnretainedValue()
  let msg = message.map { String(cString: $0) } ?? ""
  collector.items.append([
    "index": index,
    "ref": "stash@{\(index)}",
    "message": msg,
    "date": "",
  ])
  return 0
}

enum StoreGitRepository {
  /// Returns the external `.git` metadata directory path when [path] is a Git
  /// worktree whose `.git` pointer file targets a directory outside [path].
  static func externalWorktreeMetadataPath(at path: String) -> String? {
    let gitFile = URL(fileURLWithPath: path).appendingPathComponent(".git")
    var isDir: ObjCBool = false
    guard FileManager.default.fileExists(atPath: gitFile.path, isDirectory: &isDir),
          !isDir.boolValue,
          let content = try? String(contentsOf: gitFile, encoding: .utf8) else {
      return nil
    }
    for line in content.split(separator: "\n") {
      let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
      if trimmed.hasPrefix("gitdir:") {
        let raw = trimmed.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespacesAndNewlines)
        let resolved = raw.hasPrefix("/")
          ? URL(fileURLWithPath: raw).standardizedFileURL.path
          : URL(fileURLWithPath: path).appendingPathComponent(raw).standardizedFileURL.path
        let repoStd = URL(fileURLWithPath: path).standardizedFileURL.path
        if !resolved.hasPrefix(repoStd + "/") && resolved != repoStd {
          return resolved
        }
      }
    }
    return nil
  }

  /// Backward-compatible inspection method used by Remote iOS Release.
  static func inspect(at path: String) throws -> [String: Any] {
    return try withRepo(at: path) { repository in
      var head: OpaquePointer?
      try check(git_repository_head(&head, repository))
      defer { git_reference_free(head) }
      guard let headID = git_reference_target(head) else {
        throw StoreGitFailure(code: "git_error", message: "HEAD chưa trỏ tới commit.")
      }
      let commit = oidHex(headID)
      let branch = git_repository_head_detached(repository) == 1
        ? "HEAD"
        : git_reference_shorthand(head).map { String(cString: $0) } ?? ""
      let origin = try lookupRemoteUrl(repository: repository)

      var options = git_status_options()
      try check(git_status_options_init(&options, UInt32(GIT_STATUS_OPTIONS_VERSION)))
      options.flags = GIT_STATUS_OPT_INCLUDE_UNTRACKED.rawValue
      var status: OpaquePointer?
      try check(git_status_list_new(&status, repository, &options))
      defer { git_status_list_free(status) }

      return [
        "commit": commit,
        "branch": branch,
        "remote": origin,
        "changedFiles": git_status_list_entrycount(status),
        "pushed": try hasRemoteBranch(containing: headID, repository: repository),
      ]
    }
  }

  static func readRemoteUrl(at path: String) throws -> String? {
    return try withRepo(at: path) { repository in
      let url = try lookupRemoteUrl(repository: repository)
      return url.isEmpty ? nil : url
    }
  }

  static func status(at path: String, commitLimit: Int = 25) throws -> [String: Any] {
    return try withRepo(at: path) { repository in
      var head: OpaquePointer?
      let headRc = git_repository_head(&head, repository)
      defer { if head != nil { git_reference_free(head) } }

      var headOidHex = ""
      var branchName = ""
      var isDetached = false
      var upstreamName: String? = nil
      var ahead = 0
      var behind = 0

      if headRc == 0, let headRef = head {
        isDetached = git_repository_head_detached(repository) == 1
        branchName = isDetached
          ? "HEAD"
          : (git_reference_shorthand(headRef).map { String(cString: $0) } ?? "")
        if let oid = git_reference_target(headRef) {
          headOidHex = oidHex(oid)
          var upstream: OpaquePointer?
          if git_branch_upstream(&upstream, headRef) == 0, let up = upstream {
            defer { git_reference_free(up) }
            upstreamName = git_reference_shorthand(up).map { String(cString: $0) }
            if let upOid = git_reference_target(up) {
              var a = 0
              var b = 0
              if git_graph_ahead_behind(&a, &b, repository, oid, upOid) == 0 {
                ahead = a
                behind = b
              }
            }
          }
        }
      }

      let remoteUrl = try lookupRemoteUrl(repository: repository)
      let branches = try listBranches(repository: repository, currentBranch: branchName)
      let defaultBranch = resolveDefaultBranch(repository: repository, branches: branches, fallback: branchName)
      let files = try listStatusFiles(repository: repository)
      let commits = try listRecentCommits(repository: repository, limit: commitLimit)
      let stashes = listStashes(repository: repository)
      let state = git_repository_state(repository)
      let mergeInProgress = state == Int32(GIT_REPOSITORY_STATE_MERGE.rawValue)
      let hasConflict = files.contains { ($0["isConflicted"] as? Bool) == true }

      return [
        "repoPath": path,
        "branch": branchName,
        "headOid": headOidHex,
        "isDetachedHead": isDetached,
        "defaultBranch": defaultBranch,
        "remoteName": "origin",
        "remoteUrl": remoteUrl,
        "upstream": upstreamName as Any,
        "ahead": ahead,
        "behind": behind,
        "files": files,
        "recentCommits": commits,
        "branches": branches,
        "stashes": stashes,
        "hasMergeConflict": hasConflict,
        "isMergeInProgress": mergeInProgress || hasConflict,
        "worktreeGitDir": externalWorktreeMetadataPath(at: path) as Any,
      ]
    }
  }

  static func diff(at path: String, filePath: String, staged: Bool) throws -> String {
    return try withRepo(at: path) { repository in
      var opts = git_diff_options()
      try check(git_diff_options_init(&opts, UInt32(GIT_DIFF_OPTIONS_VERSION)))
      return try filePath.withCString { cPath in
        var mutablePath: UnsafeMutablePointer<CChar>? = UnsafeMutablePointer(mutating: cPath)
        return try withUnsafeMutablePointer(to: &mutablePath) { ptr in
          opts.pathspec = git_strarray(strings: ptr, count: 1)
          var diffPtr: OpaquePointer?
          if staged {
            var head: OpaquePointer?
            var tree: OpaquePointer?
            if git_repository_head(&head, repository) == 0, let headRef = head {
              defer { git_reference_free(headRef) }
              var obj: OpaquePointer?
              if git_reference_peel(&obj, headRef, GIT_OBJECT_TREE) == 0 {
                tree = obj
              }
            }
            defer { if tree != nil { git_tree_free(tree) } }
            try check(git_diff_tree_to_index(&diffPtr, repository, tree, nil, &opts))
          } else {
            opts.flags |= GIT_DIFF_INCLUDE_UNTRACKED.rawValue | GIT_DIFF_SHOW_UNTRACKED_CONTENT.rawValue
            try check(git_diff_index_to_workdir(&diffPtr, repository, nil, &opts))
          }
          defer { if diffPtr != nil { git_diff_free(diffPtr) } }
          let collector = StringCollector()
          let rawPtr = Unmanaged.passUnretained(collector).toOpaque()
          try check(git_diff_print(diffPtr, GIT_DIFF_FORMAT_PATCH, storeGitDiffLineCallback, rawPtr))
          return collector.value
        }
      }
    }
  }

  static func stage(at path: String, paths: [String], all: Bool) throws {
    try withRepo(at: path) { repository in
      var index: OpaquePointer?
      try check(git_repository_index(&index, repository))
      defer { git_index_free(index) }
      if all {
        var star = strdup("*")
        defer { free(star) }
        var spec = git_strarray(strings: &star, count: 1)
        try check(git_index_add_all(index, &spec, GIT_INDEX_ADD_DEFAULT.rawValue, nil, nil))
      } else {
        for rel in paths {
          let full = URL(fileURLWithPath: path).appendingPathComponent(rel).path
          if FileManager.default.fileExists(atPath: full) {
            try check(git_index_add_bypath(index, rel))
          } else {
            try check(git_index_remove_bypath(index, rel))
          }
        }
      }
      try check(git_index_write(index))
    }
  }

  static func unstage(at path: String, paths: [String], all: Bool) throws {
    try withRepo(at: path) { repository in
      var headObj: OpaquePointer?
      let headRc = git_revparse_single(&headObj, repository, "HEAD")
      defer { if headObj != nil { git_object_free(headObj) } }
      if headRc != 0 {
        var index: OpaquePointer?
        try check(git_repository_index(&index, repository))
        defer { git_index_free(index) }
        if all {
          try check(git_index_clear(index))
        } else {
          for rel in paths {
            _ = git_index_remove_bypath(index, rel)
          }
        }
        try check(git_index_write(index))
        return
      }
      let targetPaths = all ? ["*"] : paths
      var cStrings = targetPaths.map { strdup($0) }
      defer { cStrings.forEach { free($0) } }
      try cStrings.withUnsafeMutableBufferPointer { buf in
        var spec = git_strarray(strings: buf.baseAddress, count: buf.count)
        try check(git_reset_default(repository, headObj, &spec))
      }
    }
  }

  static func commit(at path: String, message: String) throws -> String {
    let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty {
      throw StoreGitFailure(code: "git_error", message: "Nhập nội dung commit trước khi lưu.")
    }
    return try withRepo(at: path) { repository in
      var index: OpaquePointer?
      try check(git_repository_index(&index, repository))
      defer { git_index_free(index) }

      var treeOid = git_oid()
      try check(git_index_write_tree(&treeOid, index))
      var tree: OpaquePointer?
      try check(git_tree_lookup(&tree, repository, &treeOid))
      defer { git_tree_free(tree) }

      var sig: UnsafeMutablePointer<git_signature>?
      if git_signature_default(&sig, repository) != 0 {
        try check(git_signature_now(&sig, "AMC User", "amc@local"))
      }
      defer { git_signature_free(sig) }

      var parentCommit: OpaquePointer?
      var head: OpaquePointer?
      if git_repository_head(&head, repository) == 0, let headRef = head {
        defer { git_reference_free(headRef) }
        if let parentOid = git_reference_target(headRef) {
          _ = git_commit_lookup(&parentCommit, repository, parentOid)
        }
      }
      defer { if parentCommit != nil { git_commit_free(parentCommit) } }

      var newOid = git_oid()
      if parentCommit != nil {
        var parent: OpaquePointer? = parentCommit
        try withUnsafeMutablePointer(to: &parent) { parentPtr in
          try check(git_commit_create(&newOid, repository, "HEAD", sig, sig, nil, trimmed, tree, 1, parentPtr))
        }
      } else {
        try check(git_commit_create(&newOid, repository, "HEAD", sig, sig, nil, trimmed, tree, 0, nil))
      }
      let full = oidHex(&newOid)
      return String(full.prefix(7))
    }
  }

  static func createBranch(at path: String, name: String, startPoint: String?, checkout: Bool) throws {
    try withRepo(at: path) { repository in
      var targetObj: OpaquePointer?
      let rev = (startPoint?.isEmpty == false) ? startPoint! : "HEAD"
      try check(git_revparse_single(&targetObj, repository, rev))
      defer { git_object_free(targetObj) }
      var commit: OpaquePointer?
      try check(git_object_peel(&commit, targetObj, GIT_OBJECT_COMMIT))
      defer { git_commit_free(commit) }

      var ref: OpaquePointer?
      try check(git_branch_create(&ref, repository, name, commit, 0))
      defer { git_reference_free(ref) }
      if checkout {
        try checkoutBranchRef(repository: repository, name: name)
      }
    }
  }

  static func checkout(at path: String, branchName: String) throws {
    try withRepo(at: path) { repository in
      try checkoutBranchRef(repository: repository, name: branchName)
    }
  }

  static func deleteBranch(at path: String, name: String, force: Bool) throws {
    try withRepo(at: path) { repository in
      let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else {
        throw StoreGitFailure(code: "git_error", message: "Tên nhánh không được để trống.")
      }
      var ref: OpaquePointer?
      try check(git_branch_lookup(&ref, repository, trimmed, GIT_BRANCH_LOCAL))
      guard let branchRef = ref else {
        throw StoreGitFailure(code: "git_error", message: "Không tìm thấy nhánh local \"\(trimmed)\".")
      }
      defer { git_reference_free(branchRef) }

      if git_branch_is_head(branchRef) == 1 {
        throw StoreGitFailure(
          code: "git_error",
          message: "Không thể xoá nhánh đang checkout hiện tại (\"\(trimmed)\"). Hãy chuyển sang nhánh khác trước."
        )
      }

      if !force {
        var headRef: OpaquePointer?
        if git_repository_head(&headRef, repository) == 0, let head = headRef {
          defer { git_reference_free(head) }
          if let headOid = git_reference_target(head),
             let branchOid = git_reference_target(branchRef) {
            let same = git_oid_equal(headOid, branchOid) != 0
            let merged = same || git_graph_descendant_of(repository, headOid, branchOid) == 1
            if !merged {
              throw StoreGitFailure(
                code: "branch_not_merged",
                message: "Nhánh \"\(trimmed)\" có commit chưa được merge. Dùng tuỳ chọn xoá cưỡng bức (-D) nếu chắc chắn muốn xoá."
              )
            }
          }
        }
      }

      try check(git_branch_delete(branchRef))
    }
  }

  static func fetch(at path: String, remote: String, token: String?) throws {
    try withRepo(at: path) { repository in
      var remotePtr: OpaquePointer?
      try check(git_remote_lookup(&remotePtr, repository, remote))
      defer { git_remote_free(remotePtr) }

      var opts = git_fetch_options()
      try check(git_fetch_options_init(&opts, UInt32(GIT_FETCH_OPTIONS_VERSION)))
      opts.prune = GIT_FETCH_PRUNE
      let box = CredentialBox(token ?? "")
      opts.callbacks.credentials = storeGitCredentialCallback
      opts.callbacks.payload = Unmanaged.passUnretained(box).toOpaque()
      try check(git_remote_fetch(remotePtr, nil, &opts, nil))
    }
  }

  static func pull(at path: String, remote: String, branch: String?, token: String?) throws {
    try fetch(at: path, remote: remote, token: token)
    try withRepo(at: path) { repository in
      let targetBranch: String
      if let b = branch, !b.isEmpty {
        targetBranch = "\(remote)/\(b)"
      } else {
        var head: OpaquePointer?
        try check(git_repository_head(&head, repository))
        defer { git_reference_free(head) }
        let local = git_reference_shorthand(head).map { String(cString: $0) } ?? "main"
        targetBranch = "\(remote)/\(local)"
      }
      try mergeRef(repository: repository, sourceRefName: targetBranch)
    }
  }

  static func push(at path: String, remote: String, branch: String?, setUpstream: Bool, token: String?) throws {
    try withRepo(at: path) { repository in
      var remotePtr: OpaquePointer?
      try check(git_remote_lookup(&remotePtr, repository, remote))
      defer { git_remote_free(remotePtr) }

      let branchName: String
      if let b = branch, !b.isEmpty {
        branchName = b
      } else {
        var head: OpaquePointer?
        try check(git_repository_head(&head, repository))
        defer { git_reference_free(head) }
        branchName = git_reference_shorthand(head).map { String(cString: $0) } ?? ""
      }
      let refspec = "refs/heads/\(branchName):refs/heads/\(branchName)"
      var cRef = strdup(refspec)
      defer { free(cRef) }
      var specs = git_strarray(strings: &cRef, count: 1)

      var opts = git_push_options()
      try check(git_push_options_init(&opts, UInt32(GIT_PUSH_OPTIONS_VERSION)))
      let box = CredentialBox(token ?? "")
      opts.callbacks.credentials = storeGitCredentialCallback
      opts.callbacks.payload = Unmanaged.passUnretained(box).toOpaque()

      let rc = git_remote_push(remotePtr, &specs, &opts)
      if rc == GIT_ENONFASTFORWARD.rawValue {
        throw StoreGitFailure(
          code: "push_rejected",
          message: "Push bị từ chối (non-fast-forward). Hãy Fetch/Pull trước rồi push lại."
        )
      }
      try check(rc)

      if setUpstream {
        var localRef: OpaquePointer?
        if git_branch_lookup(&localRef, repository, branchName, GIT_BRANCH_LOCAL) == 0,
           let ref = localRef {
          defer { git_reference_free(ref) }
          _ = git_branch_set_upstream(ref, "\(remote)/\(branchName)")
        }
      }
    }
  }

  static func stash(at path: String, action: String, message: String?, includeUntracked: Bool, index: Int) throws {
    try withRepo(at: path) { repository in
      switch action {
      case "push":
        var sig: UnsafeMutablePointer<git_signature>?
        if git_signature_default(&sig, repository) != 0 {
          try check(git_signature_now(&sig, "AMC User", "amc@local"))
        }
        defer { git_signature_free(sig) }
        var oid = git_oid()
        let flags: UInt32 = includeUntracked
          ? GIT_STASH_INCLUDE_UNTRACKED.rawValue
          : GIT_STASH_DEFAULT.rawValue
        try check(git_stash_save(&oid, repository, sig, message, flags))
      case "pop":
        var opts = git_stash_apply_options()
        try check(git_stash_apply_options_init(&opts, UInt32(GIT_STASH_APPLY_OPTIONS_VERSION)))
        try check(git_stash_pop(repository, index, &opts))
      case "apply":
        var opts = git_stash_apply_options()
        try check(git_stash_apply_options_init(&opts, UInt32(GIT_STASH_APPLY_OPTIONS_VERSION)))
        try check(git_stash_apply(repository, index, &opts))
      case "drop":
        try check(git_stash_drop(repository, index))
      default:
        throw StoreGitFailure(code: "git_error", message: "Lệnh stash không hỗ trợ: \(action)")
      }
    }
  }

  static func merge(at path: String, sourceBranch: String) throws {
    try withRepo(at: path) { repository in
      try mergeRef(repository: repository, sourceRefName: sourceBranch)
    }
  }

  static func abortMerge(at path: String) throws {
    try withRepo(at: path) { repository in
      var headObj: OpaquePointer?
      try check(git_revparse_single(&headObj, repository, "HEAD"))
      defer { git_object_free(headObj) }
      var opts = git_checkout_options()
      try check(git_checkout_options_init(&opts, UInt32(GIT_CHECKOUT_OPTIONS_VERSION)))
      try check(git_reset(repository, headObj, GIT_RESET_HARD, &opts))
      try check(git_repository_state_cleanup(repository))
    }
  }

  static func clone(remoteUrl: String, to destinationPath: String, token: String?) throws {
    try check(git_libgit2_init())
    defer { git_libgit2_shutdown() }
    var opts = git_clone_options()
    try check(git_clone_options_init(&opts, UInt32(GIT_CLONE_OPTIONS_VERSION)))
    let box = CredentialBox(token ?? "")
    opts.fetch_opts.callbacks.credentials = storeGitCredentialCallback
    opts.fetch_opts.callbacks.payload = Unmanaged.passUnretained(box).toOpaque()
    var repo: OpaquePointer?
    try check(git_clone(&repo, remoteUrl, destinationPath, &opts))
    if repo != nil { git_repository_free(repo) }
  }

  static func trackedFiles(at path: String, relativeDir: String) throws -> [String] {
    return try withRepo(at: path) { repository in
      var index: OpaquePointer?
      try check(git_repository_index(&index, repository))
      defer { git_index_free(index) }
      let prefix = relativeDir.hasSuffix("/") ? relativeDir : (relativeDir.isEmpty ? "" : relativeDir + "/")
      let count = git_index_entrycount(index)
      var matched: [String] = []
      for i in 0..<count {
        guard let entry = git_index_get_byindex(index, i),
              let cPath = entry.pointee.path else { continue }
        let p = String(cString: cPath)
        if prefix.isEmpty || p == relativeDir || p.hasPrefix(prefix) {
          matched.append(p)
        }
      }
      return matched
    }
  }

  // MARK: - Private helpers

  private static func withRepo<T>(at path: String, body: (OpaquePointer) throws -> T) throws -> T {
    try check(git_libgit2_init())
    defer { git_libgit2_shutdown() }
    var repository: OpaquePointer?
    try check(git_repository_open(&repository, path))
    guard let repo = repository else {
      throw StoreGitFailure(code: "not_git_repo", message: "Không mở được Git repository tại \(path).")
    }
    defer { git_repository_free(repo) }
    return try body(repo)
  }

  private static func oidHex(_ oid: UnsafePointer<git_oid>) -> String {
    var buf = [CChar](repeating: 0, count: Int(GIT_OID_HEXSZ) + 1)
    git_oid_tostr(&buf, buf.count, oid)
    return String(cString: buf)
  }

  private static func lookupRemoteUrl(repository: OpaquePointer) throws -> String {
    var remote: OpaquePointer?
    let rc = git_remote_lookup(&remote, repository, "origin")
    defer { if remote != nil { git_remote_free(remote) } }
    if rc == GIT_ENOTFOUND.rawValue { return "" }
    try check(rc)
    return remote.flatMap { git_remote_url($0) }.map { String(cString: $0) } ?? ""
  }

  private static func listBranches(repository: OpaquePointer, currentBranch: String) throws -> [[String: Any]] {
    var out: [[String: Any]] = []
    var iter: OpaquePointer?
    try check(git_branch_iterator_new(&iter, repository, GIT_BRANCH_ALL))
    defer { git_branch_iterator_free(iter) }
    while true {
      var ref: OpaquePointer?
      var kind = GIT_BRANCH_LOCAL
      let rc = git_branch_next(&ref, &kind, iter)
      if rc == GIT_ITEROVER.rawValue { break }
      try check(rc)
      defer { git_reference_free(ref) }
      guard let r = ref, let short = git_reference_shorthand(r).map({ String(cString: $0) }) else { continue }
      if short.hasSuffix("/HEAD") || short == "origin" { continue }
      let isRemote = kind == GIT_BRANCH_REMOTE
      out.append([
        "name": short,
        "isCurrent": !isRemote && short == currentBranch,
        "isRemote": isRemote,
        "ahead": 0,
        "behind": 0,
      ])
    }
    return out
  }

  private static func resolveDefaultBranch(repository: OpaquePointer, branches: [[String: Any]], fallback: String) -> String {
    var ref: OpaquePointer?
    if git_reference_lookup(&ref, repository, "refs/remotes/origin/HEAD") == 0, let r = ref {
      defer { git_reference_free(r) }
      if let sym = git_reference_symbolic_target(r).map({ String(cString: $0) }) {
        if let last = sym.split(separator: "/").last {
          return String(last)
        }
      }
    }
    let localNames = Set(branches.filter { ($0["isRemote"] as? Bool) != true }.compactMap { $0["name"] as? String })
    for candidate in ["main", "master", "develop", "dev"] {
      if localNames.contains(candidate) { return candidate }
    }
    return fallback.isEmpty ? "main" : fallback
  }

  private static func listStatusFiles(repository: OpaquePointer) throws -> [[String: Any]] {
    var options = git_status_options()
    try check(git_status_options_init(&options, UInt32(GIT_STATUS_OPTIONS_VERSION)))
    options.flags = GIT_STATUS_OPT_INCLUDE_UNTRACKED.rawValue | GIT_STATUS_OPT_RECURSE_UNTRACKED_DIRS.rawValue
    var status: OpaquePointer?
    try check(git_status_list_new(&status, repository, &options))
    defer { git_status_list_free(status) }

    var files: [[String: Any]] = []
    let count = git_status_list_entrycount(status)
    for i in 0..<count {
      guard let entry = git_status_byindex(status, i)?.pointee else { continue }
      let bits = entry.status.rawValue
      var idx = " "
      var wt = " "
      if (bits & GIT_STATUS_CONFLICTED.rawValue) != 0 {
        idx = "U"; wt = "U"
      } else if (bits & GIT_STATUS_WT_NEW.rawValue) != 0 && (bits & GIT_STATUS_INDEX_NEW.rawValue) == 0 {
        idx = "?"; wt = "?"
      } else {
        if (bits & GIT_STATUS_INDEX_NEW.rawValue) != 0 { idx = "A" }
        else if (bits & GIT_STATUS_INDEX_DELETED.rawValue) != 0 { idx = "D" }
        else if (bits & GIT_STATUS_INDEX_RENAMED.rawValue) != 0 { idx = "R" }
        else if (bits & GIT_STATUS_INDEX_MODIFIED.rawValue) != 0 { idx = "M" }

        if (bits & GIT_STATUS_WT_DELETED.rawValue) != 0 { wt = "D" }
        else if (bits & GIT_STATUS_WT_MODIFIED.rawValue) != 0 { wt = "M" }
        else if (bits & GIT_STATUS_WT_NEW.rawValue) != 0 { wt = "A" }
      }
      let pathPtr = entry.index_to_workdir?.pointee.new_file.path
        ?? entry.head_to_index?.pointee.new_file.path
      guard let cPath = pathPtr else { continue }
      files.append([
        "path": String(cString: cPath),
        "indexStatus": idx,
        "workTreeStatus": wt,
        "isConflicted": idx == "U" || wt == "U",
      ])
    }
    return files
  }

  private static func listRecentCommits(repository: OpaquePointer, limit: Int) throws -> [[String: Any]] {
    var walk: OpaquePointer?
    try check(git_revwalk_new(&walk, repository))
    defer { git_revwalk_free(walk) }
    git_revwalk_sorting(walk, GIT_SORT_TIME.rawValue)
    if git_revwalk_push_head(walk) != 0 { return [] }

    let formatter = ISO8601DateFormatter()
    var commits: [[String: Any]] = []
    var oid = git_oid()
    while commits.count < limit && git_revwalk_next(&oid, walk) == 0 {
      var commit: OpaquePointer?
      if git_commit_lookup(&commit, repository, &oid) != 0 { continue }
      defer { git_commit_free(commit) }
      let hex = oidHex(&oid)
      let summary = git_commit_summary(commit).map { String(cString: $0) } ?? ""
      let author = git_commit_author(commit)?.pointee.name.map { String(cString: $0) } ?? ""
      let ts = git_commit_time(commit)
      let iso = formatter.string(from: Date(timeIntervalSince1970: TimeInterval(ts)))
      commits.append([
        "hash": hex,
        "shortHash": String(hex.prefix(7)),
        "subject": summary,
        "author": author,
        "relativeDate": String(iso.prefix(10)),
        "dateIso": iso,
      ])
    }
    return commits
  }

  private static func listStashes(repository: OpaquePointer) -> [[String: Any]] {
    let collector = StashCollector()
    let raw = Unmanaged.passUnretained(collector).toOpaque()
    _ = git_stash_foreach(repository, storeGitStashCallback, raw)
    return collector.items
  }

  private static func checkoutBranchRef(repository: OpaquePointer, name: String) throws {
    let fullRef = name.hasPrefix("refs/") ? name : "refs/heads/\(name)"
    var obj: OpaquePointer?
    try check(git_revparse_single(&obj, repository, fullRef))
    defer { git_object_free(obj) }
    var opts = git_checkout_options()
    try check(git_checkout_options_init(&opts, UInt32(GIT_CHECKOUT_OPTIONS_VERSION)))
    opts.checkout_strategy = GIT_CHECKOUT_SAFE.rawValue
    try check(git_checkout_tree(repository, obj, &opts))
    try check(git_repository_set_head(repository, fullRef))
  }

  private static func mergeRef(repository: OpaquePointer, sourceRefName: String) throws {
    var obj: OpaquePointer?
    try check(git_revparse_single(&obj, repository, sourceRefName))
    defer { git_object_free(obj) }
    guard let oid = git_object_id(obj) else {
      throw StoreGitFailure(code: "git_error", message: "Không tìm thấy nhánh \(sourceRefName).")
    }
    var annotated: OpaquePointer?
    try check(git_annotated_commit_lookup(&annotated, repository, oid))
    defer { git_annotated_commit_free(annotated) }

    var analysis = git_merge_analysis_t(rawValue: 0)
    var preference = git_merge_preference_t(rawValue: 0)
    try withUnsafeMutablePointer(to: &annotated) { arr in
      try check(git_merge_analysis(&analysis, &preference, repository, arr, 1))
    }

    if (analysis.rawValue & GIT_MERGE_ANALYSIS_UP_TO_DATE.rawValue) != 0 {
      return
    }
    if (analysis.rawValue & GIT_MERGE_ANALYSIS_FASTFORWARD.rawValue) != 0 {
      var head: OpaquePointer?
      try check(git_repository_head(&head, repository))
      defer { git_reference_free(head) }
      var checkoutOpts = git_checkout_options()
      try check(git_checkout_options_init(&checkoutOpts, UInt32(GIT_CHECKOUT_OPTIONS_VERSION)))
      checkoutOpts.checkout_strategy = GIT_CHECKOUT_SAFE.rawValue
      try check(git_checkout_tree(repository, obj, &checkoutOpts))
      var updated: OpaquePointer?
      try check(git_reference_set_target(&updated, head, oid, "Fast-forward merge"))
      if updated != nil { git_reference_free(updated) }
      return
    }

    var mergeOpts = git_merge_options()
    try check(git_merge_options_init(&mergeOpts, UInt32(GIT_MERGE_OPTIONS_VERSION)))
    var checkoutOpts = git_checkout_options()
    try check(git_checkout_options_init(&checkoutOpts, UInt32(GIT_CHECKOUT_OPTIONS_VERSION)))
    checkoutOpts.checkout_strategy = GIT_CHECKOUT_SAFE.rawValue | GIT_CHECKOUT_ALLOW_CONFLICTS.rawValue
    try withUnsafeMutablePointer(to: &annotated) { arr in
      try check(git_merge(repository, arr, 1, &mergeOpts, &checkoutOpts))
    }

    var index: OpaquePointer?
    try check(git_repository_index(&index, repository))
    defer { git_index_free(index) }
    if git_index_has_conflicts(index) != 0 {
      throw StoreGitFailure(
        code: "merge_conflict",
        message: "Merge có xung đột với \"\(sourceBranchLabel(sourceRefName))\". Hãy xử lý conflict hoặc bấm Huỷ merge."
      )
    }

    // Complete merge commit cleanly when there are no conflicts.
    var treeOid = git_oid()
    try check(git_index_write_tree(&treeOid, index))
    var tree: OpaquePointer?
    try check(git_tree_lookup(&tree, repository, &treeOid))
    defer { git_tree_free(tree) }

    var sig: UnsafeMutablePointer<git_signature>?
    if git_signature_default(&sig, repository) != 0 {
      try check(git_signature_now(&sig, "AMC User", "amc@local"))
    }
    defer { git_signature_free(sig) }

    var head: OpaquePointer?
    try check(git_repository_head(&head, repository))
    defer { git_reference_free(head) }
    var headCommit: OpaquePointer?
    try check(git_commit_lookup(&headCommit, repository, git_reference_target(head)))
    defer { git_commit_free(headCommit) }
    var sourceCommit: OpaquePointer?
    try check(git_commit_lookup(&sourceCommit, repository, oid))
    defer { git_commit_free(sourceCommit) }

    var parents: [OpaquePointer?] = [headCommit, sourceCommit]
    var commitOid = git_oid()
    try parents.withUnsafeMutableBufferPointer { buf in
      try check(git_commit_create(
        &commitOid, repository, "HEAD", sig, sig, nil,
        "Merge \(sourceBranchLabel(sourceRefName))", tree, 2, buf.baseAddress
      ))
    }
    try check(git_repository_state_cleanup(repository))
  }

  private static func sourceBranchLabel(_ ref: String) -> String {
    ref.replacingOccurrences(of: "refs/heads/", with: "")
  }

  private static func hasRemoteBranch(
    containing head: UnsafePointer<git_oid>,
    repository: OpaquePointer
  ) throws -> Bool {
    var branches: OpaquePointer?
    try check(git_branch_iterator_new(&branches, repository, GIT_BRANCH_REMOTE))
    defer { git_branch_iterator_free(branches) }

    while true {
      var reference: OpaquePointer?
      var type = GIT_BRANCH_REMOTE
      let result = git_branch_next(&reference, &type, branches)
      if result == GIT_ITEROVER.rawValue { return false }
      try check(result)
      defer { git_reference_free(reference) }
      guard let target = git_reference_target(reference) else { continue }
      if git_oid_equal(target, head) == 1 { return true }
      let descendant = git_graph_descendant_of(repository, target, head)
      try check(descendant)
      if descendant == 1 { return true }
    }
  }

  private static func check(_ result: Int32) throws {
    guard result < 0 else { return }
    let message = git_error_last().flatMap { $0.pointee.message }.map { String(cString: $0) }
    throw StoreGitFailure(code: "git_error", message: message ?? "Git báo lỗi \(result).")
  }
}
#endif
