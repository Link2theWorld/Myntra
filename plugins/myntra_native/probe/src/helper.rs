use std::time::{Duration, Instant};

use serde_json::json;

use crate::Check;
use crate::stage::Stage;

pub const CHECKS: &[Check] = &[
    ("without one the answer is there at once", nobody),
    #[cfg(unix)]
    ("one that runs as root is asked", asked),
];

fn send(stage: &mut Stage, act: &str, path: &str) -> Result<serde_json::Value, String> {
    let order = json!({ "method": "POST", "path": path, "json": r#"{"sessionId":"s"}"# });
    stage.ask(&format!("helper.{act} {order}"))
}

fn nobody() {
    let mut stage = Stage::open(&[]);
    // A window that has just come up keeps a slow Mac busy for a while.
    std::thread::sleep(Duration::from_secs(1));
    let begin = Instant::now();
    let refused = send(&mut stage, "send", "/start").expect_err("nobody is there");
    let took = begin.elapsed();
    println!("  after {took:?}");
    assert!(refused.starts_with("helper.not-there "), "{refused}");
    assert!(took < Duration::from_millis(300));
}

/// Another program in another language, so that not both sides have the same mistake.
#[cfg(unix)]
fn asked() {
    use std::process::Command;

    const ADDRESS: &str = if cfg!(target_os = "macos") {
        "/var/run/myntra-stage-helper.sock"
    } else {
        "/run/myntra-stage/helper.sock"
    };
    const HELPER: &str = r#"
import http.server, os, socketserver, sys

class Helper(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        body = self.rfile.read(int(self.headers["Content-Length"]))
        if self.path == "/quit":
            os._exit(0)
        if self.path == "/wait":
            self.rfile.read(1)
            return
        self.send_response(409)
        self.send_header("X-FlClash-Helper-Protocol", "7")
        self.end_headers()
        self.wfile.write(self.path.encode() + b" " + body)
    def address_string(self):
        return "the stage"

class Server(socketserver.ThreadingUnixStreamServer):
    def server_bind(self):
        super().server_bind()
        os.chmod(self.server_address, 0o666)

address = sys.argv[1]
os.makedirs(os.path.dirname(address), exist_ok=True)
if os.path.lexists(address):
    os.remove(address)
Server(address, Helper).serve_forever()
"#;
    let mut helper = Command::new("sudo")
        .args(["-n", "python3", "-c", HELPER, ADDRESS])
        .spawn()
        .expect("sudo");
    let mut stage = Stage::open(&[]);
    crate::stage::eventually("the Helper is there", || {
        std::os::unix::net::UnixStream::connect(ADDRESS).is_ok()
    });
    let answer = send(&mut stage, "send", "/start").expect("an answer");
    assert_eq!(
        answer,
        json!({ "status": 409, "protocol": "7", "body": r#"/start {"sessionId":"s"}"# })
    );
    let begin = Instant::now();
    let refused = send(&mut stage, "changeMind", "/wait").expect_err("called off");
    assert!(refused.starts_with("helper.cancelled "), "{refused}");
    assert!(begin.elapsed() < Duration::from_secs(1));
    let gone = send(&mut stage, "send", "/quit").expect_err("it has left");
    assert!(gone.starts_with("helper.hung-up "), "{gone}");
    helper.wait().expect("it has left");
}
