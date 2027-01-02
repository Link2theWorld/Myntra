use std::io::Read;
use std::process::{Child, Command, Stdio};

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ProxyCommand {
    pub program: String,
    pub args: Vec<String>,
    pub optional: bool,
}

impl ProxyCommand {
    pub fn new<I, S>(program: &str, args: I) -> Self
    where
        I: IntoIterator<Item = S>,
        S: Into<String>,
    {
        Self {
            program: program.to_owned(),
            args: args.into_iter().map(Into::into).collect(),
            optional: false,
        }
    }
}

/// Runs `commands` in order until a required one fails. A list with nothing in
/// it configured nothing, so it fails too.
pub fn run_all(
    commands: impl IntoIterator<Item = ProxyCommand>,
    mut succeeds: impl FnMut(&ProxyCommand) -> bool,
) -> bool {
    let mut executed = false;
    for command in commands {
        executed = true;
        if !succeeds(&command) && !command.optional {
            return false;
        }
    }
    executed
}

pub fn spawn(command: &ProxyCommand) -> bool {
    output(command).is_some()
}

/// What a program printed, or nothing where it failed. The shell tells how it
/// ended: Dart waits for any child of the process, and so takes the exit of
/// these whenever a program of its own, such as the Core, is running.
pub fn output(command: &ProxyCommand) -> Option<String> {
    outcome(launch(command)?)
}

fn launch(command: &ProxyCommand) -> Option<Child> {
    Command::new("/bin/sh")
        .args(["-c", r#""$@"; printf '\n%s' "$?""#, "sh", &command.program])
        .args(&command.args)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .ok()
}

fn outcome(mut child: Child) -> Option<String> {
    let mut printed = Vec::new();
    let read = child.stdout.take()?.read_to_end(&mut printed);
    let _ = child.wait();
    read.ok()?;
    let printed = String::from_utf8_lossy(&printed);
    let (text, status) = printed.rsplit_once('\n')?;
    (status == "0").then(|| text.to_owned())
}

#[cfg(test)]
mod tests {
    use super::{run_all, ProxyCommand};

    #[test]
    fn treats_an_empty_command_set_as_failure() {
        assert!(!run_all([], |_| panic!("nothing to run")));
    }

    #[test]
    fn stops_after_the_first_failed_command() {
        let mut ran = Vec::new();
        let commands = [
            ProxyCommand::new("a", ["1"]),
            ProxyCommand::new("b", ["2"]),
            ProxyCommand::new("c", ["3"]),
        ];
        let result = run_all(commands, |command| {
            ran.push(command.program.clone());
            command.program != "b"
        });
        assert!(!result);
        assert_eq!(ran, ["a", "b"]);
    }

    #[test]
    fn carries_on_past_an_optional_command_that_fails() {
        let mut ran = Vec::new();
        let commands = [
            ProxyCommand {
                optional: true,
                ..ProxyCommand::new("a", ["1"])
            },
            ProxyCommand::new("b", ["2"]),
        ];
        let result = run_all(commands, |command| {
            ran.push(command.program.clone());
            command.program != "a"
        });
        assert!(result);
        assert_eq!(ran, ["a", "b"]);
    }

    #[cfg(unix)]
    #[test]
    fn answers_what_a_program_printed_unless_it_failed() {
        let echo = |script| super::output(&ProxyCommand::new("sh", ["-c", script]));
        assert_eq!(echo("echo \"it's $0\"").as_deref(), Some("it's sh\n"));
        assert_eq!(echo("printf 10"), Some("10".into()));
        assert_eq!(echo("echo 0; exit 10"), None);
    }

    #[cfg(unix)]
    #[test]
    fn needs_no_exit_that_someone_else_took() {
        for (program, printed) in [("true", Some(String::new())), ("false", None)] {
            let child = super::launch(&ProxyCommand::new(program, [""; 0])).unwrap();
            let pid = child.id() as libc::pid_t;
            assert_eq!(unsafe { libc::waitpid(pid, std::ptr::null_mut(), 0) }, pid);
            assert_eq!(super::outcome(child), printed);
        }
    }

    #[test]
    fn a_program_that_cannot_launch_fails() {
        assert!(!super::spawn(&ProxyCommand::new(
            "/nonexistent/flclash-proxy-probe",
            [""; 0],
        )));
    }
}
