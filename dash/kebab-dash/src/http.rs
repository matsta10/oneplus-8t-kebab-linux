//! Minimal HTTP/1.1 GET for the three llama-server JSON/text endpoints.
//! Plain `std::net` only: loopback, no TLS, no redirects. Handles
//! Content-Length, chunked bodies and connection-close.

use std::io::{Read, Write};
use std::net::{TcpStream, ToSocketAddrs};
use std::time::Duration;

pub fn get(url: &str) -> Option<String> {
    let rest = url.strip_prefix("http://")?;
    let (authority, base_path) = match rest.find('/') {
        Some(i) => (&rest[..i], &rest[i..]),
        None => (rest, "/"),
    };
    let (host, port) = match authority.rsplit_once(':') {
        Some((h, p)) => (h, p.parse::<u16>().ok()?),
        None => (authority, 80),
    };
    let sock = (host, port).to_socket_addrs().ok()?.next()?;
    let timeout = Duration::from_millis(700);
    let mut stream = TcpStream::connect_timeout(&sock, Duration::from_millis(400)).ok()?;
    stream.set_read_timeout(Some(timeout)).ok()?;
    stream.set_write_timeout(Some(timeout)).ok()?;

    let req = format!(
        "GET {base_path} HTTP/1.1\r\nHost: {authority}\r\nAccept: */*\r\nConnection: close\r\n\r\n"
    );
    stream.write_all(req.as_bytes()).ok()?;

    let mut buf = Vec::with_capacity(8192);
    let mut tmp = [0u8; 8192];
    loop {
        match stream.read(&mut tmp) {
            Ok(0) => break,
            Ok(n) => {
                buf.extend_from_slice(&tmp[..n]);
                if complete(&buf) {
                    break;
                }
            }
            Err(_) => break,
        }
    }
    parse(&buf)
}

/// True once the headers and the declared body are fully buffered.
fn complete(buf: &[u8]) -> bool {
    let Some(sep) = find(buf, b"\r\n\r\n") else {
        return false;
    };
    let Ok(head) = std::str::from_utf8(&buf[..sep]) else {
        return false;
    };
    let mut chunked = false;
    let mut len = None;
    for line in head.split("\r\n").skip(1) {
        if let Some((k, v)) = line.split_once(':') {
            let k = k.trim().to_ascii_lowercase();
            if k == "content-length" {
                len = v.trim().parse::<usize>().ok();
            } else if k == "transfer-encoding" && v.to_ascii_lowercase().contains("chunked") {
                chunked = true;
            }
        }
    }
    let body = &buf[sep + 4..];
    if let Some(n) = len {
        body.len() >= n
    } else if chunked {
        body.ends_with(b"\r\n0\r\n\r\n") || body.ends_with(b"0\r\n\r\n")
    } else {
        false
    }
}

fn parse(buf: &[u8]) -> Option<String> {
    let sep = find(buf, b"\r\n\r\n")?;
    let head = std::str::from_utf8(&buf[..sep]).ok()?;
    let mut lines = head.split("\r\n");
    let code = lines.next()?.split_whitespace().nth(1)?.parse::<u16>().ok()?;
    if code != 200 {
        return None;
    }
    let mut chunked = false;
    let mut len = None;
    for line in lines {
        let (k, v) = line.split_once(':')?;
        let k = k.trim().to_ascii_lowercase();
        if k == "content-length" {
            len = v.trim().parse::<usize>().ok();
        } else if k == "transfer-encoding" && v.to_ascii_lowercase().contains("chunked") {
            chunked = true;
        }
    }
    let body = &buf[sep + 4..];
    let bytes = if chunked {
        dechunk(body)?
    } else if let Some(n) = len {
        body[..n.min(body.len())].to_vec()
    } else {
        body.to_vec()
    };
    String::from_utf8(bytes).ok()
}

fn dechunk(mut b: &[u8]) -> Option<Vec<u8>> {
    let mut out = Vec::new();
    loop {
        let pos = find(b, b"\r\n")?;
        let size = usize::from_str_radix(
            std::str::from_utf8(&b[..pos])
                .ok()?
                .split(';')
                .next()?
                .trim(),
            16,
        )
        .ok()?;
        b = &b[pos + 2..];
        if size == 0 {
            break;
        }
        if b.len() < size {
            return None;
        }
        out.extend_from_slice(&b[..size]);
        b = &b[size..];
        if b.starts_with(b"\r\n") {
            b = &b[2..];
        }
    }
    Some(out)
}

fn find(hay: &[u8], needle: &[u8]) -> Option<usize> {
    if needle.is_empty() || hay.len() < needle.len() {
        return None;
    }
    hay.windows(needle.len()).position(|w| w == needle)
}
