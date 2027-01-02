//! What a start of the program brings along on its command line.

use serde::{Deserialize, Serialize};

/// The entry that starts Myntra at login has this. A Mac says it in another way.
pub const AT_LOGIN: &str = "--started-at-login";

#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Start {
    pub links: Vec<String>,
    pub at_login: bool,
}

impl Start {
    pub fn of(arguments: impl IntoIterator<Item = String>) -> Self {
        let mut start = Self::default();
        for argument in arguments {
            if argument == AT_LOGIN {
                start.at_login = true;
            } else if argument.contains("://") {
                start.links.push(argument);
            }
        }
        start
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_links_and_the_login_are_read() {
        let arguments = ["--fake", AT_LOGIN, "a://b", "file.yaml", "c://d?--preview"];
        let start = Start::of(arguments.map(str::to_owned));
        assert!(start.at_login);
        assert_eq!(start.links, ["a://b", "c://d?--preview"]);
        assert_eq!(Start::of([]), Start::default());
    }
}
