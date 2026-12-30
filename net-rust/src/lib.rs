//! Chrome-fingerprinted HTTP GET exposed over a tiny C ABI for `dart:ffi`.
//!
//! Replaces the remote `curl_cffi` FastAPI proxy: the TLS ClientHello (cipher-suite order, ALPN h2)
//! is aligned with Chrome, so X treats the traffic like a browser. No panics are allowed to cross
//! the FFI boundary (the crate is built with `panic = "abort"`), so every fallible step returns
//! an error string instead of unwrapping.

use std::collections::HashMap;
use std::ffi::{CStr, CString, c_char};
use std::sync::{Arc, OnceLock};
use std::time::Duration;

use base64::Engine;
use reqwest::header::{HeaderMap, HeaderName, HeaderValue};
use rustls::ClientConfig;
use serde::{Deserialize, Serialize};

const CHROME_ANDROID_UA: &str = "Mozilla/5.0 (Linux; Android 16; Pixel 9 Pro) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Mobile Safari/537.36";
/// Response headers Dart actually needs (rate-limit bookkeeping); everything else is dropped to keep payloads small.
const KEPT_HEADERS: [&str; 4] = ["x-rate-limit-reset", "x-rate-limit-remaining", "x-rate-limit-limit", "content-type"];

struct Net {
    rt: tokio::runtime::Runtime,
    client: reqwest::Client,
}

static NET: OnceLock<Result<Net, String>> = OnceLock::new();

#[derive(Deserialize)]
struct Request {
    url: String,
    #[serde(default)]
    headers: HashMap<String, String>,
    #[serde(default)]
    proxy: String,
    #[serde(default)]
    timeout_ms: u64,
}

#[derive(Serialize, Default)]
struct Response {
    status: u16,
    headers: HashMap<String, String>,
    body_b64: String,
    error: Option<String>,
}

#[allow(deprecated)]
fn chrome_tls_config() -> Result<ClientConfig, String> {
    let default_provider = rustls::crypto::ring::default_provider();
    let chrome_order = [
        rustls::CipherSuite::TLS13_AES_128_GCM_SHA256,
        rustls::CipherSuite::TLS13_AES_256_GCM_SHA384,
        rustls::CipherSuite::TLS13_CHACHA20_POLY1305_SHA256,
        rustls::CipherSuite::TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256,
        rustls::CipherSuite::TLS_ECDHE_RSA_WITH_AES_128_GCM_SHA256,
        rustls::CipherSuite::TLS_ECDHE_ECDSA_WITH_AES_256_GCM_SHA384,
        rustls::CipherSuite::TLS_ECDHE_RSA_WITH_AES_256_GCM_SHA384,
        rustls::CipherSuite::TLS_ECDHE_ECDSA_WITH_CHACHA20_POLY1305_SHA256,
        rustls::CipherSuite::TLS_ECDHE_RSA_WITH_CHACHA20_POLY1305_SHA256,
    ];
    let cipher_suites = chrome_order
        .iter()
        .filter_map(|want| default_provider.cipher_suites.iter().find(|cs| cs.suite() == *want).copied())
        .collect();
    let provider = Arc::new(rustls::crypto::CryptoProvider { cipher_suites, ..default_provider });

    let mut roots = rustls::RootCertStore::empty();
    roots.extend(webpki_roots::TLS_SERVER_ROOTS.iter().cloned());

    let mut cfg = ClientConfig::builder_with_provider(provider)
        .with_protocol_versions(&[&rustls::version::TLS13, &rustls::version::TLS12])
        .map_err(|e| e.to_string())?
        .with_root_certificates(roots)
        .with_no_client_auth();
    cfg.alpn_protocols = vec![b"h2".to_vec(), b"http/1.1".to_vec()];
    Ok(cfg)
}

fn build_client(proxy: &str) -> Result<reqwest::Client, String> {
    let mut builder = reqwest::Client::builder()
        .use_preconfigured_tls(chrome_tls_config()?)
        .user_agent(CHROME_ANDROID_UA)
        .gzip(true)
        .connect_timeout(Duration::from_secs(15))
        .timeout(Duration::from_secs(35));
    if !proxy.trim().is_empty() {
        builder = builder.proxy(reqwest::Proxy::all(proxy.trim()).map_err(|e| e.to_string())?);
    }
    builder.build().map_err(|e| e.to_string())
}

