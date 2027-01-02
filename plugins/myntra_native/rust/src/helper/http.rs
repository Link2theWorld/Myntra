//! One request and its answer, as far as the Helper and this side need HTTP/1.1.

use std::io;

use tokio::io::{AsyncBufRead, AsyncBufReadExt, AsyncRead, AsyncReadExt, BufReader};

use crate::base::{Failure, FailureKind};

/// The Helper refuses a longer one with no explanation that anybody could act on.
pub const MOST_ASKED: usize = 4096;
const MOST_HEAD: usize = 64 << 10;
const MOST_BODY: usize = 16 << 20;
const BUFFER: usize = 16 << 10;
const PROTOCOL: &str = "x-flclash-helper-protocol";

#[derive(Debug, Default, PartialEq, Eq)]
pub struct Answer {
    pub status: u16,
    pub protocol: Option<String>,
    pub body: Vec<u8>,
}

#[derive(Debug, Default, PartialEq, Eq)]
struct Head {
    status: u16,
    protocol: Option<String>,
    length: Option<usize>,
    is_chunked: bool,
}

pub fn request(method: &str, path: &str, json: Option<&str>) -> Result<Vec<u8>, Failure> {
    let refused =
        |what| Err(Failure::new(FailureKind::Invalid, "helper.bad-request").with_detail(what));
    if method.is_empty() || !method.bytes().all(|byte| byte.is_ascii_uppercase()) {
        return refused("the method");
    }
    if !path.starts_with('/') || !path.bytes().all(|byte| byte.is_ascii_graphic()) {
        return refused("the path");
    }
    let mut text = format!("{method} {path} HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n");
    if let Some(json) = json {
        if json.len() > MOST_ASKED {
            return Err(Failure::new(
                FailureKind::Invalid,
                "helper.request-too-large",
            ));
        }
        text += &format!(
            "Content-Type: application/json\r\nContent-Length: {}\r\n",
            json.len()
        );
    }
    text += "\r\n";
    text += json.unwrap_or_default();
    Ok(text.into_bytes())
}

pub async fn answer(from: impl AsyncRead + Unpin, is_head: bool) -> Result<Answer, Failure> {
    let mut from = BufReader::with_capacity(BUFFER, from);
    let head = loop {
        let head = read_head(&mut from).await?;
        // A word in between, and the answer is still to come.
        if !(100..200).contains(&head.status) {
            break head;
        }
    };
    let has_body = !is_head && !matches!(head.status, 204 | 304);
    let body = match (has_body, head.is_chunked, head.length) {
        (false, _, _) => Vec::new(),
        (true, true, _) => read_chunks(&mut from).await?,
        (true, false, Some(length)) => {
            let mut body = Vec::new();
            read_exactly(&mut from, length, &mut body).await?;
            body
        }
        (true, false, None) => read_to_end(&mut from).await?,
    };
    Ok(Answer {
        status: head.status,
        protocol: head.protocol,
        body,
    })
}

async fn read_head(from: &mut (impl AsyncBufRead + Unpin)) -> Result<Head, Failure> {
    let mut left = MOST_HEAD;
    let first = read_line(from, &mut left).await?;
    let mut head = Head {
        status: read_status(&first)?,
        ..Head::default()
    };
    loop {
        let line = read_line(from, &mut left).await?;
        if line.is_empty() {
            return Ok(head);
        }
        let (name, value) = line
            .split_once(':')
            .ok_or_else(|| garbled("a header without a value"))?;
        head.note(name, value.trim())?;
    }
}

impl Head {
    fn note(&mut self, name: &str, value: &str) -> Result<(), Failure> {
        if name.is_empty() || name.contains(char::is_whitespace) {
            return Err(garbled("the name of a header"));
        }
        if name.eq_ignore_ascii_case(PROTOCOL) {
            self.protocol = Some(value.to_owned());
        } else if name.eq_ignore_ascii_case("transfer-encoding") {
            let mut encodings = value.split(',').map(str::trim);
            self.is_chunked |= encodings.any(|one| one.eq_ignore_ascii_case("chunked"));
        } else if name.eq_ignore_ascii_case("content-length") {
            let length = digits(value, 10).ok_or_else(|| garbled("the length"))?;
            if self
                .length
                .replace(length)
                .is_some_and(|other| other != length)
            {
                return Err(garbled("two different lengths"));
            }
        }
        Ok(())
    }
}

