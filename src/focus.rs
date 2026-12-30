// A dedicated event stream for each text write or explicit submission.
// A switch away and back still invalidates that operation.
pub struct FocusGuard(pub(crate) std::os::unix::net::UnixStream, pub(crate) String);

pub fn blocked(class: &str, title: &str) -> bool {
    let class = class.to_lowercase();
    let title = title.to_lowercase();
    [
        "pinentry",
        "keepass",
        "1password",
        "bitwarden",
        "polkit",
        "hyprlock",
        "quickshell",
        "org.quickshell",
        "hyprdikta",
    ]
    .iter()
    .any(|name| class.contains(name))
        || title.starts_with("hyprdikta")
        || title.contains("password")
}

impl FocusGuard {
    pub fn watch(address: &str) -> Option<Self> {
        if address.is_empty() || !address.bytes().all(|c| c.is_ascii_hexdigit()) {
            return None;
        }
        let dir = std::path::PathBuf::from(std::env::var_os("XDG_RUNTIME_DIR")?)
            .join("hypr")
            .join(std::env::var_os("HYPRLAND_INSTANCE_SIGNATURE")?);
        let socket = std::os::unix::net::UnixStream::connect(dir.join(".socket2.sock")).ok()?;
        socket.set_nonblocking(true).ok()?;
        Some(Self(socket, address.into()))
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
            let mut pending_address = false;
            let Some(cause) = lines
                .find_map(|line| {
                    // Only log fixed categories. The event payload may contain
                    // window titles, application names or workspace identifiers.
                    match line.split(|&c| c == b'>').next()? {
                        // Hyprland also emits this pair on a terminal title change.
                        // Verify every address, including intermediate switches.
                        b"activewindow" => {
                            if pending_address {
                                return Some("window");
                            }
                            pending_address = true;
                            let safe = line
                                .strip_prefix(b"activewindow>>")
                                .and_then(|data| std::str::from_utf8(data).ok())
                                .and_then(|data| data.split_once(','))
                                .is_some_and(|(class, title)| {
                                    !class.is_empty() && !blocked(class, title)
                                });
                            (!safe).then_some("window")
                        }
                        b"activewindowv2" => {
                            pending_address = false;
                            (line.strip_prefix(b"activewindowv2>>") != Some(self.1.as_bytes()))
                                .then_some("window")
                        }
                        b"closewindow"
                            if line.strip_prefix(b"closewindow>>") == Some(self.1.as_bytes()) =>
                        {
                            Some("closed")
                        }
                        b"workspace" | b"workspacev2" => Some("workspace"),
                        b"focusedmon" => Some("monitor_focus"),
                        b"activespecial" => Some("special_workspace"),
                        _ => None,
                    }
                })
                .or_else(|| pending_address.then_some("unpaired_window"))
            else {
                return true;
            };
            cause
        };
        use std::io::Write;
        let _ = writeln!(std::io::stderr().lock(), "event=focus_guard reason={cause}");
        false
    }
}
