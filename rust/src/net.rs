use crate::{Field, Result};
use amc_core::{
    api_tool::{ApiToolRequest, ApiToolSnapshot, interpolate_template, merge_snapshots},
    git::{GitHubUser, PullRequestSummary, RepoAccess},
    healer::{
        RELEASE_NOTE_SYSTEM_INSTRUCTION, build_release_note_prompt, clean_release_note,
        fallback_release_note, validate_release_note,
    },
    market::{self, Product, Report},
    security::{
        QaAccountDoc, QaAccountLease, QaAccountStatus, QaVaultMeta, QaVaultSnapshot, ShareMeta,
        ShareSummary,
    },
    tools_core::{
        AnalyticsAccess, AnalyticsFeaturesReport, BillingEntitlement, BillingLicenseKey,
        BillingStatus, FlowBootstrapData, FlowBudget, FlowCategory, FlowStatsOverview,
        FlowTransaction, FlowTransactionPage, FlowWallet, VietQrPaymentConfig,
    },
};
use base64::{
    Engine,
    engine::general_purpose::{STANDARD, URL_SAFE_NO_PAD},
};
use reqwest::{Client, Method, Url};
use ring::{digest, pbkdf2};
use serde_json::{Value, json};
use std::{collections::HashMap, num::NonZeroU32, path::Path, time::Duration};

const DEFAULT: &str = "https://amc-api.huynhphuocdat2.workers.dev";
const GEMINI_ENDPOINT: &str = "https://generativelanguage.googleapis.com/v1beta/interactions";
const GITHUB_API: &str = "https://api.github.com";

#[derive(Debug, Clone, Default)]
pub struct AuthSession {
    pub token: String,
    pub email: String,
    pub display_name: String,
    pub team_id: Option<String>,
    pub team_name: String,
    pub team_role: String,
}

fn backend() -> Result<Url> {
    let url = Url::parse(&std::env::var("AMC_API_BASE_URL").unwrap_or_else(|_| DEFAULT.into()))
        .map_err(|e| e.to_string())?;
    if url.scheme() != "https"
        && !(url.scheme() == "http"
            && matches!(url.host_str(), Some("127.0.0.1" | "localhost" | "[::1]")))
    {
        return Err("AMC API cần HTTPS".into());
    }
    Ok(url)
}

pub fn client() -> Client {
    Client::builder()
        .timeout(Duration::from_secs(30))
        .redirect(reqwest::redirect::Policy::none())
        .build()
        .expect("HTTP client")
}

async fn limited(mut res: reqwest::Response, limit: usize) -> Result<Vec<u8>> {
    let mut data = vec![];
    while let Some(block) = res.chunk().await.map_err(|e| e.without_url().to_string())? {
        if data.len() + block.len() > limit {
            return Err(format!("Phản hồi vượt quá {} KiB", limit / 1024));
        }
        data.extend_from_slice(&block);
    }
    Ok(data)
}

async fn api_request(
    client: &Client,
    method: Method,
    path: &str,
    token: &str,
    body: Option<Value>,
) -> Result<(reqwest::StatusCode, Vec<u8>)> {
    let url = backend()?.join(path).map_err(|e| e.to_string())?;
    let mut req = client
        .request(method, url)
        .header("Accept", "application/json");
    if let Some(body) = body {
        req = req.json(&body);
    }
    if !token.is_empty() {
        req = req.bearer_auth(token);
    }
    let res = req.send().await.map_err(|e| e.without_url().to_string())?;
    let status = res.status();
    let data = limited(res, 4 * 1024 * 1024).await?;
    Ok((status, data))
}

async fn api(client: Client, path: &str, token: &str, body: Option<Value>) -> Result<Value> {
    let method = if body.is_some() {
        Method::POST
    } else {
        Method::GET
    };
    let (status, data) = api_request(&client, method, path, token, body).await?;
    if !status.is_success() {
        let msg = serde_json::from_slice::<Value>(&data)
            .ok()
            .and_then(|v| v["error"]["message"].as_str().map(str::to_string))
            .unwrap_or_else(|| status.to_string());
        return Err(format!("AMC API · {status} · {msg}"));
    }
    if data.is_empty() {
        return Ok(json!({}));
    }
    serde_json::from_slice(&data).map_err(|e| e.to_string())
}

fn password_key(email: &str, password: &str) -> String {
    let salt = format!("amc-auth-v1:{}", email.trim().to_lowercase());
    let mut key = [0u8; digest::SHA256_OUTPUT_LEN];
    pbkdf2::derive(
        pbkdf2::PBKDF2_HMAC_SHA256,
        NonZeroU32::new(100_000).unwrap(),
        salt.as_bytes(),
        password.as_bytes(),
        &mut key,
    );
    URL_SAFE_NO_PAD.encode(key)
}

pub async fn login(
    client: Client,
    email: String,
    password: String,
    register: Option<String>,
) -> Result<AuthSession> {
    let key_email = email.clone();
    let key = tokio::task::spawn_blocking(move || password_key(&key_email, &password))
        .await
        .map_err(|e| e.to_string())?;
    let mut data = json!({"email": email.trim(), "passwordKey": key});
    let path = if let Some(name) = register {
        data["displayName"] = json!(name);
        "/v1/auth/register"
    } else {
        "/v1/auth/login"
    };
    let result = api(client.clone(), path, "", Some(data)).await?;
    let token = result["token"]
        .as_str()
        .filter(|s| !s.is_empty())
        .ok_or("Thiếu phiên đăng nhập")?
        .to_string();
    let resolved_email = result["user"]["email"]
        .as_str()
        .unwrap_or(&email)
        .to_owned();
    let display_name = result["user"]["displayName"]
        .as_str()
        .unwrap_or_default()
        .to_owned();

    // Fetch `/v1/me` for active team membership (used by Team API Tool sync).
    let (team_id, team_name, team_role) = match api(client, "/v1/me", &token, None).await {
        Ok(me) => {
            let m = &me["membership"];
            (
                m["teamId"].as_str().map(str::to_string),
                m["teamName"].as_str().unwrap_or_default().to_string(),
                m["role"].as_str().unwrap_or_default().to_string(),
            )
        }
        Err(_) => (None, String::new(), String::new()),
    };

    Ok(AuthSession {
        token,
        email: resolved_email,
        display_name,
        team_id,
        team_name,
        team_role,
    })
}

/// Registers a new AMC Cloud account AND immediately creates a team or joins via invite code,
/// matching Flutter's `LoginView` (`registerWithNewTeam` / `registerWithInvite`).
pub async fn register_with_team(
    client: Client,
    email: String,
    password: String,
    display_name: String,
    team_name: Option<String>,
    invite_code: Option<String>,
) -> Result<AuthSession> {
    if password.len() < 8 {
        return Err("Mật khẩu phải có ít nhất 8 ký tự.".into());
    }
    let session = login(client.clone(), email, password, Some(display_name)).await?;
    if let Some(code) = invite_code.filter(|s| !s.trim().is_empty()) {
        return join_team_invite(client, session, code).await;
    }
    if let Some(name) = team_name.filter(|s| !s.trim().is_empty()) {
        return create_team(client, session, name).await;
    }
    Ok(session)
}

/// Creates a new team for the currently signed-in user (`POST /v1/teams`).
pub async fn create_team(
    client: Client,
    mut session: AuthSession,
    team_name: String,
) -> Result<AuthSession> {
    let trimmed = team_name.trim();
    if trimmed.is_empty() {
        return Err("Phải nhập tên nhóm.".into());
    }
    let res = api(
        client,
        "/v1/teams",
        &session.token,
        Some(json!({ "name": trimmed })),
    )
    .await?;
    let m = &res["membership"];
    session.team_id = m["teamId"].as_str().map(str::to_string);
    session.team_name = m["teamName"].as_str().unwrap_or(trimmed).to_string();
    session.team_role = m["role"].as_str().unwrap_or("admin").to_string();
    Ok(session)
}

/// Joins an existing team via invite code (`POST /v1/teams/join`).
pub async fn join_team_invite(
    client: Client,
    mut session: AuthSession,
    invite_code: String,
) -> Result<AuthSession> {
    let trimmed = invite_code.trim();
    if trimmed.is_empty() {
        return Err("Phải nhập mã mời.".into());
    }
    let res = api(
        client,
        "/v1/teams/join",
        &session.token,
        Some(json!({ "inviteCode": trimmed })),
    )
    .await?;
    let m = &res["membership"];
    session.team_id = m["teamId"].as_str().map(str::to_string);
    session.team_name = m["teamName"].as_str().unwrap_or_default().to_string();
    session.team_role = m["role"].as_str().unwrap_or("member").to_string();
    Ok(session)
}

pub async fn logout(client: Client, token: String) -> Result<()> {
    api(client, "/v1/auth/logout", &token, Some(json!({})))
        .await
        .map(|_| ())
}

/// Restores an AMC Cloud session from a stored OS credential token via `GET /v1/me`.
pub async fn restore_session(client: Client, token: String) -> Result<AuthSession> {
    if token.trim().is_empty() {
        return Err("Chưa có phiên đã lưu".into());
    }
    let me = api(client, "/v1/me", &token, None).await?;
    let email = me["user"]["email"]
        .as_str()
        .filter(|s| !s.is_empty())
        .ok_or("Phiên đã hết hạn")?
        .to_string();
    let display_name = me["user"]["displayName"]
        .as_str()
        .unwrap_or_default()
        .to_string();
    let m = &me["membership"];
    Ok(AuthSession {
        token,
        email,
        display_name,
        team_id: m["teamId"].as_str().map(str::to_string),
        team_name: m["teamName"].as_str().unwrap_or_default().to_string(),
        team_role: m["role"].as_str().unwrap_or_default().to_string(),
    })
}

