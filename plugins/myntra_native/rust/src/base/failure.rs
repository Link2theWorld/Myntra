use std::fmt::Display;
use std::io;

pub use crate::api::common::{Failure, FailureKind};

impl Failure {
    /// `code` is what the interface translates; `<block>.<what>`, never reworded.
    pub fn new(kind: FailureKind, code: &'static str) -> Self {
        Self {
            kind,
            code: code.to_owned(),
            os_code: None,
            detail: String::new(),
        }
    }

    pub fn unsupported(code: &'static str) -> Self {
        Self::new(FailureKind::Unsupported, code)
    }

    pub fn closed(code: &'static str) -> Self {
        Self::new(FailureKind::Closed, code)
    }

    /// Goes to the log only, and holds no secret and nothing out of a link.
    pub fn with_detail(mut self, detail: impl Display) -> Self {
        self.detail = detail.to_string();
        self
    }

    pub fn with_os_code(mut self, os_code: i32) -> Self {
        self.os_code = Some(os_code);
        self
    }

    pub fn from_io(code: &'static str, error: &io::Error) -> Self {
        let kind = match error.kind() {
            io::ErrorKind::PermissionDenied => FailureKind::Denied,
            io::ErrorKind::TimedOut => FailureKind::TimedOut,
            io::ErrorKind::ResourceBusy => FailureKind::Busy,
            io::ErrorKind::InvalidInput | io::ErrorKind::InvalidFilename => FailureKind::Invalid,
            io::ErrorKind::Unsupported => FailureKind::Unsupported,
            _ => FailureKind::Other,
        };
        let failure = Self::new(kind, code).with_detail(error);
        match error.raw_os_error() {
            Some(os_code) => failure.with_os_code(os_code),
            None => failure,
        }
    }

    pub fn last_os(code: &'static str) -> Self {
        Self::from_io(code, &io::Error::last_os_error())
    }
}

impl Display for Failure {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(&self.code)?;
        if let Some(os_code) = self.os_code {
            write!(f, " (os {os_code})")?;
        }
        if !self.detail.is_empty() {
            write!(f, ": {}", self.detail)?;
        }
        Ok(())
    }
}

impl std::error::Error for Failure {}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn an_io_error_keeps_its_kind_and_number() {
        let denied = Failure::from_io("test.denied", &io::ErrorKind::PermissionDenied.into());
        assert_eq!(denied.kind, FailureKind::Denied);
        assert_eq!(denied.os_code, None);

        let missing = std::fs::read("/no/such/place").unwrap_err();
        let missing = Failure::from_io("test.missing", &missing);
        assert_eq!(missing.code, "test.missing");
        assert!(missing.os_code.is_some());
        assert!(missing.to_string().starts_with("test.missing (os "));
    }
}
