//! Canonical Git URL parsing, porcelain status parsing, and GitHub PR models.
//! Mirrors `lib/app/modules/git_manager/`.

use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RemoteIdentity {
    pub host: String,
    pub owner: String,
    pub repo: String,
    pub canonical_key: String,
}

impl RemoteIdentity {
    pub fn https_url(&self) -> String {
        format!("https://{}/{}/{}", self.host, self.owner, self.repo)
    }

    pub fn is_github(&self) -> bool {
        self.host.eq_ignore_ascii_case("github.com")
    }
}

/// Parses `https://`, `http://`, `ssh://`, or SCP-like `git@host:owner/repo.git`.
pub fn parse_remote_url(raw: &str) -> Option<RemoteIdentity> {
    let trimmed = raw.trim().trim_end_matches('/');
    if trimmed.is_empty() {
        return None;
    }
    let (host, path) = if let Some(rest) = trimmed
        .strip_prefix("https://")
        .or_else(|| trimmed.strip_prefix("http://"))
        .or_else(|| trimmed.strip_prefix("ssh://"))
    {
        let after_auth = rest.rsplit('@').next().unwrap_or(rest);
        let (h, p) = after_auth.split_once('/')?;
        let host = h.split(':').next().unwrap_or(h);
        (host, p)
    } else if let Some((left, p)) = trimmed.split_once(':') {
        let host = left.rsplit('@').next().unwrap_or(left);
        (host, p)
    } else {
        return None;
    };

    let clean_path = path.trim_start_matches('/').trim_end_matches(".git");
    let mut parts = clean_path.split('/').filter(|s| !s.is_empty());
    let owner = parts.next()?.to_string();
    let repo = parts.next()?.to_string();
    let host_l = host.to_lowercase();
    if host_l.is_empty() || owner.is_empty() || repo.is_empty() {
        return None;
    }
    let canonical_key = format!(
        "{}/{}/{}",
        host_l,
        owner.to_lowercase(),
        repo.to_lowercase()
    );
    Some(RemoteIdentity {
        host: host_l,
        owner,
        repo,
        canonical_key,
    })
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FileChange {
    pub path: String,
    pub index_status: char,
    pub worktree_status: char,
}

impl FileChange {
    pub fn is_staged(&self) -> bool {
        !matches!(self.index_status, ' ' | '?' | '!')
    }
    pub fn is_unstaged(&self) -> bool {
        !matches!(self.worktree_status, ' ' | '!')
    }
    pub fn is_untracked(&self) -> bool {
        self.index_status == '?' && self.worktree_status == '?'
    }
    pub fn is_conflicted(&self) -> bool {
        matches!(
            (self.index_status, self.worktree_status),
            ('U', _) | (_, 'U') | ('A', 'A') | ('D', 'D')
        )
    }
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct RepoStatus {
    pub branch: String,
    pub upstream: String,
    pub ahead: u32,
    pub behind: u32,
    pub head_sha: String,
    pub origin_url: String,
    pub default_branch: String,
    pub merge_in_progress: bool,
    pub files: Vec<FileChange>,
    pub branches: Vec<String>,
    pub stashes: Vec<String>,
    pub recent_commits: Vec<String>,
}

impl RepoStatus {
    pub fn staged_count(&self) -> usize {
        self.files.iter().filter(|f| f.is_staged()).count()
    }
    pub fn unstaged_count(&self) -> usize {
        self.files.iter().filter(|f| f.is_unstaged()).count()
    }
}

/// Parses output of `git status --porcelain=v1 -b -uall`.
pub fn parse_status_porcelain(output: &str) -> RepoStatus {
    let mut status = RepoStatus::default();
    for line in output.lines() {
        if let Some(head) = line.strip_prefix("## ") {
            let (branch_part, track_part) = if let Some((l, r)) = head.split_once(" [") {
                (l, Some(r.trim_end_matches(']')))
            } else {
                (head, None)
            };
            if let Some((b, up)) = branch_part.split_once("...") {
                status.branch = b.trim().to_string();
                status.upstream = up.trim().to_string();
            } else if let Some(b) = branch_part.strip_prefix("No commits yet on ") {
                status.branch = b.trim().to_string();
            } else {
                status.branch = branch_part.trim().to_string();
            }
            if let Some(track) = track_part {
                for seg in track.split(',') {
                    let seg = seg.trim();
                    if let Some(n) = seg.strip_prefix("ahead ") {
                        status.ahead = n.trim().parse().unwrap_or(0);
                    } else if let Some(n) = seg.strip_prefix("behind ") {
                        status.behind = n.trim().parse().unwrap_or(0);
                    }
                }
            }
            continue;
        }
        let bytes = line.as_bytes();
        if bytes.len() < 4 {
            continue;
        }
        let x = bytes[0] as char;
        let y = bytes[1] as char;
        let raw_path = line[3..].trim();
        let path = raw_path
            .split_once(" -> ")
            .map(|(_, new_p)| new_p)
            .unwrap_or(raw_path)
            .trim_matches('"')
            .to_string();
        status.files.push(FileChange {
            path,
            index_status: x,
            worktree_status: y,
        });
    }
    status
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct GitHubUser {
    pub login: String,
    pub scopes: Vec<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct RepoAccess {
    pub can_push: bool,
    pub is_private: bool,
    pub default_branch: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct PullRequestSummary {
    pub number: u64,
    pub html_url: String,
    pub title: String,
    pub head: String,
    pub base: String,
    pub draft: bool,
    pub user: String,
    pub already_existed: bool,
}

/// Scrubs any secret token from command stdout/stderr before displaying or logging.
pub fn scrub_token(text: &str, token: &str) -> String {
    let trimmed = token.trim();
    if trimmed.is_empty() {
        return text.to_string();
    }
    text.replace(trimmed, "***")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn canonicalizes_ssh_and_https_identically() {
        let a = parse_remote_url("https://github.com/EscoVietnam-VN/emed_plus_new.git").unwrap();
        let b = parse_remote_url("git@github.com:escovietnam-vn/emed_plus_new.git").unwrap();
        let c = parse_remote_url("ssh://git@github.com:22/escovietnam-vn/emed_plus_new").unwrap();
        assert_eq!(a.canonical_key, b.canonical_key);
        assert_eq!(b.canonical_key, c.canonical_key);
        assert_eq!(a.canonical_key, "github.com/escovietnam-vn/emed_plus_new");
    }

    #[test]
    fn parses_porcelain_branch_and_files() {
        let raw = "## main...origin/main [ahead 2, behind 1]\nM  lib/a.dart\n M lib/b.dart\n?? lib/new.dart\nR  old.dart -> new.dart\n";
        let st = parse_status_porcelain(raw);
        assert_eq!(st.branch, "main");
        assert_eq!(st.upstream, "origin/main");
        assert_eq!((st.ahead, st.behind), (2, 1));
        assert_eq!(st.files.len(), 4);
        assert_eq!(st.staged_count(), 2);
        assert_eq!(st.unstaged_count(), 2);
        assert_eq!(st.files[3].path, "new.dart");
    }
}