fn read_status(line: &str) -> Result<u16, Failure> {
    let mut words = line.splitn(3, ' ');
    let is_known = matches!(words.next(), Some("HTTP/1.1" | "HTTP/1.0"));
    words
        .next()
        .filter(|word| is_known && word.len() == 3)
        .and_then(|word| digits(word, 10))
        .and_then(|status| u16::try_from(status).ok())
        .filter(|status| (100..600).contains(status))
        .ok_or_else(|| garbled("the first line"))
}

/// Without the sign that parsing a number would allow.
fn digits(text: &str, radix: u32) -> Option<usize> {
    let is_plain = !text.is_empty() && text.chars().all(|digit| digit.is_digit(radix));
    is_plain.then(|| usize::from_str_radix(text, radix).ok())?
}

async fn read_chunks(from: &mut (impl AsyncBufRead + Unpin)) -> Result<Vec<u8>, Failure> {
    let mut body = Vec::new();
    loop {
        let line = read_line(from, &mut { MOST_HEAD }).await?;
        let size = line.split(';').next().unwrap_or_default().trim();
        let size = digits(size, 16).ok_or_else(|| garbled("the size of a chunk"))?;
        if size == 0 {
            break;
        }
        read_exactly(from, size, &mut body).await?;
        if !read_line(from, &mut 2).await?.is_empty() {
            return Err(garbled("a chunk longer than it said"));
        }
    }
    let mut left = MOST_HEAD;
    while !read_line(from, &mut left).await?.is_empty() {}
    Ok(body)
}

async fn read_exactly(
    from: &mut (impl AsyncRead + Unpin),
    length: usize,
    body: &mut Vec<u8>,
) -> Result<(), Failure> {
    let end = body.len().saturating_add(length);
    if end > MOST_BODY {
        return Err(too_large());
    }
    let mut from = from.take(length as u64);
    while body.len() < end {
        if from.read_buf(body).await.map_err(|error| broken(&error))? == 0 {
            return Err(cut_short());
        }
    }
    Ok(())
}

async fn read_to_end(from: &mut (impl AsyncRead + Unpin)) -> Result<Vec<u8>, Failure> {
    let mut body = Vec::new();
    let mut from = from.take(MOST_BODY as u64 + 1);
    from.read_to_end(&mut body)
        .await
        .map_err(|error| broken(&error))?;
    if body.len() > MOST_BODY {
        return Err(too_large());
    }
    Ok(body)
}

/// Without its end. Each one uses up some of what is `left`.
async fn read_line(
    from: &mut (impl AsyncBufRead + Unpin),
    left: &mut usize,
) -> Result<String, Failure> {
    let mut line = Vec::new();
    let read = from
        .take(*left as u64)
        .read_until(b'\n', &mut line)
        .await
        .map_err(|error| broken(&error))?;
    *left -= read;
    match line.strip_suffix(b"\r\n") {
        Some(text) => str::from_utf8(text)
            .map(str::to_owned)
            .map_err(|_| garbled("a head that is not text")),
        None if *left == 0 || line.ends_with(b"\n") => Err(garbled("a line without its end")),
        None => Err(cut_short()),
    }
}

fn garbled(what: &'static str) -> Failure {
    Failure::new(FailureKind::Invalid, "helper.garbled").with_detail(what)
}

fn too_large() -> Failure {
    Failure::new(FailureKind::Invalid, "helper.answer-too-large")
}

fn cut_short() -> Failure {
    Failure::closed("helper.hung-up")
}

