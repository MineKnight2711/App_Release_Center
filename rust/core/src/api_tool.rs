//! API Tool models, environment template interpolation, and Team sync merge helpers.
//! Matches Flutter `lib/app/models/api_tool.dart` and `cloudflare/amc-api/src/apiTools.ts`.

use regex::Regex;
use serde::{Deserialize, Serialize};
use std::{
    collections::{BTreeMap, HashMap},
    sync::LazyLock,
};

pub const API_METHODS: [&str; 6] = ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD"];
pub const AUTH_TYPES: [&str; 4] = ["none", "bearer", "basic", "apiKey"];
pub const BODY_MODES: [&str; 3] = ["raw", "urlEncoded", "multipart"];
pub const MAX_ITEM_JSON_BYTES: usize = 1_048_576;

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct ApiToolVariable {
    pub id: String,
    pub name: String,
    #[serde(default)]
    pub value: String,
    #[serde(default = "default_true")]
    pub enabled: bool,
}

fn default_true() -> bool {
    true
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct ApiToolEnvironment {
    pub id: String,
    pub name: String,
    #[serde(default)]
    pub variables: Vec<ApiToolVariable>,
    #[serde(default)]
    pub updated_at: String,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct ApiToolCollection {
    pub id: String,
    pub name: String,
    #[serde(default)]
    pub environments: Vec<ApiToolEnvironment>,
    #[serde(default)]
    pub active_environment_id: String,
    #[serde(default)]
    pub updated_at: String,
}

impl ApiToolCollection {
    pub fn active_variables(&self) -> HashMap<String, String> {
        let mut map = HashMap::new();
        let env = self
            .environments
            .iter()
            .find(|e| e.id == self.active_environment_id)
            .or_else(|| self.environments.first());
        if let Some(env) = env {
            for var in &env.variables {
                if var.enabled && !var.name.trim().is_empty() {
                    map.insert(var.name.trim().to_string(), var.value.clone());
                }
            }
        }
        map
    }
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct ApiToolFolder {
    pub id: String,
    #[serde(default)]
    pub collection_id: String,
    #[serde(default)]
    pub parent_folder_id: String,
    pub name: String,
    #[serde(default)]
    pub updated_at: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct ApiToolAuth {
    #[serde(rename = "type", default = "default_none")]
    pub auth_type: String,
    #[serde(default)]
    pub token: String,
    #[serde(default)]
    pub username: String,
    #[serde(default)]
    pub password: String,
    #[serde(default)]
    pub api_key_name: String,
    #[serde(default)]
    pub api_key_value: String,
}

fn default_none() -> String {
    "none".into()
}
fn default_raw() -> String {
    "raw".into()
}
fn default_get() -> String {
    "GET".into()
}
fn default_text() -> String {
    "text".into()
}

impl Default for ApiToolAuth {
    fn default() -> Self {
        Self {
            auth_type: default_none(),
            token: String::new(),
            username: String::new(),
            password: String::new(),
            api_key_name: String::new(),
            api_key_value: String::new(),
        }
    }
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct ApiToolMultipartField {
    pub id: String,
    #[serde(default = "default_text")]
    pub kind: String,
    pub name: String,
    #[serde(default)]
    pub value: String,
    #[serde(default)]
    pub content_type: String,
    #[serde(default = "default_true")]
    pub enabled: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct ApiToolRequest {
    pub id: String,
    #[serde(default)]
    pub name: String,
    #[serde(default = "default_get")]
    pub method: String,
    #[serde(default)]
    pub url: String,
    #[serde(default)]
    pub collection_id: String,
    #[serde(default)]
    pub folder_id: String,
    #[serde(default)]
    pub headers: Vec<ApiToolVariable>,
    #[serde(default)]
    pub authorization: ApiToolAuth,
    #[serde(default = "default_raw")]
    pub body_mode: String,
    #[serde(default)]
    pub body: String,
    #[serde(default)]
    pub multipart_fields: Vec<ApiToolMultipartField>,
    #[serde(default)]
    pub url_encoded_fields: Vec<ApiToolVariable>,
    #[serde(default)]
    pub updated_at: String,
}

impl Default for ApiToolRequest {
    fn default() -> Self {
        Self {
            id: String::new(),
            name: String::new(),
            method: default_get(),
            url: String::new(),
            collection_id: String::new(),
            folder_id: String::new(),
            headers: Vec::new(),
            authorization: ApiToolAuth::default(),
            body_mode: default_raw(),
            body: String::new(),
            multipart_fields: Vec::new(),
            url_encoded_fields: Vec::new(),
            updated_at: String::new(),
        }
    }
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct ApiToolQuickRequest {
    pub id: String,
    pub name: String,
    #[serde(default)]
    pub collection_id: String,
    pub request: ApiToolRequest,
    #[serde(default)]
    pub requires_confirmation: bool,
    #[serde(default)]
    pub updated_at: String,
}

impl ApiToolQuickRequest {
    pub fn executable_request(&self) -> ApiToolRequest {
        let mut req = self.request.clone();
        req.id = self.id.clone();
        if !self.name.trim().is_empty() {
            req.name = self.name.clone();
        }
        req.collection_id = self.collection_id.clone();
        req.folder_id.clear();
        req
    }
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct ApiToolHistoryEntry {
    pub id: String,
    pub request: ApiToolRequest,
    pub status_code: u16,
    pub duration_ms: u64,
    pub sent_at: String,
    #[serde(default)]
    pub error: String,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct ApiToolSnapshot {
    #[serde(default)]
    pub collections: Vec<ApiToolCollection>,
    #[serde(default)]
    pub folders: Vec<ApiToolFolder>,
    #[serde(default)]
    pub requests: Vec<ApiToolRequest>,
    #[serde(default)]
    pub quick_requests: Vec<ApiToolQuickRequest>,
}

impl ApiToolSnapshot {
    pub fn sort_all(&mut self) {
        self.collections.sort_by_key(|c| c.name.to_lowercase());
        self.folders.sort_by_key(|f| f.name.to_lowercase());
        self.requests
            .sort_by(|a, b| b.updated_at.cmp(&a.updated_at));
        self.quick_requests
            .sort_by(|a, b| b.updated_at.cmp(&a.updated_at));
    }

    pub fn variables_for(&self, collection_id: &str) -> HashMap<String, String> {
        self.collections
            .iter()
            .find(|c| c.id == collection_id)
            .map(ApiToolCollection::active_variables)
            .unwrap_or_default()
    }
}

/// Replaces `{{ varName }}` placeholders with enabled environment variables.
pub fn interpolate_template(input: &str, vars: &HashMap<String, String>) -> String {
    if vars.is_empty() || !input.contains("{{") {
        return input.to_string();
    }
    static VAR_RE: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"\{\{\s*([^{}\s]+)\s*\}\}").unwrap());
    VAR_RE
        .replace_all(input, |caps: &regex::Captures<'_>| {
            let key = &caps[1];
            vars.get(key)
                .cloned()
                .unwrap_or_else(|| caps[0].to_string())
        })
        .into_owned()
}

/// Merges local items over remote items by `id`, mirroring `importLocalApiToolsToTeam`.
pub fn merge_snapshots(remote: &ApiToolSnapshot, local: &ApiToolSnapshot) -> ApiToolSnapshot {
    fn merge_by_id<T: Clone>(
        remote_items: &[T],
        local_items: &[T],
        id_of: impl Fn(&T) -> &str,
    ) -> Vec<T> {
        let mut map = BTreeMap::<String, T>::new();
        for item in remote_items {
            map.insert(id_of(item).to_string(), item.clone());
        }
        for item in local_items {
            map.insert(id_of(item).to_string(), item.clone());
        }
        map.into_values().collect()
    }
    let mut merged = ApiToolSnapshot {
        collections: merge_by_id(&remote.collections, &local.collections, |c| &c.id),
        folders: merge_by_id(&remote.folders, &local.folders, |f| &f.id),
        requests: merge_by_id(&remote.requests, &local.requests, |r| &r.id),
        quick_requests: merge_by_id(&remote.quick_requests, &local.quick_requests, |q| &q.id),
    };
    merged.sort_all();
    merged
}

pub fn parse_headers_text(raw: &str) -> Vec<ApiToolVariable> {
    raw.lines()
        .enumerate()
        .filter_map(|(i, line)| {
            let trimmed = line.trim();
            if trimmed.is_empty() {
                return None;
            }
            let (name, value) = trimmed.split_once(':')?;
            Some(ApiToolVariable {
                id: format!("hdr-{i}"),
                name: name.trim().to_string(),
                value: value.trim().to_string(),
                enabled: true,
            })
        })
        .collect()
}

pub fn format_headers_text(headers: &[ApiToolVariable]) -> String {
    headers
        .iter()
        .filter(|h| h.enabled && !h.name.trim().is_empty())
        .map(|h| format!("{}: {}", h.name.trim(), h.value.trim()))
        .collect::<Vec<_>>()
        .join("\n")
}

pub fn parse_kv_lines(raw: &str) -> Vec<ApiToolVariable> {
    raw.lines()
        .enumerate()
        .filter_map(|(i, line)| {
            let trimmed = line.trim();
            if trimmed.is_empty() {
                return None;
            }
            let (name, value) = trimmed.split_once('=').unwrap_or((trimmed, ""));
            Some(ApiToolVariable {
                id: format!("kv-{i}"),
                name: name.trim().to_string(),
                value: value.trim().to_string(),
                enabled: true,
            })
        })
        .collect()
}

pub fn format_kv_lines(vars: &[ApiToolVariable]) -> String {
    vars.iter()
        .filter(|v| v.enabled && !v.name.trim().is_empty())
        .map(|v| format!("{}={}", v.name.trim(), v.value))
        .collect::<Vec<_>>()
        .join("\n")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn interpolates_variables_and_keeps_unknown() {
        let mut vars = HashMap::new();
        vars.insert("baseUrl".into(), "https://api.amc.dev".into());
        vars.insert("token".into(), "xyz".into());
        let out = interpolate_template("{{ baseUrl }}/v1?k={{missing}}&t={{token}}", &vars);
        assert_eq!(out, "https://api.amc.dev/v1?k={{missing}}&t=xyz");
    }

    #[test]
    fn merges_local_over_remote_by_id() {
        let remote = ApiToolSnapshot {
            collections: vec![
                ApiToolCollection {
                    id: "c1".into(),
                    name: "Old Name".into(),
                    ..Default::default()
                },
                ApiToolCollection {
                    id: "c2".into(),
                    name: "Team Only".into(),
                    ..Default::default()
                },
            ],
            ..Default::default()
        };
        let local = ApiToolSnapshot {
            collections: vec![
                ApiToolCollection {
                    id: "c1".into(),
                    name: "Updated Local".into(),
                    ..Default::default()
                },
                ApiToolCollection {
                    id: "c3".into(),
                    name: "Local Only".into(),
                    ..Default::default()
                },
            ],
            ..Default::default()
        };
        let merged = merge_snapshots(&remote, &local);
        assert_eq!(merged.collections.len(), 3);
        assert_eq!(
            merged
                .collections
                .iter()
                .find(|c| c.id == "c1")
                .unwrap()
                .name,
            "Updated Local"
        );
    }

    #[test]
    fn worker_snapshot_json_roundtrip() {
        let sample = r#"{
            "collections": [{"id":"col-1","name":"Default","environments":[{"id":"env-1","name":"Prod","variables":[{"id":"v1","name":"host","value":"example.com","enabled":true}],"updatedAt":"2026-01-01T00:00:00Z"}],"activeEnvironmentId":"env-1","updatedAt":"2026-01-01T00:00:00Z"}],
            "folders": [],
            "requests": [{"id":"req-1","name":"Ping","method":"GET","url":"https://{{host}}/health","collectionId":"col-1","folderId":"","headers":[],"authorization":{"type":"bearer","token":"abc"},"bodyMode":"raw","body":"","multipartFields":[],"urlEncodedFields":[],"updatedAt":"2026-01-01T00:00:00Z"}],
            "quickRequests": [{"id":"qr-1","name":"Quick Ping","collectionId":"col-1","request":{"id":"req-1","name":"Ping","method":"GET","url":"https://{{host}}/health","collectionId":"col-1","folderId":"","headers":[],"authorization":{"type":"none"},"bodyMode":"raw","body":"","multipartFields":[],"urlEncodedFields":[],"updatedAt":"2026-01-01T00:00:00Z"},"requiresConfirmation":true,"updatedAt":"2026-01-01T00:00:00Z"}]
        }"#;
        let snap: ApiToolSnapshot = serde_json::from_str(sample).unwrap();
        assert_eq!(snap.collections.len(), 1);
        assert_eq!(snap.requests[0].authorization.auth_type, "bearer");
        assert!(snap.quick_requests[0].requires_confirmation);
        let vars = snap.variables_for("col-1");
        assert_eq!(
            interpolate_template(&snap.requests[0].url, &vars),
            "https://example.com/health"
        );
    }
}