// --- E2E Safe Share Links API (/v1/shares) ---

#[derive(Debug, Clone)]
pub struct CreatedShare {
    pub share: ShareSummary,
    pub full_link: String,
    pub password: String,
}

#[allow(clippy::too_many_arguments)]
pub async fn create_safe_share(
    client: Client,
    token: String,
    item_id: String,
    sealed: crate::share_crypto::SealedShare,
    expires_in_hours: u32,
    max_views: Option<u32>,
    password_plain: String,
) -> Result<CreatedShare> {
    if token.trim().is_empty() {
        return Err("Cần đăng nhập AMC Cloud để tạo link chia sẻ.".into());
    }
    let body = json!({
        "id": sealed.id,
        "itemId": item_id,
        "ciphertext": sealed.ciphertext,
        "accessHash": sealed.access_hash,
        "passwordSalt": sealed.password_salt,
        "kdfIterations": sealed.kdf_iterations,
        "expiresInHours": expires_in_hours.clamp(1, 720),
        "maxViews": max_views,
    });
    let res = api(client, "/v1/shares", &token, Some(body)).await?;
    let mut share: ShareSummary =
        serde_json::from_value(res["share"].clone()).map_err(|e| e.to_string())?;
    let page_url = res["url"].as_str().unwrap_or_default().to_string();
    share.url = page_url.clone();
    let full_link = sealed.full_link(&page_url);
    Ok(CreatedShare {
        share,
        full_link,
        password: password_plain,
    })
}

pub async fn list_safe_shares(client: Client, token: String) -> Result<Vec<ShareSummary>> {
    if token.trim().is_empty() {
        return Err("Đăng nhập AMC Cloud để xem danh sách link đã chia sẻ.".into());
    }
    let res = api(client, "/v1/shares", &token, None).await?;
    serde_json::from_value(res["shares"].clone()).map_err(|e| e.to_string())
}

pub async fn revoke_safe_share(client: Client, token: String, share_id: String) -> Result<()> {
    let (status, bytes) = api_request(
        &client,
        Method::DELETE,
        &format!("/v1/shares/{share_id}"),
        &token,
        None,
    )
    .await?;
    if !status.is_success() {
        let msg = serde_json::from_slice::<Value>(&bytes)
            .ok()
            .and_then(|v| v["error"]["message"].as_str().map(str::to_string))
            .unwrap_or_else(|| status.to_string());
        return Err(format!("Thu hồi link thất bại · {status} · {msg}"));
    }
    Ok(())
}

pub async fn open_safe_share_link(
    client: Client,
    full_link: String,
    password: String,
) -> Result<Value> {
    let parsed = Url::parse(full_link.trim()).map_err(|_| "Link chia sẻ không hợp lệ")?;
    let secret = parsed
        .fragment()
        .filter(|s| !s.trim().is_empty())
        .ok_or("Link thiếu phần khoá sau dấu #")?
        .to_string();
    let id = parsed
        .path_segments()
        .and_then(|mut s| s.next_back())
        .filter(|s| !s.is_empty())
        .ok_or("Không tìm thấy mã link trong URL")?
        .to_string();
    let origin = format!(
        "{}://{}{}",
        parsed.scheme(),
        parsed.host_str().ok_or("Thiếu host")?,
        parsed.port().map(|p| format!(":{p}")).unwrap_or_default()
    );

    let meta_res = client
        .get(format!("{origin}/v1/shares/{id}/meta"))
        .header("Accept", "application/json")
        .send()
        .await
        .map_err(|e| e.without_url().to_string())?;
    let meta_status = meta_res.status();
    let meta_bytes = limited(meta_res, 64 * 1024).await?;
    if !meta_status.is_success() {
        return Err(format!(
            "Link đã hết hạn, hết lượt hoặc bị thu hồi ({meta_status})."
        ));
    }
    let meta: ShareMeta = serde_json::from_slice(&meta_bytes).map_err(|e| e.to_string())?;
    if meta.password_required && password.is_empty() {
        return Err("Link này có mật khẩu bảo vệ — hãy nhập mật khẩu để mở.".into());
    }

    let id_c = id.clone();
    let sec_c = secret.clone();
    let pw_c = password.clone();
    let salt_c = meta.password_salt.clone();
    let iters = meta.kdf_iterations;
    let access = tokio::task::spawn_blocking(move || {
        crate::share_crypto::derive_share_access(&id_c, &sec_c, &pw_c, &salt_c, iters)
    })
    .await
    .map_err(|e| e.to_string())??;

    let open_res = client
        .post(format!("{origin}/v1/shares/{id}/open"))
        .json(&json!({ "access": access }))
        .send()
        .await
        .map_err(|e| e.without_url().to_string())?;
    let open_status = open_res.status();
    let open_bytes = limited(open_res, 2 * 1024 * 1024).await?;
    if !open_status.is_success() {
        let msg = serde_json::from_slice::<Value>(&open_bytes)
            .ok()
            .and_then(|v| v["error"]["message"].as_str().map(str::to_string))
            .unwrap_or_else(|| open_status.to_string());
        return Err(format!("Không mở được link · {msg}"));
    }
    let body: Value = serde_json::from_slice(&open_bytes).map_err(|e| e.to_string())?;
    let ct = body["ciphertext"]
        .as_str()
        .ok_or("Thiếu ciphertext")?
        .to_string();
    tokio::task::spawn_blocking(move || {
        crate::share_crypto::open_share(
            &id,
            &secret,
            &ct,
            &password,
            &meta.password_salt,
            meta.kdf_iterations,
        )
    })
    .await
    .map_err(|e| e.to_string())?
}

// --- Team QA Vault API (/v1/teams/:teamId/qa-vault/*) ---

pub async fn qa_load_snapshot(
    client: Client,
    token: String,
    team_id: String,
) -> Result<QaVaultSnapshot> {
    if token.trim().is_empty() {
        return Err("Cần đăng nhập AMC Cloud để mở Team QA Vault.".into());
    }
    let base = format!("/v1/teams/{team_id}/qa-vault");
    let p_meta = format!("{base}/meta");
    let p_acc = format!("{base}/accounts");
    let p_st = format!("{base}/statuses");
    let p_lease = format!("{base}/leases");
    let (meta_v, acc_v, st_v, lease_v) = tokio::try_join!(
        api(client.clone(), &p_meta, &token, None),
        api(client.clone(), &p_acc, &token, None),
        api(client.clone(), &p_st, &token, None),
        api(client, &p_lease, &token, None),
    )?;
    let meta = if meta_v["meta"].is_null() {
        None
    } else {
        Some(
            serde_json::from_value::<QaVaultMeta>(meta_v["meta"].clone())
                .map_err(|e| e.to_string())?,
        )
    };
    let accounts = serde_json::from_value(acc_v["accounts"].clone()).unwrap_or_default();
    let statuses = serde_json::from_value(st_v["statuses"].clone()).unwrap_or_default();
    let leases = serde_json::from_value(lease_v["leases"].clone()).unwrap_or_default();
    Ok(QaVaultSnapshot {
        meta,
        accounts,
        statuses,
        leases,
    })
}

pub async fn qa_write_meta(
    client: Client,
    token: String,
    team_id: String,
    meta: QaVaultMeta,
) -> Result<()> {
    let (status, bytes) = api_request(
        &client,
        Method::PUT,
        &format!("/v1/teams/{team_id}/qa-vault/meta"),
        &token,
        Some(json!({ "meta": meta })),
    )
    .await?;
    if !status.is_success() {
        let msg = serde_json::from_slice::<Value>(&bytes)
            .ok()
            .and_then(|v| v["error"]["message"].as_str().map(str::to_string))
            .unwrap_or_else(|| status.to_string());
        return Err(format!("Lưu QA Vault meta lỗi · {status} · {msg}"));
    }
    Ok(())
}

pub async fn qa_put_account(
    client: Client,
    token: String,
    team_id: String,
    account_id: String,
    doc: QaAccountDoc,
) -> Result<()> {
    let (status, bytes) = api_request(
        &client,
        Method::PUT,
        &format!("/v1/teams/{team_id}/qa-vault/accounts/{account_id}"),
        &token,
        Some(json!({ "document": doc })),
    )
    .await?;
    if !status.is_success() {
        let msg = serde_json::from_slice::<Value>(&bytes)
            .ok()
            .and_then(|v| v["error"]["message"].as_str().map(str::to_string))
            .unwrap_or_else(|| status.to_string());
        return Err(format!("Lưu tài khoản QA lỗi · {status} · {msg}"));
    }
    Ok(())
}

pub async fn qa_delete_account(
    client: Client,
    token: String,
    team_id: String,
    account_id: String,
) -> Result<()> {
    let (status, bytes) = api_request(
        &client,
        Method::DELETE,
        &format!("/v1/teams/{team_id}/qa-vault/accounts/{account_id}"),
        &token,
        None,
    )
    .await?;
    if !status.is_success() {
        let msg = serde_json::from_slice::<Value>(&bytes)
            .ok()
            .and_then(|v| v["error"]["message"].as_str().map(str::to_string))
            .unwrap_or_else(|| status.to_string());
        return Err(format!("Xóa tài khoản QA lỗi · {status} · {msg}"));
    }
    Ok(())
}

pub async fn qa_put_status(
    client: Client,
    token: String,
    team_id: String,
    account_id: String,
    status_doc: QaAccountStatus,
) -> Result<()> {
    let (status, bytes) = api_request(
        &client,
        Method::PUT,
        &format!("/v1/teams/{team_id}/qa-vault/statuses/{account_id}"),
        &token,
        Some(json!({ "status": status_doc })),
    )
    .await?;
    if !status.is_success() {
        let msg = serde_json::from_slice::<Value>(&bytes)
            .ok()
            .and_then(|v| v["error"]["message"].as_str().map(str::to_string))
            .unwrap_or_else(|| status.to_string());
        return Err(format!("Cập nhật trạng thái QA lỗi · {status} · {msg}"));
    }
    Ok(())
}

