//! Hyprland owns focus. A window is a destination, never proof of a particular field.
use serde::Serialize;
use serde_json::Value;
use std::{
    fs,
    io::{Read, Write},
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
fn block_reason(info: &Value) -> Option<&'static str> {
    crate::focus::block_reason(
        info["class"].as_str().unwrap_or(""),
        info["title"].as_str().unwrap_or(""),
    )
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
        if let Some(reason) = block_reason(&info) {
            return Err(reason);
        }
        Self::parse(&info).ok_or("Focus a window before starting dictation.")
    }
    pub fn location(&self) -> Location {
        let Some(current) = query("activewindow") else {
            return Location::Unavailable;
        };
        if self.same(&current) {
            return if block_reason(&current).is_some() {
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
                return if block_reason(&active).is_some() {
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

pub use crate::focus::FocusGuard;

#[derive(Debug, PartialEq)]
pub enum Delivery {
    Sent,
    Held,
    Uncertain(&'static str),
}

impl FocusGuard {
    // Virtual typing cannot be atomic. Stop the helper on a switch and
    // never replay a possibly delivered prefix, even if focus returns.
    pub fn type_once(self, text: &str) -> Delivery {
        self.send(Some(text))
    }

    pub fn submit(self, target: &Target) -> Result<(), &'static str> {
        if target.terminal && target.location() == Location::Here {
            match self.send(None) {
                Delivery::Sent => return Ok(()),
                Delivery::Held => (),
                Delivery::Uncertain(_) => {
                    return Err(
                        "Enter could not be confirmed. Check the prompt before submitting again.",
                    );
                }
            }
        }
        Err(
            "Enter skipped because focus changed. Check the original prompt before submitting manually.",
        )
    }

    fn send(mut self, text: Option<&str>) -> Delivery {
        use Delivery::*;
        use std::time::{Duration, Instant};
        const CHANGED: &str = "Focus changed during typing. Check both windows for partial text.";
        const FAILED: &str =
            "Delivery could not be confirmed. Inspect the destination before copying.";
        if !self.unchanged() {
            return Held;
        }
        let helper = std::env::current_exe().map(|path| path.with_file_name("hyprdikta-type"));
        let child = helper.and_then(|path| {
            Command::new(path)
                .env("HYPRDIKTA_DESTINATION", &self.1)
                .arg(if text.is_some() { "-" } else { "--enter" })
                .stdin(Stdio::piped())
                .stdout(Stdio::piped())
                .stderr(Stdio::null())
                .spawn()
        });
        let mut child = match child {
            Ok(child) => child,
            Err(e) => {
                diagnostic!("event=type_failed reason=spawn kind={:?}", e.kind());
                return Uncertain(FAILED);
            }
        };
        let mut input = child.stdin.take().unwrap();
        let mut receipt = child.stdout.take().unwrap();
        // Only used after the child has exited. EOF before its mandatory
        // first-key marker proves focus interrupted setup, so no replay risk.
        let mut interrupted = || {
            if matches!(receipt.read(&mut [0]), Ok(0)) {
                Held
            } else {
                Uncertain(CHANGED)
            }
        };
        // Allow for pacing a long queued draft while retaining a deadline.
        let budget = match text {
            Some(s) => Duration::from_secs(8) + Duration::from_millis(2 * s.chars().count() as u64),
            None => Duration::from_secs(2),
        };
        let deadline = Instant::now() + budget;
        std::thread::scope(|scope| {
            let writer = scope.spawn(move || input.write_all(text.unwrap_or_default().as_bytes()));
            let reason = loop {
                if !self.unchanged() {
                    break CHANGED;
                }
                match child.try_wait() {
                    Ok(Some(status)) => {
                        if !self.unchanged() {
                            return interrupted();
                        }
                        return if status.success() && matches!(writer.join(), Ok(Ok(()))) {
                            Sent
                        } else {
                            diagnostic!("event=type_failed reason=exit_or_pipe status={status}");
                            Uncertain(FAILED)
                        };
                    }
                    Ok(None) if Instant::now() < deadline => {
                        std::thread::sleep(Duration::from_millis(1));
                    }
                    _ => break FAILED,
                }
            };
            let _ = child.kill();
            let reaped = child.wait().is_ok();
            if reason == CHANGED && reaped {
                diagnostic!("event=type_interrupted reason=focus");
                interrupted()
            } else {
                diagnostic!("event=type_interrupted reason=timeout_or_wait");
                Uncertain(FAILED)
            }
        })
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
    }
    #[test]
    fn project_titles_are_valid_targets_but_settings_and_secrets_stay_blocked() {
        for title in [
            "hyprdikta",
            "hyprdikta — Codex",
            "hyprdikta offline",
            "HYPRDIKTA · README",
        ] {
            assert_eq!(
                block_reason(&json!({"class":"Alacritty","title":title})),
                None
            );
        }
        for class in [
            "pinentry-qt",
            "org.quickshell",
            "hyprdikta",
            "keepassxc",
            "bitwarden",
            "polkit",
            "hyprlock",
            "1password",
        ] {
            assert!(block_reason(&json!({"class":class})).is_some());
        }
        for title in [
            "hyprdikta · Settings",
            "HYPRDIKTA · Settings",
            "hyprdikta Password",
        ] {
            assert!(block_reason(&json!({"class":"editor","title":title})).is_some());
        }
    }
    #[test]
    fn focus_guard_rejects_focus_round_trip_and_socket_loss() {
        let (listener, mut events) = std::os::unix::net::UnixStream::pair().unwrap();
        listener.set_nonblocking(true).unwrap();
        let mut guard = FocusGuard(listener, "123".into());
        assert!(guard.unchanged());
        events
            .write_all(
                b"windowtitle>>123\nactivelayout>>hl-virtual-keyboard-hyprdikta-type,error\n",
            )
            .unwrap();
        assert!(guard.unchanged());
        events.write_all(b"windowtitle>>123\nwindowtitlev2>>123,new\nactivewindow>>Alacritty,hyprdikta project\nactivewindowv2>>123\n").unwrap();
        assert!(guard.unchanged());
        for event in [
            "activewindow>>Alacritty,Password\nactivewindowv2>>123\n",
            "activewindow>>Alacritty,missing address\n",
            "activewindowv2>>\nactivewindowv2>>123\n",
            "closewindow>>123\nactivewindowv2>>123\n",
            "workspace>>2\nactivewindowv2>>123\n",
        ] {
            events.write_all(event.as_bytes()).unwrap();
            assert!(!guard.unchanged());
        }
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
