//! Hyprland owns focus. A window is a destination, never proof of a particular field.
use serde::Serialize;
use serde_json::Value;
use std::{
    fs,
    io::Write,
    process::{Command, Stdio},
};

#[derive(Clone, Serialize, Debug, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct Target {
    pub address: String,
    pub pid: u64,
    pub stable_id: String,
    pub app: String,
    pub workspace: i64,
    pub terminal: bool,
}
#[derive(Debug, Default, Clone, Copy, PartialEq, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum Location {
    Here,
    Away,
    Closed,
    Blocked,
    #[default]
    Unavailable,
}

fn query(what: &str) -> Option<Value> {
    let out = Command::new("timeout")
        .args(["1", "hyprctl", "-j", what])
        .output()
        .ok()?;
    if !out.status.success() {
        return None;
    }
    serde_json::from_slice(&out.stdout).ok()
}
fn terminal(pid: u64) -> bool {
    fs::read_link(format!("/proc/{pid}/exe"))
        .ok()
        .and_then(|p| {
            p.file_name()
                .map(|s| s.to_string_lossy().to_ascii_lowercase())
        })
        .is_some_and(|name| {
            matches!(
                name.as_str(),
                "alacritty" | "kitty" | "foot" | "ghostty" | "wezterm-gui"
            )
        })
}
fn blocked(info: &Value) -> bool {
    let class = info["class"].as_str().unwrap_or("").to_lowercase();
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
        || info["title"].as_str().is_some_and(|title| {
            title.starts_with("HyprDikta") || title.to_lowercase().contains("password")
        })
}
impl Target {
    fn parse(info: &Value) -> Option<Self> {
        if info["mapped"] != true {
            return None;
        }
        let address = info["address"].as_str()?.strip_prefix("0x")?;
        if address.is_empty() || !address.bytes().all(|b| b.is_ascii_hexdigit()) {
            return None;
        }
        let pid = info["pid"].as_u64()?;
        let id = &info["stableId"];
        Some(Self {
            address: address.into(),
            pid,
            stable_id: if id.is_null() {
                String::new()
            } else {
                id.as_str()
                    .map(str::to_owned)
                    .unwrap_or_else(|| id.to_string())
            },
            app: info["class"].as_str()?.to_string(),
            workspace: info["workspace"]["id"].as_i64().unwrap_or_default(),
            terminal: terminal(pid),
        })
    }
    fn same(&self, info: &Value) -> bool {
        Self::parse(info).is_some_and(|other| {
            other.address == self.address
                && other.pid == self.pid
                && other.stable_id == self.stable_id
                && other.app == self.app
                && other.terminal == self.terminal
        })
    }
    pub fn bind() -> Result<Self, &'static str> {
        let info =
            query("activewindow").ok_or("Cannot reach Hyprland. Check your desktop session.")?;
        if blocked(&info) {
            return Err("This window cannot receive dictation. Focus an ordinary text field.");
        }
        Self::parse(&info).ok_or("Focus a window before starting dictation.")
    }
    pub fn location(&self) -> Location {
        let Some(current) = query("activewindow") else {
            return Location::Unavailable;
        };
        if self.same(&current) {
            return if blocked(&current) {
                Location::Blocked
            } else {
                Location::Here
            };
        }
        let Some(Value::Array(clients)) = query("clients") else {
            return Location::Unavailable;
        };
        if !clients.iter().any(|c| self.same(c)) {
            return Location::Closed;
        }
        // An empty focus event may be transient while touching a layer.
        // Only a fresh, complete identity match can authorize delivery.
        if current["address"].is_null() {
            let Some(active) = query("activewindow") else {
                return Location::Unavailable;
            };
            if self.same(&active) {
                return if blocked(&active) {
                    Location::Blocked
                } else {
                    Location::Here
                };
            }
        }
        Location::Away
    }
    pub fn navigate(&self) {
        if self.location() != Location::Away {
            return;
        }
        let _ = Command::new("timeout")
            .args([
                "1",
                "hyprctl",
                "dispatch",
                &format!(
                    "hl.dsp.focus({{ window = \"address:0x{}\" }})",
                    self.address
                ),
            ])
            .output();
    }
}

// A dedicated event stream for each text write or explicit submission.
// A switch away and back still invalidates that operation.
pub struct FocusGuard(std::os::unix::net::UnixStream);

impl FocusGuard {
    pub fn watch() -> Option<Self> {
        let dir = std::path::PathBuf::from(std::env::var_os("XDG_RUNTIME_DIR")?)
            .join("hypr")
            .join(std::env::var_os("HYPRLAND_INSTANCE_SIGNATURE")?);
        let socket = std::os::unix::net::UnixStream::connect(dir.join(".socket2.sock")).ok()?;
        socket.set_nonblocking(true).ok()?;
        Some(Self(socket))
    }