pub async fn qa_take_lease(
    client: Client,
    token: String,
    team_id: String,
    account_id: String,
    lease: QaAccountLease,
) -> Result<bool> {
    let res = api(
        client,
        &format!("/v1/teams/{team_id}/qa-vault/leases/{account_id}"),
        &token,
        Some(json!({
            "holderName": lease.holder_name,
            "machine": lease.machine,
            "runId": lease.run_id,
            "expiresAt": lease.expires_at,
        })),
    )
    .await?;
    Ok(res["acquired"].as_bool().unwrap_or(false))
}

pub async fn qa_release_lease(
    client: Client,
    token: String,
    team_id: String,
    account_id: String,
    run_id: String,
) -> Result<()> {
    let (status, _) = api_request(
        &client,
        Method::DELETE,
        &format!("/v1/teams/{team_id}/qa-vault/leases/{account_id}?runId={run_id}"),
        &token,
        None,
    )
    .await?;
    if !status.is_success() {
        return Err(format!("Trả lease QA lỗi · {status}"));
    }
    Ok(())
}

pub async fn qa_add_audit(
    client: Client,
    token: String,
    team_id: String,
    event: Value,
) -> Result<()> {
    let _ = api(
        client,
        &format!("/v1/teams/{team_id}/qa-vault/audit"),
        &token,
        Some(json!({ "event": event })),
    )
    .await;
    Ok(())
}

pub async fn market(client: Client, token: String, product: Product) -> Result<Report> {
    market::parse(product, &api(client, &product.path(), &token, None).await?)
}

// --- AI Release Notes (Gemini 3.5 Flash primary -> AMC Workers AI fallback -> Git fallback) ---

pub fn resolve_gemini_key(saved_key: &str, project_dir: Option<&Path>) -> String {
    if !saved_key.trim().is_empty() {
        return saved_key.trim().to_string();
    }
    if let Some(dir) = project_dir
        && let Ok(env_text) = std::fs::read_to_string(dir.join(".env"))
    {
        for line in env_text.lines() {
            let trimmed = line.trim();
            if let Some(val) = trimmed.strip_prefix("GEMINI_API_KEY=") {
                let cleaned = val.trim().trim_matches(['"', '\'']);
                if !cleaned.is_empty() {
                    return cleaned.to_string();
                }
            }
        }
    }
    std::env::var("GEMINI_API_KEY")
        .or_else(|_| std::env::var("GOOGLE_API_KEY"))
        .unwrap_or_default()
        .trim()
        .to_string()
}

fn extract_gemini_text(v: &Value) -> Option<String> {
    if let Some(s) = v["output_text"].as_str().filter(|s| !s.trim().is_empty()) {
        return Some(s.trim().to_string());
    }
    if let Some(steps) = v["steps"].as_array() {
        for step in steps {
            if step["type"].as_str() == Some("model_output")
                && let Some(contents) = step["content"].as_array()
            {
                let joined: String = contents
                    .iter()
                    .filter(|c| c["type"].as_str() == Some("text"))
                    .filter_map(|c| c["text"].as_str())
                    .collect::<Vec<_>>()
                    .join("\n");
                if !joined.trim().is_empty() {
                    return Some(joined.trim().to_string());
                }
            }
        }
    }
    if let Some(cands) = v["candidates"].as_array() {
        for cand in cands {
            if let Some(parts) = cand["content"]["parts"].as_array() {
                let joined: String = parts
                    .iter()
                    .filter_map(|p| p["text"].as_str())
                    .collect::<Vec<_>>()
                    .join("\n");
                if !joined.trim().is_empty() {
                    return Some(joined.trim().to_string());
                }
            }
        }
    }
    None
}

enum AiAttempt {
    Text(String, String),
    QuotaExceeded,
    Failed(String),
}

async fn call_gemini_once(client: &Client, api_key: &str, prompt: &str) -> AiAttempt {
    let payload = json!({
        "model": "gemini-3.5-flash",
        "system_instruction": RELEASE_NOTE_SYSTEM_INSTRUCTION,
        "input": prompt,
        "generation_config": {
            "temperature": 0.25,
            "max_output_tokens": 2048,
            "thinking_level": "low"
        }
    });
    let res = match client
        .post(GEMINI_ENDPOINT)
        .header("Content-Type", "application/json; charset=utf-8")
        .header("x-goog-api-key", api_key)
        .json(&payload)
        .send()
        .await
    {
        Ok(r) => r,
        Err(e) => return AiAttempt::Failed(e.without_url().to_string()),
    };
    let status = res.status();
    if status.as_u16() == 429 {
        return AiAttempt::QuotaExceeded;
    }
    let bytes = match limited(res, 512 * 1024).await {
        Ok(b) => b,
        Err(e) => return AiAttempt::Failed(e),
    };
    if !status.is_success() {
        return AiAttempt::Failed(format!("Gemini HTTP {status}"));
    }
    match serde_json::from_slice::<Value>(&bytes)
        .ok()
        .and_then(|v| extract_gemini_text(&v))
    {
        Some(t) => AiAttempt::Text(t, "Gemini 3.5 Flash".into()),
        None => AiAttempt::Failed("Gemini trả về rỗng".into()),
    }
}

async fn call_workers_ai_once(client: &Client, token: &str, prompt: &str) -> AiAttempt {
    if token.is_empty() {
        return AiAttempt::Failed("Chưa đăng nhập AMC Cloud để dùng Workers AI fallback".into());
    }
    let payload = json!({
        "instructions": RELEASE_NOTE_SYSTEM_INSTRUCTION,
        "input": prompt
    });
    let (status, bytes) = match api_request(
        client,
        Method::POST,
        "/v1/ai/release-notes",
        token,
        Some(payload),
    )
    .await
    {
        Ok(v) => v,
        Err(e) => return AiAttempt::Failed(e),
    };
    if status.as_u16() == 429 {
        return AiAttempt::QuotaExceeded;
    }
    if !status.is_success() {
        return AiAttempt::Failed(format!("Workers AI HTTP {status}"));
    }
    match serde_json::from_slice::<Value>(&bytes) {
        Ok(v) => {
            let text = v["text"].as_str().unwrap_or_default().trim().to_string();
            let model = v["model"].as_str().unwrap_or("Workers AI").to_string();
            if text.is_empty() {
                AiAttempt::Failed("Workers AI trả về rỗng".into())
            } else {
                AiAttempt::Text(text, format!("Workers AI ({model})"))
            }
        }
        Err(e) => AiAttempt::Failed(e.to_string()),
    }
}

pub struct ReleaseNoteResult {
    pub text: String,
    pub source: String,
}

#[allow(clippy::too_many_arguments)]
pub async fn generate_release_notes(
    client: Client,
    amc_token: String,
    gemini_key: String,
    app_name: String,
    version: String,
    git_range: String,
    custom_prompt: String,
    commits_text: String,
    commit_subjects: Vec<String>,
) -> Result<ReleaseNoteResult> {
    let base_prompt = build_release_note_prompt(
        &app_name,
        &version,
        &git_range,
        &custom_prompt,
        &commits_text,
    );
    let mut use_workers_ai = gemini_key.trim().is_empty();

    let run_once = |prompt: String, workers: bool| {
        let c = client.clone();
        let gkey = gemini_key.clone();
        let tok = amc_token.clone();
        async move {
            if !workers {
                match call_gemini_once(&c, &gkey, &prompt).await {
                    AiAttempt::QuotaExceeded => {
                        (call_workers_ai_once(&c, &tok, &prompt).await, true)
                    }
                    other => (other, false),
                }
            } else {
                (call_workers_ai_once(&c, &tok, &prompt).await, true)
            }
        }
    };

    let (first, switched) = run_once(base_prompt.clone(), use_workers_ai).await;
    use_workers_ai = switched;

    let (candidate_text, source) = match first {
        AiAttempt::Text(t, src) => (clean_release_note(&t), src),
        AiAttempt::QuotaExceeded => {
            return Ok(ReleaseNoteResult {
                text: fallback_release_note(&app_name, &commit_subjects),
                source: "Git fallback (hết quota AI)".into(),
            });
        }
        AiAttempt::Failed(reason) => {
            return Ok(ReleaseNoteResult {
                text: fallback_release_note(&app_name, &commit_subjects),
                source: format!("Git fallback ({reason})"),
            });
        }
    };

    if let Err(reason) = validate_release_note(&candidate_text, &app_name) {
        let retry_prompt = format!(
            "{base_prompt}\n\nPrevious draft failed validation ({reason}). Rewrite strictly following all rules, keeping Vietnamese user-friendly phrasing and <= 500 characters."
        );
        let (second, _) = run_once(retry_prompt, use_workers_ai).await;
        if let AiAttempt::Text(t2, src2) = second {
            let cleaned2 = clean_release_note(&t2);
            if validate_release_note(&cleaned2, &app_name).is_ok() {
                return Ok(ReleaseNoteResult {
                    text: cleaned2,
                    source: src2,
                });
            }
        }
        return Ok(ReleaseNoteResult {
            text: fallback_release_note(&app_name, &commit_subjects),
            source: format!("{source} -> fallback ({reason})"),
        });
    }

    Ok(ReleaseNoteResult {
        text: candidate_text,
        source,
    })
}

// --- GitHub REST API (mirrors lib/app/modules/git_manager/services/github_pr_service.dart) ---