/// A Helper that wants nothing to do with somebody closes the connection.
pub fn broken(error: &io::Error) -> Failure {
    const PIPE_NOT_CONNECTED: i32 = 233;
    let is_hang_up = matches!(
        error.kind(),
        io::ErrorKind::BrokenPipe
            | io::ErrorKind::ConnectionAborted
            | io::ErrorKind::ConnectionReset
            | io::ErrorKind::NotConnected
            | io::ErrorKind::UnexpectedEof
    ) || (cfg!(windows) && error.raw_os_error() == Some(PIPE_NOT_CONNECTED));
    let mut failure = Failure::from_io("helper.broken", error);
    if is_hang_up {
        failure.kind = FailureKind::Closed;
        "helper.hung-up".clone_into(&mut failure.code);
    }
    failure
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::pin::Pin;
    use std::task::{Context, Poll};
    use std::time::Instant;
    use tokio::io::ReadBuf;

    /// A line that carries one byte at a time.
    struct Drops<'a>(&'a [u8]);

    impl AsyncRead for Drops<'_> {
        fn poll_read(
            mut self: Pin<&mut Self>,
            _context: &mut Context<'_>,
            into: &mut ReadBuf<'_>,
        ) -> Poll<io::Result<()>> {
            if let Some((first, rest)) = self.0.split_first() {
                into.put_slice(&[*first]);
                self.0 = rest;
            }
            Poll::Ready(Ok(()))
        }
    }

    /// However it comes, the outcome has to be the same.
    async fn read(raw: impl AsRef<[u8]>) -> Result<Answer, String> {
        let raw = raw.as_ref();
        let whole = answer(raw, false).await;
        assert_eq!(answer(Drops(raw), false).await, whole);
        whole.map_err(|failure| failure.code)
    }

    fn body(text: &str) -> Result<Answer, String> {
        Ok(Answer {
            status: 200,
            protocol: None,
            body: text.as_bytes().to_vec(),
        })
    }

    #[test]
    fn a_request_says_all_the_helper_asks_for() {
        assert_eq!(
            request("GET", "/ping?coreSha256=00", None).unwrap(),
            b"GET /ping?coreSha256=00 HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n"
        );
        let start = request("POST", "/start", Some(r#"{"a":"文"}"#)).unwrap();
        assert_eq!(
            String::from_utf8(start).unwrap(),
            "POST /start HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\
             Content-Type: application/json\r\nContent-Length: 11\r\n\r\n{\"a\":\"文\"}"
        );
    }

    #[test]
    fn a_request_cannot_be_made_to_say_more() {
        for (method, path) in [
            ("", "/ping"),
            ("GET\r\nEvil:", "/ping"),
            ("GET /", "/ping"),
            ("get", "/ping"),
            ("GET", ""),
            ("GET", "ping"),
            ("GET", "/ping\r\nEvil: 1"),
            ("GET", "/ping HTTP/1.1"),
            ("GET", "/文"),
        ] {
            let refused = request(method, path, None).unwrap_err();
            assert_eq!(refused.code, "helper.bad-request", "{method:?} {path:?}");
        }
        assert!(request("POST", "/a", Some(&"x".repeat(MOST_ASKED))).is_ok());
        let long = request("POST", "/a", Some(&"x".repeat(MOST_ASKED + 1)));
        assert_eq!(long.unwrap_err().code, "helper.request-too-large");
    }

    #[tokio::test]
    async fn an_answer_ends_where_it_says() {
        let by_length = "HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nhello";
        assert_eq!(read(by_length).await, body("hello"));
        let and_more = "HTTP/1.1 200 OK\r\ncontent-length:5\r\n\r\nhello again";
        assert_eq!(read(and_more).await, body("hello"));
        let to_the_end = "HTTP/1.0 200\r\nX: y\r\n\r\nall of it";
        assert_eq!(read(to_the_end).await, body("all of it"));
        let nothing = "HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n";
        assert_eq!(read(nothing).await, body(""));
        let chunks = "HTTP/1.1 200 OK\r\nTransfer-Encoding: gzip, Chunked\r\n\r\n\
                      5;name=value\r\nhello\r\nc\r\n and more on\r\n0\r\nTrailer: 1\r\n\r\n";
        assert_eq!(read(chunks).await, body("hello and more on"));
        let twice = "HTTP/1.1 200 OK\r\nContent-Length: 2\r\nContent-Length: 2\r\n\r\nok";
        assert_eq!(read(twice).await, body("ok"));
    }

    #[tokio::test]
    async fn some_answers_have_no_body_whatever_they_say() {
        for status in [204, 304] {
            let raw = format!("HTTP/1.1 {status} x\r\nContent-Length: 9\r\n\r\n");
            let read = read(raw).await.unwrap();
            assert_eq!((read.status, read.body.len()), (status, 0));
        }
        let raw = &b"HTTP/1.1 200 OK\r\nContent-Length: 9\r\n\r\n"[..];
        assert!(answer(raw, true).await.unwrap().body.is_empty());
        let wait = "HTTP/1.1 100 Continue\r\n\r\nHTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok";
        assert_eq!(read(wait).await, body("ok"));
    }

    #[tokio::test]
    async fn the_version_of_the_helper_is_told() {
        let raw = "HTTP/1.1 409 Conflict\r\nX-FlClash-Helper-Protocol: 7 \r\n\
                   Content-Length: 2\r\n\r\n{}";
        let read = read(raw).await.unwrap();
        assert_eq!(read.status, 409);
        assert_eq!(read.protocol.as_deref(), Some("7"));
    }

    #[tokio::test]
    async fn part_of_an_answer_is_none() {
        for whole in [
            "HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nhello",
            "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhello\r\n0\r\n\r\n",
        ] {
            for end in 0..whole.len() {
                let cut = read(&whole[..end]).await.unwrap_err();
                assert_eq!(cut, "helper.hung-up", "{:?}", &whole[..end]);
            }
        }
    }

    #[tokio::test]
    async fn what_makes_no_sense_is_refused() {
        for raw in [
            "nonsense\r\n\r\n",
            "HTTP/2 200 OK\r\n\r\n",
            "HTTP/1.1 999 Odd\r\n\r\n",
            "HTTP/1.1 +20 Odd\r\n\r\n",
            "HTTP/1.1 20 Odd\r\n\r\n",
            "HTTP/1.1 200 OK\nContent-Length: 2\n\nok",
            "HTTP/1.1 200 OK\r\nno value\r\n\r\n",
            "HTTP/1.1 200 OK\r\n: no name\r\n\r\n",
            "HTTP/1.1 200 OK\r\nContent-Length: +2\r\n\r\nok",
            "HTTP/1.1 200 OK\r\nContent-Length: 2\r\nContent-Length: 3\r\n\r\nok!",
            "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\nzz\r\nab\r\n",
            "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n\r\nab\r\n",
            "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n2\r\nabc\r\n0\r\n\r\n",
        ] {
            assert_eq!(read(raw).await, Err("helper.garbled".into()), "{raw:?}");
        }
    }

    #[tokio::test]
    async fn nothing_grows_without_end() {
        let head = format!("HTTP/1.1 200 OK\r\nX: {}\r\n\r\n", "y".repeat(MOST_HEAD));
        assert_eq!(read(head).await, Err("helper.garbled".into()));
        let many = format!("HTTP/1.1 200 OK\r\n{}\r\n", "X: y\r\n".repeat(MOST_HEAD));
        assert_eq!(read(many).await, Err("helper.garbled".into()));
        let too_large = Err("helper.answer-too-large".to_owned());
        for head in [
            format!("Content-Length: {}\r\n\r\n", MOST_BODY + 1),
            format!("Transfer-Encoding: chunked\r\n\r\n{:x}\r\n", MOST_BODY + 1),
            "Transfer-Encoding: chunked\r\n\r\n1\r\na\r\nffffffffffffffff\r\n".to_owned(),
        ] {
            let raw = format!("HTTP/1.1 200 OK\r\n{head}");
            assert_eq!(read(raw).await, too_large);
        }
        let endless = [&b"HTTP/1.1 200 OK\r\n\r\n"[..], &vec![b'x'; MOST_BODY + 1]].concat();
        let read = answer(&endless[..], false).await;
        assert_eq!(read.unwrap_err().code, "helper.answer-too-large");
    }

    /// Each piece used to be looked at again for every one that followed.
    #[tokio::test]
    async fn a_large_answer_in_pieces_takes_no_longer_than_a_whole_one() {
        let piece = format!("1000\r\n{}\r\n", "x".repeat(4096));
        let raw = format!(
            "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n{}0\r\n\r\n",
            piece.repeat(MOST_BODY / 4096)
        );
        let begin = Instant::now();
        let read = answer(raw.as_bytes(), false).await.unwrap();
        let took = begin.elapsed();
        println!("16 MB in pieces of 4 KB: {took:?}");
        assert_eq!(read.body.len(), MOST_BODY);
        let most = if cfg!(debug_assertions) { 500 } else { 20 };
        assert!(took.as_millis() <= most, "{took:?}");
    }

    #[test]
    fn a_helper_that_hangs_up_is_told_apart_from_a_broken_line() {
        let hung_up = broken(&io::ErrorKind::ConnectionReset.into());
        assert_eq!(hung_up.kind, FailureKind::Closed);
        assert_eq!(hung_up.code, "helper.hung-up");
        let odd = broken(&io::Error::other("odd"));
        assert_eq!(odd.code, "helper.broken");
    }
}