    fn unchanged(&mut self) -> bool {
        use std::io::{ErrorKind, Read};
        let mut events = Vec::new();
        let result = Read::by_ref(&mut self.0)
            .take(65536)
            .read_to_end(&mut events);
        matches!(result, Err(e) if e.kind()==ErrorKind::WouldBlock)
            && (events.is_empty() || events.ends_with(b"\n"))
            && !events.split(|&c| c == b'\n').any(|line| {
                [
                    b"activewindow>>".as_slice(),
                    b"activewindowv2>>",
                    b"workspace>>",
                    b"workspacev2>>",
                    b"focusedmon>>",
                    b"activespecial>>",
                ]
                .iter()
                .any(|key| line.starts_with(key))
            })
    }

    // Virtual typing cannot be atomic. Stop the helper on a switch and
    // never replay a possibly delivered prefix, even if focus returns.
    pub fn type_once(mut self, text: &str) -> Result<(), &'static str> {
        use std::time::{Duration, Instant};
        const CHANGED: &str = "Focus changed during typing. Check both windows for partial text.";
        const FAILED: &str =
            "Delivery could not be confirmed. Inspect the destination before copying.";
        if !self.unchanged() {
            return Err(CHANGED);
        }
        let mut child = Command::new("wtype")
            .arg("-")
            .stdin(Stdio::piped())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .map_err(|e| {
                diagnostic!("event=type_failed reason=spawn kind={:?}", e.kind());
                FAILED
            })?;
        let mut input = child.stdin.take().unwrap();
        let deadline = Instant::now() + Duration::from_secs(8);
        std::thread::scope(|scope| {
            // Keep the timeout and focus checks active even for large inputs.
            let writer = scope.spawn(move || input.write_all(text.as_bytes()));
            let reason = loop {
                if !self.unchanged() {
                    break CHANGED;
                }
                match child.try_wait() {
                    Ok(Some(status)) => {
                        if !self.unchanged() {
                            return Err(CHANGED);
                        }
                        return if status.success() && matches!(writer.join(), Ok(Ok(()))) {
                            Ok(())
                        } else {
                            diagnostic!("event=type_failed reason=exit_or_pipe status={status}");
                            Err(FAILED)
                        };
                    }
                    Ok(None) if Instant::now() < deadline => {
                        std::thread::sleep(Duration::from_millis(1));
                    }
                    _ => break FAILED,
                }
            };
            let _ = child.kill();
            let _ = child.wait();
            let cause = if reason == CHANGED {
                "focus"
            } else {
                "timeout_or_wait"
            };
            diagnostic!("event=type_interrupted reason={cause}");
            Err(reason)
        })
    }

    pub fn submit(mut self, target: &Target) -> Result<(), &'static str> {
        if !target.terminal || target.location() != Location::Here || !self.unchanged() {
            return Err(
                "Enter skipped because focus changed. Check the original prompt before submitting manually.",
            );
        }
        Command::new("timeout")
            .args(["-k", "1", "2", "wtype", "-k", "Return"])
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status()
            .ok()
            .filter(|s| s.success())
            .map(|_| ())
            .ok_or("Enter could not be confirmed. Check the prompt before submitting again.")
    }
}

pub fn printable(text: &str) -> bool {
    !text.is_empty()
        && !text
            .chars()
            .any(|c| c.is_control() || matches!(c, '\u{2028}' | '\u{2029}'))
}
#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;
    #[test]
    fn locks_by_identity() {
        let mut a = json!({"mapped":true,"pid":12345678,"class":"terminal","address":"0x11","stableId":"one"});
        let t = Target::parse(&a).unwrap();
        a["workspace"] = json!({"id":3});
        assert!(t.same(&a));
        a["stableId"] = json!("two");
        assert!(!t.same(&a));
        a["address"] = json!("0x1;foo");
        assert!(Target::parse(&a).is_none());
        assert!(blocked(&json!({"class":"pinentry-qt"})));
    }
    #[test]
    fn focus_guard_rejects_focus_round_trip_and_socket_loss() {
        let (listener, mut events) = std::os::unix::net::UnixStream::pair().unwrap();
        listener.set_nonblocking(true).unwrap();
        let mut guard = FocusGuard(listener);
        assert!(guard.unchanged());
        events.write_all(b"windowtitle>>123\n").unwrap();
        assert!(guard.unchanged());
        events
            .write_all(b"activewindowv2>>456\nactivewindowv2>>123\n")
            .unwrap();
        assert!(!guard.unchanged());
        drop(events);
        assert!(!guard.unchanged());
    }

    #[test]
    fn never_submit() {
        assert!(printable(" café Привіт"));
        for x in ["\t", "\n", "\r", "\u{1b}", "\u{2028}", "\u{7f}", ""] {
            assert!(!printable(x))
        }
    }
}
