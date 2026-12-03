use hbb_common::anyhow::{anyhow, Error};
use std::{fmt, io};

#[derive(Debug)]
struct PendingPacket;

impl fmt::Display for PendingPacket {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        formatter.write_str("H.264 VideoToolbox needs more input")
    }
}

impl std::error::Error for PendingPacket {}

pub(crate) fn encode_error(code: i32) -> Error {
    if io::Error::from_raw_os_error(code.saturating_neg()).kind() == io::ErrorKind::WouldBlock {
        PendingPacket.into()
    } else {
        anyhow!("H.264 VideoToolbox encoding failed: {code}")
    }
}

pub fn is_pending_packet(error: &Error) -> bool {
    error.is::<PendingPacket>()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn darwin_eagain_is_pending_even_with_context() {
        assert!(is_pending_packet(
            &encode_error(-35).context("Failed to encode")
        ));
    }

    #[test]
    fn fatal_errors_are_not_pending() {
        for code in [-1, -12912, -22, i32::MIN] {
            assert!(!is_pending_packet(&encode_error(code)));
        }
    }

    #[test]
    fn unrelated_would_block_is_not_h264_pending() {
        let error: Error = io::Error::from(io::ErrorKind::WouldBlock).into();
        assert!(!is_pending_packet(&error));
    }
}
