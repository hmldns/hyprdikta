// A dedicated event stream for each text write or explicit submission.
// A switch away and back still invalidates that operation.
pub struct FocusGuard(pub(crate) std::os::unix::net::UnixStream);

impl FocusGuard {
    pub fn watch() -> Option<Self> {
        let dir = std::path::PathBuf::from(std::env::var_os("XDG_RUNTIME_DIR")?)
            .join("hypr")
            .join(std::env::var_os("HYPRLAND_INSTANCE_SIGNATURE")?);
        let socket = std::os::unix::net::UnixStream::connect(dir.join(".socket2.sock")).ok()?;
        socket.set_nonblocking(true).ok()?;
        Some(Self(socket))
    }

    pub fn unchanged(&mut self) -> bool {
        use std::io::{ErrorKind, Read};
        let mut events = Vec::new();
        let result = Read::by_ref(&mut self.0)
            .take(65536)
            .read_to_end(&mut events);
        let cause = if !matches!(result, Err(e) if e.kind()==ErrorKind::WouldBlock) {
            "monitor"
        } else if !events.is_empty() && !events.ends_with(b"\n") {
            "incomplete_event"
        } else {
            let mut lines = events.split(|&c| c == b'\n');
            let Some(cause) = lines.find_map(|line| {
                // Only log fixed categories. The event payload may contain
                // window titles, application names or workspace identifiers.
                match line.split(|&c| c == b'>').next()? {
                    b"activewindow" | b"activewindowv2" => Some("window"),
                    b"workspace" | b"workspacev2" => Some("workspace"),
                    b"focusedmon" => Some("monitor_focus"),
                    b"activespecial" => Some("special_workspace"),
                    _ => None,
                }
            }) else {
                return true;
            };
            cause
        };
        use std::io::Write;
        let _ = writeln!(std::io::stderr().lock(), "event=focus_guard reason={cause}");
        false
    }
}