fn github_req(client: &Client, method: Method, path: &str, token: &str) -> reqwest::RequestBuilder {
    let mut b = client
        .request(method, format!("{GITHUB_API}{path}"))
        .header("Accept", "application/vnd.github+json")
        .header("X-GitHub-Api-Version", "2022-11-28")
        .header("User-Agent", "AMC-Git-Manager");
    if !token.trim().is_empty() {
        b = b.bearer_auth(token.trim());
    }
    b
}

pub async fn github_verify(client: Client, token: String) -> Result<GitHubUser> {
    if token.trim().is_empty() {
        return Err("Nhập GitHub Personal Access Token trước.".into());
    }
    let res = github_req(&client, Method::GET, "/user", &token)
        .send()
        .await
        .map_err(|e| e.without_url().to_string())?;
    let status = res.status();
    let scopes = res
        .headers()
        .get("x-oauth-scopes")
        .and_then(|v| v.to_str().ok())
        .map(|s| {
            s.split(',')
                .map(|x| x.trim().to_string())
                .filter(|x| !x.is_empty())
                .collect::<Vec<_>>()
        })
        .unwrap_or_default();
    let bytes = limited(res, 256 * 1024).await?;
    if !status.is_success() {
        return Err(format!("GitHub xác thực thất bại · {status}"));
    }
    let v: Value = serde_json::from_slice(&bytes).map_err(|e| e.to_string())?;
    let login = v["login"]
        .as_str()
        .filter(|s| !s.is_empty())
        .ok_or("Không đọc được GitHub login")?
        .to_string();
    Ok(GitHubUser { login, scopes })
}

pub async fn github_repo_access(
    client: Client,
    token: String,
    owner: String,
    repo: String,
) -> Result<RepoAccess> {
    let path = format!("/repos/{owner}/{repo}");
    let res = github_req(&client, Method::GET, &path, &token)
        .send()
        .await
        .map_err(|e| e.without_url().to_string())?;
    let status = res.status();
    let bytes = limited(res, 256 * 1024).await?;
    if !status.is_success() {
        return Err(format!("GitHub repo · {status}"));
    }
    let v: Value = serde_json::from_slice(&bytes).map_err(|e| e.to_string())?;
    Ok(RepoAccess {
        can_push: v["permissions"]["push"].as_bool().unwrap_or(false)
            || v["permissions"]["admin"].as_bool().unwrap_or(false),
        is_private: v["private"].as_bool().unwrap_or(false),
        default_branch: v["default_branch"].as_str().unwrap_or("main").to_string(),
    })
}

fn parse_pr_json(v: &Value, already_existed: bool) -> Option<PullRequestSummary> {
    Some(PullRequestSummary {
        number: v["number"].as_u64()?,
        html_url: v["html_url"].as_str()?.to_string(),
        title: v["title"].as_str().unwrap_or_default().to_string(),
        head: v["head"]["ref"].as_str().unwrap_or_default().to_string(),
        base: v["base"]["ref"].as_str().unwrap_or_default().to_string(),
        draft: v["draft"].as_bool().unwrap_or(false),
        user: v["user"]["login"].as_str().unwrap_or_default().to_string(),
        already_existed,
    })
}

pub async fn github_list_prs(
    client: Client,
    token: String,
    owner: String,
    repo: String,
) -> Result<Vec<PullRequestSummary>> {
    let path = format!("/repos/{owner}/{repo}/pulls?state=open&per_page=20");
    let res = github_req(&client, Method::GET, &path, &token)
        .send()
        .await
        .map_err(|e| e.without_url().to_string())?;
    let status = res.status();
    let bytes = limited(res, 512 * 1024).await?;
    if !status.is_success() {
        return Err(format!("GitHub PR list · {status}"));
    }
    let arr: Vec<Value> = serde_json::from_slice(&bytes).map_err(|e| e.to_string())?;
    Ok(arr.iter().filter_map(|v| parse_pr_json(v, false)).collect())
}

#[allow(clippy::too_many_arguments)]
pub async fn github_create_pr(
    client: Client,
    token: String,
    owner: String,
    repo: String,
    title: String,
    head: String,
    base: String,
    body: String,
    draft: bool,
) -> Result<PullRequestSummary> {
    if token.trim().is_empty() {
        return Err("Cần GitHub PAT để tạo Pull Request.".into());
    }
    if title.trim().is_empty() || head.trim().is_empty() || base.trim().is_empty() {
        return Err("Điền đủ tiêu đề, nhánh nguồn (head) và nhánh đích (base).".into());
    }
    let path = format!("/repos/{owner}/{repo}/pulls");
    let res = github_req(&client, Method::POST, &path, &token)
        .json(&json!({
            "title": title.trim(),
            "head": head.trim(),
            "base": base.trim(),
            "body": body,
            "draft": draft
        }))
        .send()
        .await
        .map_err(|e| e.without_url().to_string())?;
    let status = res.status();
    let bytes = limited(res, 256 * 1024).await?;
    if status.is_success() {
        let v: Value = serde_json::from_slice(&bytes).map_err(|e| e.to_string())?;
        return parse_pr_json(&v, false).ok_or_else(|| "Phản hồi PR không hợp lệ".into());
    }
    if status.as_u16() == 422 {
        // Mirror Flutter: look up existing open PR for `{owner}:{head}` -> `{base}`.
        let lookup = format!(
            "/repos/{owner}/{repo}/pulls?state=open&head={owner}:{}&base={}",
            head.trim(),
            base.trim()
        );
        let r2 = github_req(&client, Method::GET, &lookup, &token)
            .send()
            .await
            .map_err(|e| e.without_url().to_string())?;
        if r2.status().is_success() {
            let b2 = limited(r2, 256 * 1024).await?;
            if let Ok(arr) = serde_json::from_slice::<Vec<Value>>(&b2)
                && let Some(first) = arr.first()
                && let Some(pr) = parse_pr_json(first, true)
            {
                return Ok(pr);
            }
        }
    }
    let detail = serde_json::from_slice::<Value>(&bytes)
        .ok()
        .and_then(|v| v["message"].as_str().map(str::to_string))
        .unwrap_or_else(|| status.to_string());
    Err(format!("Tạo PR thất bại · {status} · {detail}"))
}

// --- AMC Team API Tools Sync (mirrors cloudflare/amc-api/src/apiTools.ts) ---

pub async fn team_load_api_tools(
    client: Client,
    token: String,
    team_id: String,
) -> Result<ApiToolSnapshot> {
    let val = api(
        client,
        &format!("/v1/teams/{team_id}/api-tools"),
        &token,
        None,
    )
    .await?;
    let mut snap: ApiToolSnapshot = serde_json::from_value(val).map_err(|e| e.to_string())?;
    snap.sort_all();
    Ok(snap)
}

pub async fn team_replace_api_tools(
    client: Client,
    token: String,
    team_id: String,
    segment: &'static str,
    items: Value,
) -> Result<()> {
    let (status, bytes) = api_request(
        &client,
        Method::PUT,
        &format!("/v1/teams/{team_id}/api-tools/{segment}"),
        &token,
        Some(json!({ "items": items })),
    )
    .await?;
    if !status.is_success() {
        let msg = serde_json::from_slice::<Value>(&bytes)
            .ok()
            .and_then(|v| v["error"]["message"].as_str().map(str::to_string))
            .unwrap_or_else(|| status.to_string());
        return Err(format!("Đồng bộ Team ({segment}) lỗi · {status} · {msg}"));
    }
    Ok(())
}

pub async fn team_delete_api_collection(
    client: Client,
    token: String,
    team_id: String,
    collection_id: String,
) -> Result<()> {
    let (status, bytes) = api_request(
        &client,
        Method::DELETE,
        &format!("/v1/teams/{team_id}/api-tools/collections/{collection_id}"),
        &token,
        None,
    )
    .await?;
    if !status.is_success() {
        let msg = serde_json::from_slice::<Value>(&bytes)
            .ok()
            .and_then(|v| v["error"]["message"].as_str().map(str::to_string))
            .unwrap_or_else(|| status.to_string());
        return Err(format!("Xóa collection trên Team lỗi · {status} · {msg}"));
    }
    Ok(())
}

pub async fn team_import_local_api_tools(
    client: Client,
    token: String,
    team_id: String,
    local: ApiToolSnapshot,
) -> Result<ApiToolSnapshot> {
    let remote = team_load_api_tools(client.clone(), token.clone(), team_id.clone()).await?;
    let merged = merge_snapshots(&remote, &local);
    team_replace_api_tools(
        client.clone(),
        token.clone(),
        team_id.clone(),
        "collections",
        serde_json::to_value(&merged.collections).map_err(|e| e.to_string())?,
    )
    .await?;
    team_replace_api_tools(
        client.clone(),
        token.clone(),
        team_id.clone(),
        "folders",
        serde_json::to_value(&merged.folders).map_err(|e| e.to_string())?,
    )
    .await?;
    team_replace_api_tools(
        client.clone(),
        token.clone(),
        team_id.clone(),
        "requests",
        serde_json::to_value(&merged.requests).map_err(|e| e.to_string())?,
    )
    .await?;
    team_replace_api_tools(
        client,
        token,
        team_id,
        "quick-requests",
        serde_json::to_value(&merged.quick_requests).map_err(|e| e.to_string())?,
    )
    .await?;
    Ok(merged)
}

// --- HTTP Request Execution (Full ApiToolRequest + env interpolation + legacy Request) ---

pub struct HttpExecOutput {
    pub status_code: u16,
    pub duration_ms: u64,
    pub formatted: String,
}

