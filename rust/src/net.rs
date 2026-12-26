use crate::Result;
use amc_core::market::{self, Product, Report};
use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};
use reqwest::{Client, Method, Url};
use ring::{digest, pbkdf2};
use serde_json::{Value, json};
use std::{num::NonZeroU32, time::Duration};

const DEFAULT: &str = "https://amc-api.huynhphuocdat2.workers.dev";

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
        .timeout(Duration::from_secs(25))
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
async fn api(client: Client, path: &str, token: &str, body: Option<Value>) -> Result<Value> {
    let url = backend()?.join(path).map_err(|e| e.to_string())?;
    let mut req = if let Some(body) = body {
        client.post(url).json(&body)
    } else {
        client.get(url)
    };
    if !token.is_empty() {
        req = req.bearer_auth(token)
    }
    let res = req.send().await.map_err(|e| e.without_url().to_string())?;
    let status = res.status();
    let data = limited(res, 4 * 1024 * 1024).await?;
    if !status.is_success() {
        return Err(format!("AMC API · {status}"));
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
) -> Result<(String, String)> {
    let key_email = email.clone();
    let key = tokio::task::spawn_blocking(move || password_key(&key_email, &password))
        .await
        .map_err(|e| e.to_string())?;
    let mut data = json!({"email":email.trim(),"passwordKey":key});
    let path = if let Some(name) = register {
        data["displayName"] = json!(name);
        "/v1/auth/register"
    } else {
        "/v1/auth/login"
    };
    let result = api(client, path, "", Some(data)).await?;
    let token = result["token"]
        .as_str()
        .filter(|s| !s.is_empty())
        .ok_or("Thiếu phiên đăng nhập")?;
    Ok((
        token.to_string(),
        result["user"]["email"]
            .as_str()
            .unwrap_or(&email)
            .to_owned(),
    ))
}

pub async fn logout(client: Client, token: String) -> Result<()> {
    api(client, "/v1/auth/logout", &token, Some(json!({})))
        .await
        .map(|_| ())
}

pub async fn market(client: Client, token: String, product: Product) -> Result<Report> {
    market::parse(product, &api(client, &product.path(), &token, None).await?)
}

pub async fn account(client: Client, token: String, path: &'static str) -> Result<String> {
    serde_json::to_string_pretty(&api(client, path, &token, None).await?).map_err(|e| e.to_string())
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
