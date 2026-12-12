//! Client for gvproxy's forwarder HTTP API over its AF_UNIX `-listen` socket
//! (`/services/forwarder/{all,expose,unexpose}`).

use std::io::{Read, Write};
use std::net::{SocketAddr, SocketAddrV4};
use std::path::{Path, PathBuf};
use std::time::Duration;

use serde::{Deserialize, Serialize};

use crate::{Error, Result, GUEST_IP};

#[cfg(unix)]
type Stream = std::os::unix::net::UnixStream;
#[cfg(windows)]
type Stream = uds_windows::UnixStream;

const API_TIMEOUT: Duration = Duration::from_secs(10);
/// Upper bound on a response we accept (the forward list is tiny).
const MAX_RESPONSE: u64 = 1 << 20;

/// Transport of a published port.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Protocol {
    Tcp,
    Udp,
}

/// One active port forward as gvproxy reports it.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Forward {
    pub local: String,
    pub remote: String,
    pub protocol: String,
}

#[derive(Serialize)]
struct ExposeRequest<'a> {
    local: &'a str,
    remote: &'a str,
    protocol: Protocol,
}

#[derive(Serialize)]
struct UnexposeRequest<'a> {
    local: &'a str,
    protocol: Protocol,
}

/// Client for one gvproxy API socket.
#[derive(Debug, Clone)]
pub struct ApiClient {
    socket: PathBuf,
}

impl ApiClient {
    pub fn new(socket: impl Into<PathBuf>) -> Self {
        Self {
            socket: socket.into(),
        }
    }

    pub fn socket(&self) -> &Path {
        &self.socket
    }

    /// Publish `guest_port` of the guest on `host` (must be 127.0.0.1).
    pub fn expose(&self, host: SocketAddr, guest_port: u16, protocol: Protocol) -> Result<()> {
        let local = loopback(host)?.to_string();
        let remote = SocketAddrV4::new(GUEST_IP, guest_port).to_string();
        let body = serde_json::to_vec(&ExposeRequest {
            local: &local,
            remote: &remote,
            protocol,
        })
        .map_err(|e| Error::Invalid(e.to_string()))?;
        self.call("expose", "POST", "/services/forwarder/expose", &body)
            .map(drop)
    }

    /// Remove the forward listening on `host`.
    pub fn unexpose(&self, host: SocketAddr, protocol: Protocol) -> Result<()> {
        let local = loopback(host)?.to_string();
        let body = serde_json::to_vec(&UnexposeRequest {
            local: &local,
            protocol,
        })
        .map_err(|e| Error::Invalid(e.to_string()))?;
        self.call("unexpose", "POST", "/services/forwarder/unexpose", &body)
            .map(drop)
    }

    /// Active forwards.
    pub fn forwards(&self) -> Result<Vec<Forward>> {
        let body = self.call("list", "GET", "/services/forwarder/all", &[])?;
        serde_json::from_slice(&body).map_err(|e| Error::BadResponse(e.to_string()))
    }

    fn call(&self, op: &'static str, method: &str, path: &str, body: &[u8]) -> Result<Vec<u8>> {
        let mut s = Stream::connect(&self.socket)?;
        s.set_read_timeout(Some(API_TIMEOUT))?;
        s.set_write_timeout(Some(API_TIMEOUT))?;
        s.write_all(&request(method, path, body))?;
        let mut raw = Vec::new();
        s.take(MAX_RESPONSE).read_to_end(&mut raw)?;
        let (status, body) = parse_response(&raw)?;
        if status != 200 {
            return Err(Error::Api {
                op,
                status,
                body: String::from_utf8_lossy(&body).trim().to_string(),
            });
        }
        Ok(body)
    }
}

/// Only 127.0.0.1 may be published (no LAN exposure, no firewall prompt).
fn loopback(host: SocketAddr) -> Result<SocketAddr> {
    match host {
        SocketAddr::V4(v4) if v4.ip().is_loopback() && host.port() != 0 => Ok(host),
        SocketAddr::V4(v4) if v4.ip().is_loopback() => {
            Err(Error::Invalid("host port 0: pick a port first".into()))
        }
        _ => Err(Error::NotLoopback(host)),
    }
}

