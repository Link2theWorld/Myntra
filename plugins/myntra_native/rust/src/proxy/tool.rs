//! The small programs of the system that change settings for us.

use std::io::Read;
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

use crate::base::{Failure, FailureKind};

/// Ends before whoever asked gives up on the whole change, so that nothing is written
/// after that.
const PATIENCE: Duration = Duration::from_millis(1800);

#[derive(Debug, PartialEq, Eq)]
pub struct Ended {
    pub code: i32,
    pub output: String,
}

/// Ends the program when it takes too long.
pub fn run(program: &str, arguments: &[String]) -> Result<Ended, Failure> {
    run_for(program, arguments, PATIENCE)
}

fn run_for(program: &str, arguments: &[String], patience: Duration) -> Result<Ended, Failure> {
    let failed = |error: std::io::Error| Failure::from_io("proxy.tool", &error);
    let end = Instant::now() + patience;
    let mut child = Command::new(program)
        .args(arguments)
        .current_dir("/")
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .map_err(failed)?;
    let status = loop {
        if let Some(status) = child.try_wait().map_err(failed)? {
            break status;
        }
        if Instant::now() >= end {
            let _ = child.kill();
            let _ = child.wait();
            return Err(Failure::new(FailureKind::TimedOut, "proxy.timed-out"));
        }
        std::thread::sleep(Duration::from_millis(1));
    };
    let mut output = String::new();
    if let Some(mut pipe) = child.stdout.take() {
        let _ = pipe.read_to_string(&mut output);
    }
    Ok(Ended {
        code: status.code().unwrap_or(-1),
        output,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn words(words: &[&str]) -> Vec<String> {
        words.iter().map(|&word| word.to_owned()).collect()
    }

    #[test]
    fn it_tells_how_the_program_ended_and_what_it_said() {
        let ended = run(
            "/bin/sh",
            &words(&["-c", "echo \"$1\"; exit 3", "sh", "a  b/网"]),
        );
        let expected = Ended {
            code: 3,
            output: "a  b/网\n".to_owned(),
        };
        assert_eq!(ended, Ok(expected));
        assert!(run("/no/such/program", &[]).is_err());
    }

    #[test]
    fn a_program_that_hangs_is_ended() {
        let begun = Instant::now();
        let late = run_for("/bin/sleep", &words(&["20"]), Duration::from_millis(50));
        assert_eq!(late.unwrap_err().kind, FailureKind::TimedOut);
        assert!(begun.elapsed() < Duration::from_secs(5));
    }
}