pub async fn execute_api_tool_request(
    req: ApiToolRequest,
    vars: HashMap<String, String>,
    param_key: String,
    param_val: String,
) -> Result<HttpExecOutput> {
    let interpolated_url = interpolate_template(req.url.trim(), &vars);
    let mut target = Url::parse(&interpolated_url).map_err(|e| e.to_string())?;
    if !matches!(target.scheme(), "http" | "https") {
        return Err("Chỉ hỗ trợ HTTP và HTTPS".into());
    }
    if !param_key.trim().is_empty() {
        target.query_pairs_mut().append_pair(
            &interpolate_template(param_key.trim(), &vars),
            &interpolate_template(&param_val, &vars),
        );
    }

    let method = Method::from_bytes(req.method.trim().to_uppercase().as_bytes())
        .map_err(|e| e.to_string())?;
    let mut builder = client().request(method, target);
    let mut has_auth_header = false;

    for h in req
        .headers
        .iter()
        .filter(|h| h.enabled && !h.name.trim().is_empty())
    {
        let name = interpolate_template(h.name.trim(), &vars);
        let lower = name.to_lowercase();
        if matches!(lower.as_str(), "content-length" | "transfer-encoding") {
            continue;
        }
        if lower == "authorization" {
            has_auth_header = true;
        }
        builder = builder.header(name, interpolate_template(h.value.trim(), &vars));
    }

    match req.authorization.auth_type.as_str() {
        "bearer" => {
            let tok = interpolate_template(req.authorization.token.trim(), &vars);
            if !tok.is_empty() {
                if has_auth_header {
                    return Err("Đã có Authorization trong Headers.".into());
                }
                builder = builder.bearer_auth(tok);
            }
        }
        "basic" => {
            let user = interpolate_template(&req.authorization.username, &vars);
            let pass = interpolate_template(&req.authorization.password, &vars);
            if !user.is_empty() || !pass.is_empty() {
                let encoded = STANDARD.encode(format!("{user}:{pass}"));
                builder = builder.header("Authorization", format!("Basic {encoded}"));
            }
        }
        "apiKey" => {
            let k = interpolate_template(req.authorization.api_key_name.trim(), &vars);
            let v = interpolate_template(req.authorization.api_key_value.trim(), &vars);
            if !k.is_empty() {
                builder = builder.header(k, v);
            }
        }
        _ => {}
    }

    match req.body_mode.as_str() {
        "urlEncoded" => {
            let pairs: Vec<(String, String)> = req
                .url_encoded_fields
                .iter()
                .filter(|f| f.enabled && !f.name.trim().is_empty())
                .map(|f| {
                    (
                        interpolate_template(f.name.trim(), &vars),
                        interpolate_template(&f.value, &vars),
                    )
                })
                .collect();
            if !pairs.is_empty() {
                builder = builder.form(&pairs);
            }
        }
        _ => {
            let body = interpolate_template(&req.body, &vars);
            if !body.is_empty() {
                builder = builder.body(body);
            }
        }
    }

    let start = std::time::Instant::now();
    let response = builder
        .send()
        .await
        .map_err(|e| e.without_url().to_string())?;
    let status = response.status();
    let header_summary = response
        .headers()
        .iter()
        .take(12)
        .map(|(k, v)| format!("{k}: {}", v.to_str().unwrap_or("<binary>")))
        .collect::<Vec<_>>()
        .join("\n");
    let data = limited(response, 2 * 1024 * 1024).await?;
    let duration_ms = start.elapsed().as_millis() as u64;
    let body_text = serde_json::from_slice::<Value>(&data)
        .ok()
        .and_then(|v| serde_json::to_string_pretty(&v).ok())
        .unwrap_or_else(|| String::from_utf8_lossy(&data).into_owned());
    let formatted = format!(
        "{status}  ·  {duration_ms} ms  ·  {} B\n\n--- Headers ---\n{header_summary}\n\n--- Body ---\n{body_text}",
        data.len()
    );
    Ok(HttpExecOutput {
        status_code: status.as_u16(),
        duration_ms,
        formatted,
    })
}

pub async fn send(
    method: &'static str,
    url: String,
    headers: String,
    body: String,
) -> Result<String> {
    let target = Url::parse(url.trim()).map_err(|e| e.to_string())?;
    if !matches!(target.scheme(), "http" | "https") {
        return Err("Chỉ hỗ trợ HTTP và HTTPS".into());
    }
    let mut request = client().request(
        Method::from_bytes(method.as_bytes()).map_err(|e| e.to_string())?,
        target,
    );
    for line in headers.lines().filter(|s| !s.trim().is_empty()) {
        let (k, v) = line
            .split_once(':')
            .ok_or("Header cần có dạng Name: value")?;
        request = request.header(k.trim(), v.trim());
    }
    if !body.is_empty() {
        request = request.body(body)
    }
    let start = std::time::Instant::now();
    let response = request
        .send()
        .await
        .map_err(|e| e.without_url().to_string())?;
    let status = response.status();
    let data = limited(response, 512 * 1024).await?;
    let value = serde_json::from_slice::<Value>(&data)
        .ok()
        .and_then(|v| serde_json::to_string_pretty(&v).ok())
        .unwrap_or_else(|| String::from_utf8_lossy(&data).into_owned());
    Ok(format!(
        "{status}  ·  {} ms  ·  {} B\n\n{value}",
        start.elapsed().as_millis(),
        data.len()
    ))
}

#[derive(Clone, PartialEq, Eq)]
pub struct Request {
    pub fields: HashMap<Field, String>,
    pub method: &'static str,
}
impl Request {
    pub const FIELDS: [Field; 11] = [
        Field::RequestName,
        Field::Url,
        Field::Headers,
        Field::Request,
        Field::ParamKey,
        Field::ParamValue,
        Field::Bearer,
        Field::AuthUser,
        Field::AuthPass,
        Field::ApiKeyName,
        Field::ApiKeyValue,
    ];
    pub fn empty() -> Self {
        Self {
            fields: HashMap::new(),
            method: "GET",
        }
    }
    pub fn get(&self, k: Field) -> &str {
        self.fields.get(&k).map(String::as_str).unwrap_or("")
    }
    pub fn url(&self) -> Result<Url> {
        let mut url = Url::parse(self.get(Field::Url).trim()).map_err(|e| e.to_string())?;
        if !self.get(Field::ParamKey).is_empty() {
            url.query_pairs_mut()
                .append_pair(self.get(Field::ParamKey), self.get(Field::ParamValue));
        }
        Ok(url)
    }
    pub async fn execute(self) -> Result<String> {
        let mut headers = self.get(Field::Headers).to_owned();
        if !self.get(Field::Bearer).is_empty() {
            if headers
                .lines()
                .any(|l| l.trim().to_lowercase().starts_with("authorization:"))
            {
                return Err("Đã có Authorization trong Headers.".into());
            }
            headers.push_str("\nAuthorization: Bearer ");
            headers.push_str(self.get(Field::Bearer));
        }
        send(
            self.method,
            self.url()?.to_string(),
            headers,
            self.get(Field::Request).to_owned(),
        )
        .await
    }
}

pub const FLOW_ENV: [(&str, &str); 3] = [
    ("Production", "https://qlct-api.huynhphuocdat2.workers.dev"),
    (
        "Staging",
        "https://qlct-api-staging.huynhphuocdat2.workers.dev",
    ),
    ("Local", "http://127.0.0.1:8787"),
];
#[derive(Clone)]
pub struct FlowSession {
    pub env: usize,
    pub access: zeroize::Zeroizing<String>,
    pub refresh: zeroize::Zeroizing<String>,
}
pub async fn flow_login(
    client: Client,
    env: usize,
    email: String,
    password: zeroize::Zeroizing<String>,
) -> Result<FlowSession> {
    let res = client
        .post(format!("{}/v1/auth/login", FLOW_ENV[env].1))
        .json(&json!({"email":email.trim(),"password":password.as_str()}))
        .send()
        .await
        .map_err(|_| "Không kết nối được FlowFin")?
        .error_for_status()
        .map_err(|_| "Không đăng nhập được FlowFin")?;
    let mut data: Value = serde_json::from_slice(&limited(res, 262144).await?)
        .map_err(|_| "Phản hồi không hợp lệ")?;
    let mut get = |key: &str| match data[key].take() {
        Value::String(s) if !s.is_empty() => Ok(zeroize::Zeroizing::new(s)),
        _ => Err("Thiếu phiên FlowFin"),
    };
    Ok(FlowSession {
        env,
        access: get("accessToken")?,
        refresh: get("refreshToken")?,
    })
}
pub async fn flow_get(
    client: Client,
    env: usize,
    path: &'static str,
    session: Option<FlowSession>,
) -> Result<String> {
    let url = format!("{}{}", FLOW_ENV[env].1, path);
    let mut req = client.get(&url);
    if path != "/health" {
        let s = session
            .filter(|s| s.env == env)
            .ok_or("Đăng nhập FlowFin trước.")?;
        if path == "/v1/auth/logout" {
            req = client
                .post(url)
                .json(&json!({"refreshToken":s.refresh.as_str(),"allDevices":false}))
        }
        req = req.bearer_auth(s.access.as_str());
    }
    let response = req
        .send()
        .await
        .map_err(|_| "Không kết nối được FlowFin")?
        .error_for_status()
        .map_err(|e| e.without_url().to_string())?;
    if path == "/v1/auth/logout" {
        return Ok("Đã đăng xuất FlowFin.".into());
    }
    let value: Value = serde_json::from_slice(&limited(response, 1024 * 1024).await?)
        .map_err(|_| "Phản hồi FlowFin không hợp lệ")?;
    serde_json::to_string_pretty(&value).map_err(|e| e.to_string())
}

