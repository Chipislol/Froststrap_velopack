//! A small error type for the update binaries, in place of `anyhow`.

use std::{error::Error as StdError, fmt};

type Source = Box<dyn StdError + Send + Sync + 'static>;

/// An error message, optionally wrapping the error that caused it.
///
/// Like `anyhow::Error` it deliberately does not implement [`std::error::Error`], so any error type converts into
/// it with `?`. [`Error::downcast_ref`] searches the wrapped error and its `source()` chain, so callers can still
/// recover typed errors (I/O, clap, setup errors) after context has been added.
pub struct Error {
    message: Option<String>,
    source: Option<Source>,
}

/// `Result` with [`Error`] as the default error type.
pub type Result<T, E = Error> = std::result::Result<T, E>;

impl Error {
    /// An error carrying only a message.
    pub fn msg(message: impl fmt::Display) -> Self {
        Self {
            message: Some(message.to_string()),
            source: None,
        }
    }

    /// Prefixes the message with `context`, keeping the wrapped error.
    pub fn context(self, context: impl fmt::Display) -> Self {
        let message = match self.message {
            Some(message) => format!("{context}: {message}"),
            None => context.to_string(),
        };
        Self {
            message: Some(message),
            source: self.source,
        }
    }

    /// The first error of type `E` in the wrapped error's `source()` chain.
    pub fn downcast_ref<E: StdError + 'static>(&self) -> Option<&E> {
        let mut current: Option<&(dyn StdError + 'static)> = self.source.as_deref().map(|e| e as &(dyn StdError + 'static));
        while let Some(error) = current {
            if let Some(found) = error.downcast_ref::<E>() {
                return Some(found);
            }
            current = error.source();
        }
        None
    }
}

impl<E: StdError + Send + Sync + 'static> From<E> for Error {
    fn from(error: E) -> Self {
        Self {
            message: None,
            source: Some(Box::new(error)),
        }
    }
}

impl fmt::Display for Error {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match (&self.message, &self.source) {
            (Some(message), Some(source)) => write!(f, "{message}: {source}"),
            (Some(message), None) => f.write_str(message),
            (None, Some(source)) => write!(f, "{source}"),
            (None, None) => f.write_str("unknown error"),
        }
    }
}

impl fmt::Debug for Error {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        fmt::Display::fmt(self, f)
    }
}

/// Adds context to errors and turns `None` into an error, like `anyhow::Context`.
pub trait Context<T> {
    fn context<C: fmt::Display>(self, context: C) -> Result<T>;
    fn with_context<C: fmt::Display, F: FnOnce() -> C>(self, context: F) -> Result<T>;
}

impl<T, E: Into<Error>> Context<T> for std::result::Result<T, E> {
    fn context<C: fmt::Display>(self, context: C) -> Result<T> {
        self.map_err(|e| e.into().context(context))
    }

    fn with_context<C: fmt::Display, F: FnOnce() -> C>(self, context: F) -> Result<T> {
        self.map_err(|e| e.into().context(context()))
    }
}

impl<T> Context<T> for Option<T> {
    fn context<C: fmt::Display>(self, context: C) -> Result<T> {
        self.ok_or_else(|| Error::msg(context))
    }

    fn with_context<C: fmt::Display, F: FnOnce() -> C>(self, context: F) -> Result<T> {
        self.ok_or_else(|| Error::msg(context()))
    }
}

/// Builds an [`Error`] from a format string, or from any `Display` value.
#[macro_export]
macro_rules! err {
    ($message:literal $(,)?) => {
        $crate::shared::error::Error::msg(format!($message))
    };
    ($format:literal, $($arg:tt)*) => {
        $crate::shared::error::Error::msg(format!($format, $($arg)*))
    };
    ($error:expr $(,)?) => {
        $crate::shared::error::Error::msg($error)
    };
}

/// Returns early with an [`Error`] built like [`err!`].
#[macro_export]
macro_rules! bail {
    ($($arg:tt)*) => {
        return Err($crate::err!($($arg)*).into())
    };
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn context_keeps_the_source_for_downcasting() {
        let io = std::io::Error::new(std::io::ErrorKind::PermissionDenied, "denied");
        let error = Error::from(io).context("replacing bundle").context("applying update");
        assert_eq!(error.to_string(), "applying update: replacing bundle: denied");
        assert_eq!(
            error.downcast_ref::<std::io::Error>().unwrap().kind(),
            std::io::ErrorKind::PermissionDenied
        );
    }

    #[test]
    fn macros_format_messages() {
        fn fails(code: i32) -> Result<()> {
            bail!("exited with code {code}");
        }
        assert_eq!(fails(3).unwrap_err().to_string(), "exited with code 3");
        assert_eq!(err!("plain").to_string(), "plain");
        assert_eq!(err!(String::from("from expr")).to_string(), "from expr");
        assert!(None::<u8>.context("missing").is_err());
    }
}
