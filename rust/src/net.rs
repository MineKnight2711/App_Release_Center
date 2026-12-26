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

use crate::Field;
use std::collections::HashMap;
#[derive(Clone, PartialEq, Eq)]
pub struct Request {
    pub fields: HashMap<Field, String>,
    pub method: &'static str,
}
impl Request {
    pub const FIELDS: [Field; 7] = [
        Field::RequestName,
        Field::Url,
        Field::Headers,
        Field::Request,
        Field::ParamKey,
        Field::ParamValue,
        Field::Bearer,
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
    #[tokio::test]
    async fn get_uses_local_fixture() {
        use std::io::{Read, Write};
        let socket = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let url = format!("http://{}/fixture", socket.local_addr().unwrap());
        let task = std::thread::spawn(move || {
            let (mut stream, _) = socket.accept().unwrap();
            let mut buf = [0; 4096];
            let n = stream.read(&mut buf).unwrap();
            assert!(String::from_utf8_lossy(&buf[..n]).starts_with("GET /fixture "));
            stream
                .write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok")
                .unwrap();
        });
        let reply = send("GET", url, String::new(), String::new())
            .await
            .unwrap();
        assert!(reply.starts_with("200 OK") && reply.ends_with("ok"));
        task.join().unwrap();
    }
}