pub async fn flow_refresh(client: Client, session: FlowSession) -> Result<FlowSession> {
    let res = client
        .post(format!("{}/v1/auth/refresh", FLOW_ENV[session.env].1))
        .json(&json!({ "refreshToken": session.refresh.as_str() }))
        .send()
        .await
        .map_err(|_| "Không kết nối được FlowFin để làm mới phiên")?
        .error_for_status()
        .map_err(|_| "Phiên FlowFin đã hết hạn — vui lòng đăng nhập lại")?;
    let mut data: Value = serde_json::from_slice(&limited(res, 262144).await?)
        .map_err(|_| "Phản hồi refresh FlowFin không hợp lệ")?;
    let mut get = |key: &str| match data[key].take() {
        Value::String(s) if !s.is_empty() => Ok(zeroize::Zeroizing::new(s)),
        _ => Err("Thiếu token mới từ FlowFin"),
    };
    Ok(FlowSession {
        env: session.env,
        access: get("accessToken")?,
        refresh: get("refreshToken")?,
    })
}

async fn flow_send_with_refresh(
    client: &Client,
    method: Method,
    path_and_query: &str,
    session: FlowSession,
    body: Option<Value>,
    extra_header: Option<(&str, String)>,
) -> Result<(Value, FlowSession)> {
    let run = |sess: &FlowSession| {
        let url = format!("{}{path_and_query}", FLOW_ENV[sess.env].1);
        let mut req = client
            .request(method.clone(), url)
            .header("Accept", "application/json")
            .bearer_auth(sess.access.as_str());
        if let Some((hk, hv)) = &extra_header {
            req = req.header(*hk, hv.as_str());
        }
        if let Some(b) = &body {
            req = req.json(b);
        }
        req.send()
    };

    let mut active = session;
    let mut res = run(&active)
        .await
        .map_err(|_| "Không kết nối được FlowFin")?;
    if res.status().as_u16() == 401 {
        active = flow_refresh(client.clone(), active).await?;
        res = run(&active)
            .await
            .map_err(|_| "Không kết nối được FlowFin")?;
    }
    let status = res.status();
    let bytes = limited(res, 2 * 1024 * 1024).await?;
    if !status.is_success() {
        let msg = serde_json::from_slice::<Value>(&bytes)
            .ok()
            .and_then(|v| v["error"]["message"].as_str().map(str::to_string))
            .unwrap_or_else(|| status.to_string());
        return Err(format!("FlowFin · {status} · {msg}"));
    }
    if bytes.is_empty() {
        return Ok((json!({}), active));
    }
    let val: Value =
        serde_json::from_slice(&bytes).map_err(|_| "Phản hồi FlowFin không phải JSON hợp lệ")?;
    Ok((val, active))
}

fn parse_minor_val(v: &Value) -> i64 {
    if let Some(n) = v.as_i64() {
        return n;
    }
    if let Some(s) = v.as_str()
        && let Ok(n) = s.trim().parse::<i64>()
    {
        return n;
    }
    0
}

fn parse_flow_wallet(v: &Value) -> FlowWallet {
    FlowWallet {
        id: v["id"].as_str().unwrap_or_default().to_string(),
        name: v["name"].as_str().unwrap_or_default().to_string(),
        wallet_type: v["type"].as_str().unwrap_or("cash").to_string(),
        currency: v["currency"].as_str().unwrap_or("VND").to_string(),
        initial_balance_minor: parse_minor_val(&v["initialBalanceMinor"]),
        include_in_total: v["includeInTotal"].as_bool().unwrap_or(true),
        archived: v["archivedAt"]
            .as_str()
            .is_some_and(|s| !s.trim().is_empty()),
        version: v["version"].as_i64().unwrap_or(1),
    }
}

fn parse_flow_category(v: &Value) -> FlowCategory {
    FlowCategory {
        id: v["id"].as_str().unwrap_or_default().to_string(),
        name: v["name"].as_str().unwrap_or_default().to_string(),
        kind: v["kind"].as_str().unwrap_or("expense").to_string(),
        archived: v["archivedAt"]
            .as_str()
            .is_some_and(|s| !s.trim().is_empty()),
        version: v["version"].as_i64().unwrap_or(1),
    }
}

fn parse_flow_budget(v: &Value) -> FlowBudget {
    FlowBudget {
        id: v["id"].as_str().unwrap_or_default().to_string(),
        scope: v["scope"].as_str().unwrap_or("total").to_string(),
        period_key: v["periodKey"].as_str().unwrap_or_default().to_string(),
        limit_minor: parse_minor_val(&v["limitMinor"]),
        category_id: v["categoryId"].as_str().map(str::to_string),
        version: v["version"].as_i64().unwrap_or(1),
    }
}

fn parse_flow_tx(v: &Value) -> FlowTransaction {
    FlowTransaction {
        id: v["id"].as_str().unwrap_or_default().to_string(),
        tx_type: v["type"].as_str().unwrap_or("expense").to_string(),
        amount_minor: parse_minor_val(&v["amountMinor"]),
        currency: v["currency"].as_str().unwrap_or("VND").to_string(),
        wallet_id: v["walletId"].as_str().unwrap_or_default().to_string(),
        to_wallet_id: v["toWalletId"].as_str().map(str::to_string),
        category_id: v["categoryId"].as_str().map(str::to_string),
        local_date: v["localDate"].as_str().unwrap_or_default().to_string(),
        note: v["note"].as_str().unwrap_or_default().to_string(),
        version: v["version"].as_i64().unwrap_or(1),
    }
}

#[derive(Clone)]
pub struct FlowDashboardPayload {
    pub session: FlowSession,
    pub bootstrap: FlowBootstrapData,
    pub stats: FlowStatsOverview,
    pub transactions: FlowTransactionPage,
}

pub async fn flow_load_dashboard(
    client: Client,
    session: FlowSession,
    from_date: String,
    to_date: String,
    type_filter: String,
    query: String,
) -> Result<FlowDashboardPayload> {
    let (boot_v, sess1) =
        flow_send_with_refresh(&client, Method::GET, "/v1/bootstrap", session, None, None).await?;
    let bootstrap = FlowBootstrapData {
        user_email: boot_v["user"]["email"]
            .as_str()
            .unwrap_or_default()
            .to_string(),
        user_name: boot_v["user"]["displayName"]
            .as_str()
            .unwrap_or_default()
            .to_string(),
        wallets: boot_v["wallets"]
            .as_array()
            .map(|a| a.iter().map(parse_flow_wallet).collect())
            .unwrap_or_default(),
        categories: boot_v["categories"]
            .as_array()
            .map(|a| a.iter().map(parse_flow_category).collect())
            .unwrap_or_default(),
        budgets: boot_v["budgets"]
            .as_array()
            .map(|a| a.iter().map(parse_flow_budget).collect())
            .unwrap_or_default(),
        insight_title: boot_v["latestInsight"]["title"]
            .as_str()
            .unwrap_or_default()
            .to_string(),
        insight_summary: boot_v["latestInsight"]["summary"]
            .as_str()
            .unwrap_or_default()
            .to_string(),
    };

    let stats_path = format!("/v1/stats/overview?from={from_date}&to={to_date}");
    let (stats, sess2) =
        match flow_send_with_refresh(&client, Method::GET, &stats_path, sess1.clone(), None, None)
            .await
        {
            Ok((sv, s)) => {
                let mut wb = std::collections::BTreeMap::new();
                if let Some(arr) = sv["walletBalances"].as_array() {
                    for w in arr {
                        if let Some(wid) = w["walletId"].as_str() {
                            wb.insert(wid.to_string(), parse_minor_val(&w["balanceMinor"]));
                        }
                    }
                }
                (
                    FlowStatsOverview {
                        from: sv["from"].as_str().unwrap_or(&from_date).to_string(),
                        to: sv["to"].as_str().unwrap_or(&to_date).to_string(),
                        total_balance_minor: parse_minor_val(&sv["totalBalanceMinor"]),
                        income_minor: parse_minor_val(&sv["incomeMinor"]),
                        expense_minor: parse_minor_val(&sv["expenseMinor"]),
                        net_minor: parse_minor_val(&sv["netMinor"]),
                        estimated: sv["estimated"].as_bool().unwrap_or(false),
                        wallet_balances: wb,
                    },
                    s,
                )
            }
            Err(_) => (FlowStatsOverview::default(), sess1),
        };

    let mut tx_url = Url::parse("https://placeholder.local/v1/transactions").unwrap();
    {
        let mut qp = tx_url.query_pairs_mut();
        qp.append_pair("limit", "50");
        if !type_filter.is_empty() && type_filter != "all" {
            qp.append_pair("type", &type_filter);
        }
        if !query.trim().is_empty() {
            qp.append_pair("q", query.trim());
        }
    }
    let tx_path = format!("/v1/transactions?{}", tx_url.query().unwrap_or("limit=50"));
    let (tx_v, sess3) =
        flow_send_with_refresh(&client, Method::GET, &tx_path, sess2, None, None).await?;
    let transactions = FlowTransactionPage {
        items: tx_v["items"]
            .as_array()
            .map(|a| a.iter().map(parse_flow_tx).collect())
            .unwrap_or_default(),
        next_cursor: tx_v["nextCursor"].as_str().unwrap_or_default().to_string(),
        income_minor: parse_minor_val(&tx_v["totals"]["incomeMinor"]),
        expense_minor: parse_minor_val(&tx_v["totals"]["expenseMinor"]),
    };

    Ok(FlowDashboardPayload {
        session: sess3,
        bootstrap,
        stats,
        transactions,
    })
}