/// An HTTP/1.0 request (the server closes the connection after replying).
fn request(method: &str, path: &str, body: &[u8]) -> Vec<u8> {
    let mut r = format!("{method} {path} HTTP/1.0\r\nHost: gvproxy\r\n");
    if !body.is_empty() {
        r.push_str("Content-Type: application/json\r\n");
    }
    r.push_str(&format!("Content-Length: {}\r\n\r\n", body.len()));
    let mut out = r.into_bytes();
    out.extend_from_slice(body);
    out
}

/// Status code and body of a raw HTTP/1.x response.
fn parse_response(raw: &[u8]) -> Result<(u16, Vec<u8>)> {
    let split = raw
        .windows(4)
        .position(|w| w == b"\r\n\r\n")
        .ok_or_else(|| Error::BadResponse(format!("no header end in {} bytes", raw.len())))?;
    let head = std::str::from_utf8(&raw[..split])
        .map_err(|_| Error::BadResponse("non-UTF-8 header".into()))?;
    let status_line = head.lines().next().unwrap_or("");
    let mut parts = status_line.split_whitespace();
    let version = parts.next().unwrap_or("");
    let status = parts
        .next()
        .and_then(|s| s.parse::<u16>().ok())
        .filter(|_| version.starts_with("HTTP/1."))
        .ok_or_else(|| Error::BadResponse(format!("bad status line {status_line:?}")))?;
    Ok((status, raw[split + 4..].to_vec()))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn request_has_length_and_json_type() {
        let r = String::from_utf8(request("POST", "/x", b"{}")).unwrap();
        assert!(r.starts_with("POST /x HTTP/1.0\r\n"));
        assert!(r.contains("Content-Type: application/json\r\n"));
        assert!(r.ends_with("Content-Length: 2\r\n\r\n{}"));
        let g = String::from_utf8(request("GET", "/y", b"")).unwrap();
        assert!(!g.contains("Content-Type"));
        assert!(g.ends_with("Content-Length: 0\r\n\r\n"));
    }

    #[test]
    fn parses_status_and_body() {
        let (s, b) = parse_response(b"HTTP/1.1 200 OK\r\nA: b\r\n\r\n[1]").unwrap();
        assert_eq!((s, b.as_slice()), (200, &b"[1]"[..]));
        let (s, _) = parse_response(b"HTTP/1.0 500 Internal\r\n\r\nboom").unwrap();
        assert_eq!(s, 500);
        assert!(parse_response(b"garbage").is_err());
        assert!(parse_response(b"SPDY 200\r\n\r\n").is_err());
    }

    #[test]
    fn only_loopback_with_a_port_is_accepted() {
        assert!(loopback("127.0.0.1:8080".parse().unwrap()).is_ok());
        assert!(matches!(
            loopback("0.0.0.0:8080".parse().unwrap()),
            Err(Error::NotLoopback(_))
        ));
        assert!(matches!(
            loopback("192.168.1.5:8080".parse().unwrap()),
            Err(Error::NotLoopback(_))
        ));
        assert!(matches!(
            loopback("[::1]:8080".parse().unwrap()),
            Err(Error::NotLoopback(_))
        ));
        assert!(matches!(
            loopback("127.0.0.1:0".parse().unwrap()),
            Err(Error::Invalid(_))
        ));
    }

    #[test]
    fn expose_body_matches_gvproxy_types() {
        let v = serde_json::to_value(ExposeRequest {
            local: "127.0.0.1:1",
            remote: "192.168.127.2:2",
            protocol: Protocol::Tcp,
        })
        .unwrap();
        assert_eq!(
            v,
            serde_json::json!({"local":"127.0.0.1:1","remote":"192.168.127.2:2","protocol":"tcp"})
        );
    }
}
