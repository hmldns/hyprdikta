//! A provider can change its preview freely. Only a new, finalized suffix can leave here.
use serde::{Deserialize, Serialize};
use std::sync::{Arc, Condvar, Mutex};

#[derive(Default, Debug, Clone, Copy, Serialize, Deserialize)]
#[serde(rename_all = "kebab-case")]
pub enum Dock {
    #[default]
    BottomLeft,
    BottomRight,
    TopLeft,
    TopRight,
}
#[derive(Default, Debug, Clone, Copy, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Preview {
    Pending,
    Full,
    #[default]
    #[serde(alias = "rolling")]
    Off,
}
#[derive(Default, Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "kebab-case")]
pub enum Insertion {
    #[default]
    Live,
    OnStop,
    Review,
}

// A saved false for the old Live toggle must still require explicit approval.
fn read_insertion<'de, D: serde::Deserializer<'de>>(d: D) -> Result<Insertion, D::Error> {
    #[derive(Deserialize)]
    #[serde(untagged)]
    enum Preference {
        Mode(Insertion),
        Legacy(bool),
    }
    Ok(match Preference::deserialize(d)? {
        Preference::Mode(mode) => mode,
        Preference::Legacy(true) => Insertion::Live,
        Preference::Legacy(false) => Insertion::Review,
    })
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(default, deny_unknown_fields, rename_all = "camelCase")]
pub struct Settings {
    pub language: String,
    #[serde(alias = "live", deserialize_with = "read_insertion")]
    pub insertion: Insertion,
    pub immediate: bool,
    pub keep_open: bool,
    pub preview: Preview,
    pub speech_indicator: bool,
    pub dock: Dock,
    pub swipe: bool,
    pub fade_idle: bool,
    pub transparency: u8,
    pub fade_delay: u8,
    pub save_history: bool,
    pub history_days: u8,
}
impl Default for Settings {
    fn default() -> Self {
        Self {
            language: "en".into(),
            insertion: Insertion::Live,
            immediate: true,
            keep_open: false,
            preview: Preview::Off,
            speech_indicator: true,
            dock: Dock::BottomLeft,
            swipe: true,
            fade_idle: true,
            transparency: 70,
            fade_delay: 2,
            save_history: true,
            history_days: 3,
        }
    }
}

#[derive(Default, Debug, Clone, Copy, PartialEq, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum Phase {
    #[default]
    Idle,
    Starting,
    Recording,
    Pausing,
    Paused,
    Resuming,
    Finishing,
    Submitting,
    Waiting,
    Review,
    Sent,
    Error,
}
#[derive(Debug)]
pub enum Recognition {
    Started,
    Paused,
    Partial(String),
    Commit(String),
    Replace(String),
    Finished,
    Failed(&'static str),
}

#[derive(Clone, Copy, Default, PartialEq, Eq)]
enum Capture {
    #[default]
    Running,
    Paused,
    Finishing,
    Cancelled,
}

// The worker can wait without holding a microphone or polling while paused.
#[derive(Clone, Default)]
pub struct Control(Arc<Gate>);

#[derive(Default)]
struct Gate {
    state: Mutex<Capture>,
    ready: Condvar,
}

impl Control {
    fn set(&self, next: Capture) {
        let mut state = self.0.state.lock().unwrap();
        if *state != Capture::Cancelled
            && (*state != Capture::Finishing || next == Capture::Cancelled)
        {
            *state = next;
            self.0.ready.notify_one();
        }
    }
    pub fn finish(&self) {
        self.set(Capture::Finishing);
    }
    pub fn cancel(&self) {
        self.set(Capture::Cancelled);
    }
    pub fn stopping(&self) -> bool {
        *self.0.state.lock().unwrap() != Capture::Running
    }
    pub fn cancelled(&self) -> bool {
        *self.0.state.lock().unwrap() == Capture::Cancelled
    }
    pub fn paused(&self) -> bool {
        *self.0.state.lock().unwrap() == Capture::Paused
    }
    pub fn wait_for_resume(&self) -> bool {
        let Gate { state, ready } = &*self.0;
        let state = ready
            .wait_while(state.lock().unwrap(), |s| *s == Capture::Paused)
            .unwrap();
        *state == Capture::Running
    }
}

#[derive(Default, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Session {
    pub id: u64,
    pub phase: Phase,
    pub insertion: Insertion,
    pub armed: bool,
    pub sent: String,
    pub pending: String,
    pub partial: String,
    pub error: String,
    pub uncertain: bool,
    #[serde(skip)]
    pub submitted: bool,
    #[serde(skip)]
    pub revised: bool,
    #[serde(skip)]
    pub control: Control,
}
// Report only whether a long single-character run came from recognition.
// A repeated key downstream of the typing helper is invisible to the engine.
pub(crate) fn repeated(text: &str) -> bool {
    let mut last = None;
    let mut count = 0;
    for ch in text.chars() {
        count = if last == Some(ch) { count + 1 } else { 1 };
        if count >= 12 {
            return true;
        }
        last = Some(ch);
    }
    false
}