#[allow(clippy::too_many_arguments)]
pub async fn flow_create_transaction(
    client: Client,
    session: FlowSession,
    tx_type: String,
    amount_minor: i64,
    wallet_id: String,
    to_wallet_id: Option<String>,
    category_id: Option<String>,
    local_date: String,
    note: String,
) -> Result<(FlowTransaction, FlowSession)> {
    let mut payload = json!({
        "id": uuid::Uuid::new_v4().to_string(),
        "clientMutationId": uuid::Uuid::new_v4().to_string(),
        "type": tx_type,
        "amountMinor": amount_minor.to_string(),
        "walletId": wallet_id,
        "localDate": local_date,
        "source": "manual"
    });
    if let Some(cid) = category_id.filter(|s| !s.is_empty()) {
        payload["categoryId"] = json!(cid);
    }
    if let Some(tw) = to_wallet_id.filter(|s| !s.is_empty()) {
        payload["toWalletId"] = json!(tw);
    }
    if !note.trim().is_empty() {
        payload["note"] = json!(note.trim());
    }
    let (val, sess) = flow_send_with_refresh(
        &client,
        Method::POST,
        "/v1/transactions",
        session,
        Some(payload),
        None,
    )
    .await?;
    let inner = if val["transaction"].is_object() {
        &val["transaction"]
    } else {
        &val
    };
    Ok((parse_flow_tx(inner), sess))
}

pub async fn flow_delete_transaction(
    client: Client,
    session: FlowSession,
    tx_id: String,
    base_version: i64,
) -> Result<FlowSession> {
    let path = format!("/v1/transactions/{tx_id}?baseVersion={base_version}");
    let (_, sess) = flow_send_with_refresh(
        &client,
        Method::DELETE,
        &path,
        session,
        None,
        Some(("X-Client-Mutation-Id", uuid::Uuid::new_v4().to_string())),
    )
    .await?;
    Ok(sess)
}

pub async fn flow_create_wallet(
    client: Client,
    session: FlowSession,
    name: String,
    wallet_type: String,
    initial_balance_minor: i64,
    opened_on: String,
) -> Result<(FlowWallet, FlowSession)> {
    let payload = json!({
        "id": uuid::Uuid::new_v4().to_string(),
        "clientMutationId": uuid::Uuid::new_v4().to_string(),
        "name": name.trim(),
        "type": wallet_type,
        "initialBalanceMinor": initial_balance_minor.to_string(),
        "openedOn": opened_on,
        "includeInTotal": true,
        "sortOrder": 0
    });
    let (val, sess) = flow_send_with_refresh(
        &client,
        Method::POST,
        "/v1/wallets",
        session,
        Some(payload),
        None,
    )
    .await?;
    let inner = if val["wallet"].is_object() {
        &val["wallet"]
    } else {
        &val
    };
    Ok((parse_flow_wallet(inner), sess))
}

// --- AMC Pro Billing API (/v1/billing/*) ---

pub async fn billing_status(client: Client, token: String) -> Result<BillingStatus> {
    if token.trim().is_empty() {
        return Err("Đăng nhập AMC Cloud để xem trạng thái gói Pro.".into());
    }
    let val = api(client, "/v1/billing/status", &token, None).await?;
    serde_json::from_value(val).map_err(|e| e.to_string())
}

pub async fn billing_redeem(
    client: Client,
    token: String,
    code: String,
) -> Result<BillingEntitlement> {
    if token.trim().is_empty() {
        return Err("Đăng nhập AMC Cloud để kích hoạt mã Pro.".into());
    }
    let val = api(
        client,
        "/v1/billing/redeem",
        &token,
        Some(json!({ "code": code.trim().to_uppercase() })),
    )
    .await?;
    serde_json::from_value(val["entitlement"].clone()).map_err(|e| e.to_string())
}

pub async fn billing_admin_list_keys(
    client: Client,
    token: String,
) -> Result<Vec<BillingLicenseKey>> {
    let val = api(client, "/v1/billing/admin/keys", &token, None).await?;
    serde_json::from_value(val["keys"].clone()).map_err(|e| e.to_string())
}

pub async fn billing_admin_create_key(
    client: Client,
    token: String,
    plan_id: String,
    note: String,
) -> Result<BillingLicenseKey> {
    let val = api(
        client,
        "/v1/billing/admin/keys",
        &token,
        Some(json!({ "planId": plan_id, "note": note.trim() })),
    )
    .await?;
    serde_json::from_value(val["key"].clone()).map_err(|e| e.to_string())
}

pub async fn billing_admin_revoke_key(client: Client, token: String, key_id: String) -> Result<()> {
    let (status, bytes) = api_request(
        &client,
        Method::DELETE,
        &format!("/v1/billing/admin/keys/{key_id}"),
        &token,
        None,
    )
    .await?;
    if !status.is_success() {
        let msg = serde_json::from_slice::<Value>(&bytes)
            .ok()
            .and_then(|v| v["error"]["message"].as_str().map(str::to_string))
            .unwrap_or_else(|| status.to_string());
        return Err(format!("Thu hồi mã lỗi · {status} · {msg}"));
    }
    Ok(())
}

pub async fn billing_admin_grant(
    client: Client,
    token: String,
    email: String,
    plan_id: String,
    note: String,
) -> Result<BillingEntitlement> {
    let val = api(
        client,
        "/v1/billing/admin/grant",
        &token,
        Some(json!({
            "email": email.trim(),
            "planId": plan_id,
            "note": note.trim()
        })),
    )
    .await?;
    serde_json::from_value(val["entitlement"].clone()).map_err(|e| e.to_string())
}

pub async fn billing_admin_save_payment(
    client: Client,
    token: String,
    cfg: VietQrPaymentConfig,
) -> Result<VietQrPaymentConfig> {
    let (status, bytes) = api_request(
        &client,
        Method::PUT,
        "/v1/billing/admin/payment-config",
        &token,
        Some(serde_json::to_value(&cfg).map_err(|e| e.to_string())?),
    )
    .await?;
    if !status.is_success() {
        let msg = serde_json::from_slice::<Value>(&bytes)
            .ok()
            .and_then(|v| v["error"]["message"].as_str().map(str::to_string))
            .unwrap_or_else(|| status.to_string());
        return Err(format!("Lưu cấu hình VietQR lỗi · {status} · {msg}"));
    }
    let val: Value = serde_json::from_slice(&bytes).map_err(|e| e.to_string())?;
    serde_json::from_value(val["paymentConfig"].clone()).map_err(|e| e.to_string())
}

// --- AMC Feature Analytics API (/v1/analytics/*) ---

pub async fn analytics_access(client: Client, token: String) -> Result<AnalyticsAccess> {
    if token.trim().is_empty() {
        return Err("Đăng nhập AMC Cloud để xem Thống kê tính năng.".into());
    }
    let val = api(client, "/v1/analytics/access", &token, None).await?;
    serde_json::from_value(val).map_err(|e| e.to_string())
}

pub async fn analytics_features(
    client: Client,
    token: String,
    days: u32,
    team_id: Option<String>,
    platform: Option<String>,
) -> Result<AnalyticsFeaturesReport> {
    if token.trim().is_empty() {
        return Err("Đăng nhập AMC Cloud để xem Thống kê tính năng.".into());
    }
    let mut path = format!("/v1/analytics/features?days={days}");
    if let Some(t) = team_id.filter(|s| !s.trim().is_empty()) {
        path.push_str(&format!("&team={}", t.trim()));
    }
    if let Some(p) = platform.filter(|s| !s.trim().is_empty()) {
        path.push_str(&format!("&platform={}", p.trim()));
    }
    let val = api(client, &path, &token, None).await?;
    serde_json::from_value(val).map_err(|e| e.to_string())
}

// --- Telegram Release Notifications & AMC Remote Relay (`amc-relay`) ---

pub const DEFAULT_RELAY_URL: &str = "https://amc-relay.huynhphuocdat2.workers.dev";

pub async fn telegram_send_message(
    client: Client,
    bot_token: String,
    chat_id: String,
    text: String,
) -> Result<String> {
    if bot_token.trim().is_empty() || chat_id.trim().is_empty() {
        return Err("Nhập Bot Token và Chat ID trước khi gửi Telegram.".into());
    }
    if text.trim().is_empty() {
        return Err("Nội dung tin nhắn Telegram đang trống.".into());
    }
    let url = format!(
        "https://api.telegram.org/bot{}/sendMessage",
        bot_token.trim()
    );
    let res = client
        .post(&url)
        .json(&json!({
            "chat_id": chat_id.trim(),
            "text": text.trim(),
            "disable_web_page_preview": true
        }))
        .send()
        .await
        .map_err(|e| format!("Telegram lỗi kết nối · {}", e.without_url()))?;
    let status = res.status();
    let bytes = limited(res, 128 * 1024).await?;
    if !status.is_success() {
        let desc = serde_json::from_slice::<Value>(&bytes)
            .ok()
            .and_then(|v| v["description"].as_str().map(str::to_string))
            .unwrap_or_else(|| status.to_string());
        return Err(format!("Telegram trả về lỗi · {status} · {desc}"));
    }
    Ok("Đã gửi tin nhắn Telegram thành công!".into())
}

#[derive(Debug, Clone, Default)]
pub struct RelayDevice {
    pub id: String,
    pub display_name: String,
    pub platform: String,
    pub linked_at: String,
    pub scopes: Vec<String>,
}

#[derive(Debug, Clone, Default)]
pub struct RelayPairing {
    pub pairing_id: String,
    pub pairing_code: String,
    pub pairing_url: String,
    pub expires_at: String,
}

#[derive(Debug, Clone, Default)]
pub struct RelayCommand {
    pub id: String,
    pub command_type: String,
    pub status: String,
    pub action: String,
    pub lane: String,
}

