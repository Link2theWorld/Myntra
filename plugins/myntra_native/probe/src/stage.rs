use std::io::{BufRead, BufReader, Write};
use std::process::{Child, ChildStdin, Command, Stdio};
use std::sync::mpsc::{Receiver, channel};
use std::thread;
use std::time::{Duration, Instant};

use serde_json::Value;

const PATIENCE: Duration = Duration::from_secs(20);

/// The stage while it runs. It is ended with this.
pub struct Stage {
    program: Child,
    orders: ChildStdin,
    answers: Receiver<Value>,
    events: Vec<Value>,
    sent: u64,
}

impl Stage {
    pub fn open(arguments: &[&str]) -> Self {
        Self::started(command(arguments))
    }

    /// Whatever command it takes, as long as the stage ends up with its input and output.
    pub fn started(mut command: Command) -> Self {
        let mut program = command
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .spawn()
            .expect("the stage starts");
        let orders = program.stdin.take().expect("a way in");
        let output = program.stdout.take().expect("a way out");
        let (sender, answers) = channel();
        thread::spawn(move || {
            for line in BufReader::new(output).lines().map_while(Result::ok) {
                // The engine writes here too.
                if let Ok(answer) = serde_json::from_str(&line)
                    && sender.send(answer).is_err()
                {
                    break;
                }
            }
        });
        let mut stage = Self {
            program,
            orders,
            answers,
            events: Vec::new(),
            sent: 0,
        };
        stage.event("ready", PATIENCE);
        stage
    }

    pub fn pid(&self) -> u32 {
        self.program.id()
    }

    /// The answer to one order, or the code of the failure.
    pub fn ask(&mut self, order: &str) -> Result<Value, String> {
        writeln!(self.orders, "{order}").expect("the stage listens");
        self.sent += 1;
        let end = Instant::now() + PATIENCE;
        loop {
            let answer = self
                .next(end)
                .unwrap_or_else(|| panic!("no answer to {order}"));
            if answer["order"] == self.sent {
                return match answer["failure"].as_str() {
                    Some(code) => Err(format!("{code} {}", answer["detail"])),
                    None => Ok(answer["ok"].clone()),
                };
            }
            self.events.push(answer);
        }
    }

    /// The first report of that name that nobody has taken yet.
    pub fn event(&mut self, name: &str, patience: Duration) -> Value {
        let end = Instant::now() + patience;
        loop {
            if let Some(at) = self.events.iter().position(|event| event["event"] == name) {
                return self.events.remove(at);
            }
            let event = self.next(end).unwrap_or_else(|| panic!("no {name} came"));
            self.events.push(event);
        }
    }

    /// An order that gets no answer.
    pub fn tell(&mut self, order: &str) {
        let _ = writeln!(self.orders, "{order}");
    }

    /// Whether that was reported, and nobody has taken it.
    pub fn heard(&mut self, name: &str) -> bool {
        self.events.extend(self.answers.try_iter());
        self.events.iter().any(|event| event["event"] == name)
    }

    /// Whether the program ended by itself by then.
    pub fn has_left(&mut self, patience: Duration) -> bool {
        let end = Instant::now() + patience;
        loop {
            if matches!(self.program.try_wait(), Ok(Some(_))) {
                return true;
            }
            if Instant::now() > end {
                return false;
            }
            thread::sleep(Duration::from_millis(20));
        }
    }

    fn next(&mut self, end: Instant) -> Option<Value> {
        self.answers
            .recv_timeout(end.saturating_duration_since(Instant::now()))
            .ok()
    }
}

impl Drop for Stage {
    fn drop(&mut self) {
        let _ = self.program.kill();
        let _ = self.program.wait();
    }
}

/// The program by itself, for what runs without an interface.
pub fn command(arguments: &[&str]) -> Command {
    let program = std::env::var_os("STAGE_APP").expect("STAGE_APP is the path of the program");
    let mut command = Command::new(program);
    command.args(arguments);
    command
}

/// Looks again and again until it is so.
pub fn eventually(what: &str, is_so: impl Fn() -> bool) {
    let end = Instant::now() + PATIENCE;
    while !is_so() {
        assert!(Instant::now() < end, "never came true: {what}");
        thread::sleep(Duration::from_millis(50));
    }
}