impl Session {
    pub fn new(id: u64, insertion: Insertion) -> Self {
        Self {
            id,
            phase: Phase::Starting,
            insertion,
            armed: insertion != Insertion::Review,
            ..Default::default()
        }
    }
    pub fn has_words(&self) -> bool {
        [&self.sent, &self.pending, &self.partial]
            .iter()
            .any(|s| !s.trim().is_empty())
    }
    pub fn capturing(&self) -> bool {
        matches!(
            self.phase,
            Phase::Starting
                | Phase::Recording
                | Phase::Pausing
                | Phase::Paused
                | Phase::Resuming
                | Phase::Finishing
        )
    }
    pub fn pause(&mut self) {
        if self.phase == Phase::Recording {
            self.phase = Phase::Pausing;
            self.control.set(Capture::Paused);
        }
    }
    pub fn resume(&mut self) {
        if self.phase == Phase::Paused {
            self.phase = Phase::Resuming;
            self.control.set(Capture::Running);
        }
    }
    pub fn stop(&mut self, insert: bool) {
        if self.capturing() {
            self.armed &= insert;
            self.phase = Phase::Finishing;
            self.control.finish()
        }
    }
    pub fn fail(&mut self, reason: &'static str) {
        diagnostic!(
            "event=error session={} phase={:?} uncertain={} reason={reason:?}",
            self.id,
            self.phase,
            self.uncertain
        );
        self.control.cancel();
        self.phase = Phase::Error;
        self.armed = false;
        self.error = reason.into();
    }
    pub fn event(&mut self, event: Recognition) {
        if !self.capturing() || self.control.cancelled() {
            return;
        }
        match event {
            Recognition::Started if matches!(self.phase, Phase::Starting | Phase::Resuming) => {
                diagnostic!("event=recording session={}", self.id);
                self.phase = Phase::Recording
            }
            Recognition::Paused if self.phase == Phase::Pausing => self.phase = Phase::Paused,
            Recognition::Started | Recognition::Paused => (),
            Recognition::Partial(text) => self.partial = text,
            Recognition::Commit(delta) => {
                diagnostic!(
                    "event=commit session={} chars={} repeated={}",
                    self.id,
                    delta.chars().count(),
                    repeated(&delta)
                );
                self.pending.push_str(&delta);
                self.partial.clear();
            }
            Recognition::Replace(text) => {
                diagnostic!(
                    "event=replace session={} chars={} repeated={}",
                    self.id,
                    text.chars().count(),
                    repeated(&text)
                );
                self.partial.clear();
                if let Some(rest) = text.strip_prefix(&self.sent) {
                    self.pending = rest.into()
                } else {
                    self.uncertain = true;
                    self.revised = true;
                    self.pending = text;
                    self.fail("Final text revises words already sent. Check the destination before copying the revised transcript.")
                }
            }
            Recognition::Finished => {
                diagnostic!(
                    "event=finished session={} pending={} sent={}",
                    self.id,
                    self.pending.chars().count(),
                    self.sent.chars().count()
                );
                self.partial.clear();
                if !self.has_words() {
                    self.fail("No speech detected. Check the default microphone and try again.")
                } else {
                    self.settle()
                }
            }
            Recognition::Failed(reason) => self.fail(reason),
        }
    }
    pub fn settle(&mut self) {
        self.phase = if self.pending.is_empty() {
            self.armed = false;
            Phase::Sent
        } else if self.armed {
            Phase::Waiting
        } else {
            Phase::Review
        }
    }
    pub fn delivered(&mut self) {
        self.sent.push_str(&self.pending);
        self.pending.clear();
        if !self.capturing() {
            self.settle()
        }
    }
    pub fn ready_to_send(&self) -> bool {
        self.armed
            && !matches!(self.phase, Phase::Pausing | Phase::Paused | Phase::Resuming)
            && (self.insertion == Insertion::Live || self.phase == Phase::Waiting)
            && !self.pending.is_empty()
            && !self.uncertain
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use Recognition::*;
    #[test]
    fn pause_retains_words_and_stop_wins_over_late_events() {
        let mut s = Session::new(1, Insertion::Live);
        s.event(Started);
        s.pause();
        s.event(Commit("first".into()));
        s.event(Partial(" part".into()));
        s.event(Paused);
        assert_eq!(s.phase, Phase::Paused);
        assert!(!s.ready_to_send());
        s.resume();
        s.event(Started);
        assert!(s.ready_to_send());
        assert_eq!(s.partial, " part");
        s.delivered();
        s.pause();
        s.stop(true);
        s.event(Paused);
        s.resume();
        assert_eq!(s.phase, Phase::Finishing);
        assert!(!s.control.wait_for_resume());
        s.event(Commit(" second".into()));
        s.event(Finished);
        assert_eq!(s.sent, "first");
        assert_eq!(s.pending, " second");
        assert_eq!(s.phase, Phase::Waiting);
    }
    #[test]
    fn repeated_runs_are_counted_in_characters() {
        assert!(!repeated("abcabcabcabcabcabc"));
        assert!(!repeated(&"я".repeat(11)));
        assert!(repeated(&format!("start{}end", "я".repeat(12))));
    }
    #[test]
    fn old_preferences_get_idle_defaults() {
        let settings: Settings =
            serde_json::from_str(r#"{"preview":"off","language":"uk"}"#).unwrap();
        assert!(settings.fade_idle);
        assert!(settings.speech_indicator);
        let legacy: Settings = serde_json::from_str(r#"{"preview":"rolling"}"#).unwrap();
        assert!(legacy.speech_indicator && matches!(legacy.preview, Preview::Off));
        assert_eq!((settings.transparency, settings.fade_delay), (70, 2));
        assert_eq!(settings.language, "uk");
        assert!(matches!(settings.preview, Preview::Off));
    }

    #[test]
    fn insertion_preferences_preserve_manual_review() {
        for (json, mode) in [
            (r#"{}"#, Insertion::Live),
            (r#"{"live":true}"#, Insertion::Live),
            (r#"{"live":false}"#, Insertion::Review),
            (r#"{"insertion":"on-stop"}"#, Insertion::OnStop),
        ] {
            let settings: Settings = serde_json::from_str(json).unwrap();
            assert_eq!(settings.insertion, mode);
            let saved = serde_json::to_string(&settings).unwrap();
            assert_eq!(
                serde_json::from_str::<Settings>(&saved).unwrap().insertion,
                mode
            );
        }
    }
    #[test]
    fn on_stop_holds_until_final_and_delivers_once() {
        let mut s = Session::new(1, Insertion::OnStop);
        s.event(Started);
        s.event(Commit("first".into()));
        assert!(!s.ready_to_send());
        s.stop(true);
        s.event(Commit(" second".into()));
        assert!(!s.ready_to_send());
        s.event(Replace("First second.".into()));
        assert!(!s.ready_to_send());
        s.event(Finished);
        assert!(s.ready_to_send());
        s.delivered();
        assert_eq!(s.sent, "First second.");
        assert!(!s.ready_to_send());
    }
    #[test]
    fn hold_and_review_never_auto_insert() {
        for mode in [Insertion::OnStop, Insertion::Review] {
            let mut s = Session::new(1, mode);
            s.event(Commit("draft".into()));
            s.stop(mode == Insertion::Review);
            s.event(Finished);
            assert_eq!(s.phase, Phase::Review);
            assert!(!s.ready_to_send());
        }
    }
    #[test]
    fn silence_cannot_authorize_submission() {
        let mut s = Session::new(1, Insertion::Live);
        s.event(Started);
        assert!(!s.has_words());
        s.event(Partial("  ".into()));
        assert!(!s.has_words());
        s.event(Partial("maybe".into()));
        assert!(s.has_words());
        s.stop(false);
        s.event(Finished);
        assert_eq!(s.phase, Phase::Error);
        assert!(!s.has_words());
        assert!(!s.ready_to_send());
    }
    #[test]
    fn provisional_and_flush() {
        let mut s = Session::new(1, Insertion::Live);
        s.event(Started);
        s.event(Partial("wrong".into()));
        assert!(!s.ready_to_send());
        s.event(Commit("你好".into()));
        s.delivered();
        s.event(Partial(" test".into()));
        s.stop(false);
        s.event(Commit(" café".into()));
        s.event(Finished);
        assert_eq!(
            (&*s.sent, &*s.pending, s.phase),
            ("你好", " café", Phase::Review)
        );
        assert!(!s.ready_to_send());
    }
    #[test]
    fn wait_then_deliver_once() {
        let mut s = Session::new(4, Insertion::Live);
        s.event(Commit("A".into()));
        s.stop(true);
        s.event(Commit(" B".into()));
        s.event(Finished);
        assert_eq!(s.phase, Phase::Waiting);
        assert!(s.ready_to_send());
        s.delivered();
        s.event(Commit(" B".into()));
        s.event(Finished);
        assert_eq!(s.sent, "A B");
        assert_eq!(s.phase, Phase::Sent);
        assert!(!s.ready_to_send());
    }
    #[test]
    fn cancellation_and_replacement() {
        let mut s = Session::new(1, Insertion::Live);
        s.event(Commit("one".into()));
        s.delivered();
        s.event(Replace("two".into()));
        assert!(s.uncertain && !s.ready_to_send());
        s.event(Finished);
        assert_eq!(s.phase, Phase::Error);
        let mut next = Session::new(2, Insertion::Live);
        next.control.cancel();
        next.event(Commit("late".into()));
        assert!(next.pending.is_empty());
    }
}