fn relay_url(base: &str, path: &str) -> Result<Url> {
    let raw = if base.trim().is_empty() {
        DEFAULT_RELAY_URL
    } else {
        base.trim()
    };
    let u = Url::parse(raw).map_err(|e| format!("URL Relay không hợp lệ · {e}"))?;
    if u.scheme() != "https"
        && !(u.scheme() == "http" && matches!(u.host_str(), Some("127.0.0.1" | "localhost")))
    {
        return Err("AMC Relay cần HTTPS (hoặc localhost).".into());
    }
    u.join(path).map_err(|e| e.to_string())
}

async fn relay_req(
    client: &Client,
    method: Method,
    base: &str,
    path: &str,
    token: &str,
    body: Option<Value>,
) -> Result<Value> {
    let url = relay_url(base, path)?;
    let mut req = client
        .request(method, url)
        .header("Accept", "application/json");
    if !token.trim().is_empty() {
        req = req.bearer_auth(token.trim());
    }
    if let Some(b) = body {
        req = req.json(&b);
    }
    let res = req
        .send()
        .await
        .map_err(|e| format!("AMC Relay lỗi mạng · {}", e.without_url()))?;
    let status = res.status();
    let bytes = limited(res, 512 * 1024).await?;
    if !status.is_success() {
        let msg = serde_json::from_slice::<Value>(&bytes)
            .ok()
            .and_then(|v| v["error"].as_str().map(str::to_string))
            .unwrap_or_else(|| status.to_string());
        return Err(format!("AMC Relay · {status} · {msg}"));
    }
    if bytes.is_empty() {
        return Ok(json!({}));
    }
    serde_json::from_slice(&bytes).map_err(|e| e.to_string())
}

pub async fn relay_heartbeat(
    client: Client,
    base: String,
    token: String,
    desktop_id: String,
    display_name: String,
    remote_enabled: bool,
    project_name: String,
) -> Result<String> {
    let res = relay_req(
        &client,
        Method::POST,
        &base,
        "/api/desktop/heartbeat",
        &token,
        Some(json!({
            "desktopId": desktop_id,
            "displayName": display_name,
            "remoteControlEnabled": remote_enabled,
            "state": {
                "runtime": "amc-rust",
                "os": std::env::consts::OS,
                "activeProject": project_name
            }
        })),
    )
    .await?;
    let last_seen = res["desktop"]["lastSeenAt"]
        .as_str()
        .unwrap_or("OK")
        .to_string();
    Ok(format!("Heartbeat thành công · {last_seen}"))
}

pub async fn relay_create_pairing(
    client: Client,
    base: String,
    token: String,
    desktop_id: String,
    scopes: Vec<String>,
) -> Result<RelayPairing> {
    let res = relay_req(
        &client,
        Method::POST,
        &base,
        "/api/pairings",
        &token,
        Some(json!({
            "source": "desktop-rust",
            "app": "app_release_center",
            "desktopId": desktop_id,
            "scopes": scopes
        })),
    )
    .await?;
    Ok(RelayPairing {
        pairing_id: res["pairingId"].as_str().unwrap_or_default().to_string(),
        pairing_code: res["pairingCode"].as_str().unwrap_or_default().to_string(),
        pairing_url: res["pairingUrl"].as_str().unwrap_or_default().to_string(),
        expires_at: res["expiresAt"].as_str().unwrap_or_default().to_string(),
    })
}

pub async fn relay_list_devices(
    client: Client,
    base: String,
    token: String,
) -> Result<Vec<RelayDevice>> {
    let res = relay_req(&client, Method::GET, &base, "/api/devices", &token, None).await?;
    let arr = res["devices"].as_array().cloned().unwrap_or_default();
    Ok(arr
        .into_iter()
        .map(|d| RelayDevice {
            id: d["id"].as_str().unwrap_or_default().to_string(),
            display_name: d["displayName"].as_str().unwrap_or("Phone").to_string(),
            platform: d["platform"].as_str().unwrap_or_default().to_string(),
            linked_at: d["linkedAt"].as_str().unwrap_or_default().to_string(),
            scopes: d["scopes"]
                .as_array()
                .map(|a| {
                    a.iter()
                        .filter_map(|x| x.as_str().map(str::to_string))
                        .collect()
                })
                .unwrap_or_default(),
        })
        .collect())
}

pub async fn relay_delete_device(
    client: Client,
    base: String,
    token: String,
    device_id: String,
) -> Result<()> {
    let _ = relay_req(
        &client,
        Method::DELETE,
        &base,
        &format!("/api/devices/{device_id}"),
        &token,
        None,
    )
    .await?;
    Ok(())
}

pub async fn relay_test_push(client: Client, base: String, token: String) -> Result<String> {
    let res = relay_req(
        &client,
        Method::POST,
        &base,
        "/api/test-notifications",
        &token,
        Some(json!({})),
    )
    .await?;
    let sent = res["sent"].as_u64().unwrap_or(0);
    Ok(format!(
        "Đã gửi thông báo thử tới {sent} thiết bị liên kết."
    ))
}

pub async fn relay_poll_commands(
    client: Client,
    base: String,
    token: String,
    desktop_id: String,
) -> Result<Vec<RelayCommand>> {
    let p_ctrl = format!("/api/desktop/control-commands?desktopId={desktop_id}&waitMs=0");
    let p_rel = format!("/api/desktop/commands?desktopId={desktop_id}&waitMs=0");
    let (ctrl, rel) = tokio::try_join!(
        relay_req(&client, Method::GET, &base, &p_ctrl, &token, None),
        relay_req(&client, Method::GET, &base, &p_rel, &token, None),
    )?;
    let mut out = Vec::new();
    for (lane, val) in [("control", ctrl), ("release", rel)] {
        if let Some(arr) = val["commands"].as_array() {
            for c in arr {
                out.push(RelayCommand {
                    id: c["id"].as_str().unwrap_or_default().to_string(),
                    command_type: c["type"].as_str().unwrap_or_default().to_string(),
                    status: c["status"].as_str().unwrap_or("queued").to_string(),
                    action: c["action"]
                        .as_str()
                        .or_else(|| c["command"].as_str())
                        .unwrap_or_default()
                        .to_string(),
                    lane: lane.to_string(),
                });
            }
        }
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn query_keeps_existing_fields() {
        let mut req = Request::empty();
        req.fields
            .insert(Field::Url, "https://example.org/?foo=x".into());
        req.fields.insert(Field::ParamKey, "hello".into());
        req.fields.insert(Field::ParamValue, "a & b".into());
        assert_eq!(req.url().unwrap().query(), Some("foo=x&hello=a+%26+b"));
    }

    #[test]
    fn extracts_gemini_variants_and_parses_pr() {
        let v1 = json!({ "output_text": "Xin chào" });
        assert_eq!(extract_gemini_text(&v1).as_deref(), Some("Xin chào"));
        let v2 = json!({ "steps": [{ "type": "model_output", "content": [{ "type": "text", "text": "Bước 2" }] }] });
        assert_eq!(extract_gemini_text(&v2).as_deref(), Some("Bước 2"));
        let v3 = json!({ "candidates": [{ "content": { "parts": [{ "text": "Ứng viên" }] } }] });
        assert_eq!(extract_gemini_text(&v3).as_deref(), Some("Ứng viên"));

        let pr_json = json!({
            "number": 42,
            "html_url": "https://github.com/org/repo/pull/42",
            "title": "feat: add rust pr",
            "draft": true,
            "head": { "ref": "feat/rust" },
            "base": { "ref": "main" },
            "user": { "login": "tommy" }
        });
        let pr = parse_pr_json(&pr_json, false).unwrap();
        assert_eq!(pr.number, 42);
        assert!(pr.draft);
        assert_eq!(pr.head, "feat/rust");
        assert_eq!(pr.base, "main");
    }

    #[tokio::test]
    async fn release_notes_falls_back_cleanly_without_keys() {
        let res = generate_release_notes(
            client(),
            String::new(),
            String::new(),
            "AMC".into(),
            "1.2.0+12".into(),
            "HEAD~5..HEAD".into(),
            String::new(),
            "- [abc 2026-12-26] feat: thêm biểu đồ giá vàng".into(),
            vec!["feat: thêm biểu đồ giá vàng".into()],
        )
        .await
        .unwrap();
        assert!(res.text.contains("AMC"));
        assert!(res.text.contains("thêm biểu đồ giá vàng"));
        assert!(res.source.contains("fallback"));
    }

    #[tokio::test]
    async fn get_uses_local_fixture_and_interpolates_env() {
        use std::io::{Read, Write};
        let socket = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = socket.local_addr().unwrap();
        let task = std::thread::spawn(move || {
            let (mut stream, _) = socket.accept().unwrap();
            let mut buf = [0; 4096];
            let n = stream.read(&mut buf).unwrap();
            let req = String::from_utf8_lossy(&buf[..n]);
            assert!(req.starts_with("GET /items?k=v "));
            assert!(
                req.to_lowercase()
                    .contains("authorization: bearer secret-42")
            );
            stream
                .write_all(b"HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 11\r\nConnection: close\r\n\r\n{\"ok\":true}")
                .unwrap();
        });
        let mut vars = HashMap::new();
        vars.insert("host".into(), addr.to_string());
        vars.insert("tok".into(), "secret-42".into());
        let mut api_req = ApiToolRequest {
            id: "1".into(),
            method: "GET".into(),
            url: "http://{{host}}/items".into(),
            ..Default::default()
        };
        api_req.authorization.auth_type = "bearer".into();
        api_req.authorization.token = "{{tok}}".into();
        let out = execute_api_tool_request(api_req, vars, "k".into(), "v".into())
            .await
            .unwrap();
        assert_eq!(out.status_code, 200);
        assert!(out.formatted.contains("\"ok\": true"));
        task.join().unwrap();
    }
}