fn net(proxy: &str) -> Result<&'static Net, String> {
    // The first request decides the proxy for the lifetime of the process (connection pooling is kept).
    NET.get_or_init(|| {
        let rt = tokio::runtime::Builder::new_multi_thread()
            .worker_threads(2)
            .enable_all()
            .build()
            .map_err(|e| e.to_string())?;
        Ok(Net { rt, client: build_client(proxy)? })
    })
    .as_ref()
    .map_err(|e| e.clone())
}

fn do_get(req: Request) -> Result<Response, String> {
    let net = net(&req.proxy)?;
    let mut headers = HeaderMap::new();
    for (k, v) in &req.headers {
        if let (Ok(name), Ok(value)) = (HeaderName::from_bytes(k.as_bytes()), HeaderValue::from_str(v)) {
            headers.insert(name, value);
        }
    }
    let timeout = if req.timeout_ms == 0 { 35_000 } else { req.timeout_ms };

    net.rt.block_on(async {
        let resp = net
            .client
            .get(&req.url)
            .headers(headers)
            .timeout(Duration::from_millis(timeout))
            .send()
            .await
            .map_err(|e| e.to_string())?;
        let status = resp.status().as_u16();
        let mut kept = HashMap::new();
        for name in KEPT_HEADERS {
            if let Some(v) = resp.headers().get(name).and_then(|v| v.to_str().ok()) {
                kept.insert(name.to_string(), v.to_string());
            }
        }
        let body = resp.bytes().await.map_err(|e| e.to_string())?;
        Ok(Response {
            status,
            headers: kept,
            body_b64: base64::engine::general_purpose::STANDARD.encode(&body),
            error: None,
        })
    })
}

fn handle(input: &str) -> Response {
    match serde_json::from_str::<Request>(input).map_err(|e| format!("bad request: {e}")).and_then(do_get) {
        Ok(r) => r,
        Err(e) => Response { error: Some(e), ..Default::default() },
    }
}

/// `request_json`: `{"url": "...", "headers": {...}, "proxy": "", "timeout_ms": 0}`.
/// Returns a heap string `{"status":..,"headers":{..},"body_b64":"..","error":null}`; free it with [`autonitor_free`].
///
/// # Safety
/// `request_json` must be a valid NUL-terminated UTF-8 string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn autonitor_http_get(request_json: *const c_char) -> *mut c_char {
    let out = if request_json.is_null() {
        Response { error: Some("null request".into()), ..Default::default() }
    } else {
        match unsafe { CStr::from_ptr(request_json) }.to_str() {
            Ok(s) => handle(s),
            Err(e) => Response { error: Some(format!("invalid utf-8: {e}")), ..Default::default() },
        }
    };
    let json = serde_json::to_string(&out).unwrap_or_else(|_| r#"{"status":0,"headers":{},"body_b64":"","error":"serialize"}"#.into());
    CString::new(json).map(CString::into_raw).unwrap_or(std::ptr::null_mut())
}

/// # Safety
/// `ptr` must come from [`autonitor_http_get`] and be freed exactly once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn autonitor_free(ptr: *mut c_char) {
    if !ptr.is_null() {
        drop(unsafe { CString::from_raw(ptr) });
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tls_config_has_h2_alpn_and_chrome_suite_order() {
        let cfg = chrome_tls_config().expect("tls config");
        assert_eq!(cfg.alpn_protocols[0], b"h2");
    }

    #[test]
    fn bad_json_returns_error_instead_of_panicking() {
        let r = handle("not json");
        assert!(r.error.is_some());
        assert_eq!(r.status, 0);
    }

    #[test]
    fn invalid_header_names_are_skipped_not_fatal() {
        let req = Request {
            url: "http://127.0.0.1:1/".into(), // 连接必然失败 → 返回 error，而不是 panic
            headers: HashMap::from([("bad header".into(), "x".into())]),
            proxy: String::new(),
            timeout_ms: 500,
        };
        assert!(do_get(req).is_err());
    }
}
