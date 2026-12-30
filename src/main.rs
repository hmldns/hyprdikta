// systemd timestamps stderr. Diagnostics must never include IPC payloads,
// window data, helper output, audio or transcript fragments.
macro_rules! diagnostic {
    ($($arg:tt)*) => {{
        use std::io::Write as _;
        let _ = writeln!(std::io::stderr().lock(), $($arg)*);
    }};
}

mod audio;
mod focus;
mod history;
mod packs;
mod session;
mod target;

use serde::{Deserialize, Serialize};
use session::{Insertion, Phase, Session, Settings};
use std::{
    env,
    fs::{self, File, Permissions},
    io::{self, BufRead, BufReader, Read, Write},
    os::unix::{
        fs::{OpenOptionsExt, PermissionsExt},
        net::{UnixListener, UnixStream},
    },
    path::{Path, PathBuf},
    sync::mpsc::{self, Receiver, SyncSender},
    thread,
    time::{Duration, Instant},
};
use target::{Location, Target};

const VERSION: u8 = 1;
// Some terminal editors interpret an immediate Return as a pasted newline.
// Start this interval only after the last text helper has exited successfully.
const ENTER_GAP: Duration = Duration::from_millis(200);
#[derive(Debug, Deserialize)]
#[serde(rename_all = "kebab-case")]
enum Action {
    Start,
    Pause,
    Resume,
    Stop,
    StopOnly,
    StopEnter,
    Review,
    Cancel,
    Insert,
    GoTo,
    Check,
    Configure,
    History,
}
#[derive(Deserialize)]
struct Command {
    version: u8,
    id: u64,
    request: u64,
    action: Action,
    #[serde(default)]
    meter: bool,
    settings: Option<Settings>,
    history: Option<history::Request>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct State {
    version: u8,
    sequence: u64,
    request: u64,
    session: Session,
    target: Option<Target>,
    location: Location,
    settings: Settings,
    #[serde(skip)]
    languages: Vec<packs::Language>,
    notice: String,
    #[serde(skip)]
    store: history::History,
    #[serde(skip_serializing_if = "Option::is_none")]
    history: Option<serde_json::Value>,
    history_failed: bool,
}
impl Location {
    fn update(&mut self, id: u64, next: Self) {
        if next != *self {
            diagnostic!("event=focus session={id} from={self:?} to={next:?}");
            *self = next;
        }
    }
}

impl State {
    fn snapshot(&mut self, stream: &mut UnixStream) -> io::Result<()> {
        self.store.checkpoint(&self.session, false);
        if matches!(self.session.phase, Phase::Sent | Phase::Error) {
            self.store.finish();
        }
        self.history_failed = self.store.failed;
        self.sequence += 1;
        // Send choices once per connection, never on each partial transcript.
        #[derive(Serialize)]
        struct Snapshot<'a> {
            #[serde(flatten)]
            state: &'a State,
            #[serde(skip_serializing_if = "Option::is_none")]
            languages: Option<&'a [packs::Language]>,
        }
        let mut data = serde_json::to_vec(&Snapshot {
            state: self,
            languages: (self.sequence == 1).then_some(&self.languages),
        })?;
        self.history = None;
        data.push(b'\n');
        stream.write_all(&data)
    }
    fn refresh(&mut self, manual: bool) {
        let Some(target) = &self.target else { return };
        if matches!(self.location, Location::Closed | Location::Blocked) {
            return;
        }
        // Subscribe before checking identity so a change during either the
        // query or the write cannot be mistaken for confirmed delivery.
        let writing = manual || self.session.ready_to_send();
        let guard = if writing && !self.session.pending.is_empty() {
            target::FocusGuard::watch(&target.address)
        } else {
            None
        };
        // Persist confirmed words before invoking the external typing helper.
        if writing && !self.session.pending.is_empty() {
            self.store.checkpoint(&self.session, false);
        }
        self.location.update(self.session.id, target.location());
        let s = &mut self.session;
        if matches!(self.location, Location::Closed | Location::Blocked) {
            s.fail("Destination closed or blocked. Review the unsent text here.");
            return;
        }
        if self.location != Location::Here || !writing {
            return;
        }
        if s.uncertain || s.pending.is_empty() {
            return;
        }
        if !target::printable(&s.pending) {
            s.fail("Unsafe control characters. Review the text instead.");
        } else if let Some(guard) = guard {
            let start = Instant::now();
            diagnostic!(
                "event=type_start session={} manual={manual} chars={} repeated={}",
                s.id,
                s.pending.chars().count(),
                session::repeated(&s.pending)
            );
            let result = guard.type_once(&s.pending);
            diagnostic!(
                "event=type_end session={} ok={} elapsed_ms={}",
                s.id,
                result == target::Delivery::Sent,
                start.elapsed().as_millis()
            );
            match result {
                target::Delivery::Sent => s.delivered(),
                target::Delivery::Held => {
                    // No helper started. Live may retry after a fresh identity check.
                    diagnostic!("event=held session={} reason=preflight", s.id);
                    self.location.update(s.id, target.location());
                }
                target::Delivery::Uncertain(reason) => {
                    s.uncertain = true;
                    s.fail(reason);
                    self.location.update(self.session.id, target.location());
                }
            }
        } else {
            s.fail("Cannot monitor focus. No text or Enter was sent.")
        }
    }
}

fn save(path: &Path, prefs: &Settings) -> io::Result<()> {
    let tmp = path.with_extension("json.tmp");
    let mut out = File::options()
        .create(true)
        .truncate(true)
        .write(true)
        .mode(0o600)
        .open(&tmp)?;
    serde_json::to_writer_pretty(&mut out, prefs)?;
    out.flush()?;
    fs::rename(tmp, path)
}

fn commands(stream: UnixStream) -> Receiver<Command> {
    let (tx, rx) = mpsc::sync_channel(16);
    thread::spawn(move || {
        let mut reader = BufReader::new(stream);
        loop {
            let mut line = String::new();
            if reader.by_ref().take(16384).read_line(&mut line).is_err() || !line.ends_with('\n') {
                break;
            }
            let Ok(cmd) = serde_json::from_str::<Command>(&line) else {
                break;
            };
            if cmd.version != VERSION || tx.send(cmd).is_err() {
                break;
            }
        }
    });
    rx
}

struct Controller {
    state: State,
    worker: SyncSender<audio::Request>,
    events: Option<Receiver<session::Recognition>>,
    meter: Option<audio::Meter>,
    preferences: PathBuf,
    enter: Option<target::FocusGuard>,
}
impl Drop for Controller {
    fn drop(&mut self) {
        self.state.session.control.cancel()
    }
}
impl Controller {
    fn handle(&mut self, cmd: Command) {
        let state = &mut self.state;
        let s = &mut state.session;
        if cmd.request <= state.request || cmd.id != s.id {
            diagnostic!(
                "event=stale_request session={} action={:?}",
                s.id,
                cmd.action
            );
            return;
        }
        state.request = cmd.request;
        if !matches!(cmd.action, Action::Check | Action::Start) {
            diagnostic!(
                "event=command session={} action={:?} phase={:?}",
                s.id,
                cmd.action,
                s.phase
            );
        }
        match cmd.action {
            Action::History => {
                if let Some(req) = cmd.history {
                    let idle = matches!(s.phase, Phase::Idle | Phase::Sent);
                    state.history = Some(state.store.request(req, cmd.request, idle));
                }
            }
            Action::Configure => {
                if let Some(prefs) = cmd.settings {
                    if !matches!(prefs.history_days, 1 | 3 | 7 | 30) {
                        state.notice = "Select a valid history duration.".into();
                    } else if !state.languages.iter().any(|l| l.value == prefs.language) {
                        state.notice = "Choose an installed recognition language.".into();
                    } else if let Err(error) = save(&self.preferences, &prefs) {
                        diagnostic!("event=settings_failed kind={:?}", error.kind());
                        state.notice =
                            "Unable to save settings. Check the configuration directory.".into()
                    } else {
                        if prefs.history_days != state.settings.history_days {
                            state.store.retain(prefs.history_days);
                        }
                        state.settings = prefs;
                        state.notice.clear()
                    }
                }
            }
            Action::Start if matches!(s.phase, Phase::Idle | Phase::Sent) => {
                state.store.begin(state.settings.save_history);
                let id = s.id + 1;
                diagnostic!("event=start session={id}");
                state.target = None;
                state.location = Location::Unavailable;
                let Some(language) = state
                    .languages
                    .iter()
                    .find(|l| l.value == state.settings.language)
                else {
                    *s = Session::new(id, Insertion::Review);
                    s.fail("Choose an installed language in Settings.");
                    return;
                };
                let target = match Target::bind() {
                    Ok(t) => t,
                    Err(error) => {
                        *s = Session::new(id, Insertion::Review);
                        s.fail(error);
                        return;
                    }
                };
                let insertion = if target.terminal {
                    state.settings.insertion
                } else {
                    Insertion::Review
                };
                *s = Session::new(id, insertion);
                diagnostic!(
                    "event=bound session={} terminal={} insertion={:?}",
                    s.id,
                    target.terminal,
                    insertion
                );
                state.target = Some(target);
                state.location = Location::Here;
                let (tx, rx) = mpsc::sync_channel(64);
                self.events = Some(rx);
                self.meter = cmd.meter.then(audio::Meter::default);
                if self
                    .worker
                    .try_send(audio::Request {
                        meter: self.meter.clone(),
                        language: language.clone(),
                        control: s.control.clone(),
                        events: tx,
                    })
                    .is_err()
                {
                    s.fail("The recognizer is unavailable. Cancel and retry.")
                }
            }
            Action::Pause => s.pause(),
            Action::Resume => s.resume(),
            Action::StopEnter
                if matches!(s.phase, Phase::Recording | Phase::Paused)
                    && s.armed
                    && s.has_words() =>
            {
                let Some(t) = state.target.as_ref().filter(|t| t.terminal) else {
                    return;
                };
                let was_here = state.location == Location::Here;
                let guard = target::FocusGuard::watch(&t.address);
                state.location.update(s.id, t.location());
                if !was_here || state.location != Location::Here {
                    diagnostic!(
                        "event=enter_skipped session={} reason=focus location={:?}",
                        s.id,
                        state.location
                    );
                    s.error = "Enter skipped because focus changed.".into();
                    return;
                }
                s.error.clear();
                // Hold the final suffix until recognition has finished successfully.
                s.stop(false);
                self.enter = guard;
                if self.enter.is_none() {
                    s.fail("Cannot verify focus. Enter was skipped. Check the original prompt.");
                }
            }
            Action::Stop | Action::StopOnly => {
                self.enter = None;
                if s.phase == Phase::Submitting {
                    s.settle();
                } else {
                    s.stop(matches!(cmd.action, Action::Stop))
                }
            }
            Action::Cancel => {
                state.store.checkpoint(s, true);
                state.store.finish();
                self.enter = None;
                s.control.cancel();
                self.events = None;
                *s = Session {
                    id: s.id + 1,
                    ..Default::default()
                };
                state.target = None;
                state.location = Location::Unavailable;
            }
            Action::Review if s.phase == Phase::Waiting => {
                s.armed = false;
                s.settle()
            }
            Action::Insert if s.phase == Phase::Review => state.refresh(true),
            Action::GoTo => {
                if let Some(t) = &state.target {
                    t.navigate()
                }
                state.refresh(false)
            }
            Action::Check if s.phase == Phase::Error => {
                // Keep the return affordance accurate without retrying the
                // failed write or replacing its explanation.
                if let Some(target) = &state.target {
                    state.location.update(state.session.id, target.location());
                }
            }
            Action::Check if s.capturing() || matches!(s.phase, Phase::Review | Phase::Waiting) => {
                state.refresh(false)
            }
            _ => (),
        }
    }
    fn finish_text(&mut self) {
        let Some(guard) = self.enter.take() else {
            return;
        };
        let state = &mut self.state;
        let s = &state.session;
        if !matches!(s.phase, Phase::Sent | Phase::Review) || s.uncertain {
            if s.phase == Phase::Error {
                state.session.error = format!("Enter skipped — {}", s.error);
            }
            return;
        }
        if s.pending.trim().is_empty() && s.sent.trim().is_empty() {
            state.session.fail("No words to submit. Enter was skipped.");
            return;
        }
        state.refresh(true);
        if state.session.phase != Phase::Sent || !state.session.pending.is_empty() {
            if state.session.phase == Phase::Error {
                state.session.error = format!("Enter skipped — {}", state.session.error);
            } else if state.session.phase == Phase::Review {
                diagnostic!(
                    "event=enter_skipped session={} reason=pending location={:?}",
                    state.session.id,
                    state.location
                );
                state.session.error =
                    "Enter skipped because focus changed. Review the remaining words.".into();
            }
            return;
        }
        if state.location != Location::Here {
            state
                .session
                .fail("Enter skipped because focus changed. Check the original prompt.");
            return;
        }
        self.enter = Some(guard);
        state.session.phase = Phase::Submitting;
    }

    fn submit_once(&mut self) {
        let state = &mut self.state;
        let result = match (self.enter.take(), &state.target) {
            (Some(guard), Some(target)) => guard.submit(target),
            _ => Err("Enter skipped because the destination could not be verified."),
        };
        diagnostic!(
            "event=enter session={} ok={}",
            state.session.id,
            result.is_ok()
        );
        match result {
            Ok(()) => {
                state.session.submitted = true;
                state.session.settle()
            }
            Err(reason) => {
                if let Some(target) = &state.target {
                    state.location.update(state.session.id, target.location());
                }
                state.session.fail(reason);
            }
        }
    }

    fn run(&mut self, mut stream: UnixStream) -> io::Result<()> {
        stream.set_write_timeout(Some(Duration::from_secs(2)))?;
        let commands = commands(stream.try_clone()?);
        self.state.snapshot(&mut stream)?;
        let mut checked = Instant::now();
        let mut metered = Instant::now();
        let mut cleanup = Instant::now();
        let mut submit_at = Instant::now();
        loop {
            use mpsc::RecvTimeoutError::*;
            if cleanup.elapsed() >= Duration::from_secs(60) {
                self.state.store.maintenance();
                cleanup = Instant::now();
            }
            let busy = (self.events.is_some() && self.state.session.phase != Phase::Paused)
                || self.state.session.phase == Phase::Waiting;
            // Keep receiving Cancel, Stop and disconnects during the gap.
            let submitting = self.state.session.phase == Phase::Submitting;
            let timeout = if submitting {
                submit_at.saturating_duration_since(Instant::now())
            } else if busy {
                Duration::from_millis(15)
            } else {
                Duration::from_secs(60)
            };
            match commands.recv_timeout(timeout) {
                Ok(cmd) => {
                    self.handle(cmd);
                    self.state.snapshot(&mut stream)?;
                    continue;
                }
                Err(Disconnected) => return Ok(()),
                Err(Timeout) if submitting => {
                    self.submit_once();
                    self.state.snapshot(&mut stream)?;
                    continue;
                }
                Err(Timeout) => (),
            }
            if let Some(events) = &self.events {
                match events.try_recv() {
                    Ok(event) => {
                        let s = &mut self.state.session;
                        s.event(event);
                        if !s.capturing() {
                            self.events = None;
                            self.finish_text();
                            if self.state.session.phase == Phase::Submitting {
                                submit_at = Instant::now() + ENTER_GAP;
                            }
                        }
                        if self.state.session.ready_to_send() {
                            self.state.refresh(false);
                            checked = Instant::now()
                        }
                        self.state.snapshot(&mut stream)?;
                    }
                    Err(mpsc::TryRecvError::Disconnected) => {
                        if self.state.session.capturing() {
                            self.state
                                .session
                                .fail("Recognizer stopped. Check the audio service.")
                        }
                        self.events = None;
                        self.enter = None;
                        self.state.snapshot(&mut stream)?;
                    }
                    _ => (),
                }
            }
            // Optional display samples are independent of transcript sequence numbers.
            if let Some(meter) = &self.meter
                && self.state.session.phase == Phase::Recording
                && metered.elapsed() >= Duration::from_millis(80)
            {
                let frame = serde_json::json!({
                    "version": VERSION, "id": self.state.session.id, "level": meter.take()
                });
                stream.write_all(format!("{frame}\n").as_bytes())?;
                metered = Instant::now();
            }
            if self.state.session.ready_to_send() && checked.elapsed() >= Duration::from_millis(300)
            {
                let old = self.state.location;
                self.state.refresh(false);
                checked = Instant::now();
                if self.state.location != old || !self.state.session.ready_to_send() {
                    self.state.snapshot(&mut stream)?
                }
            }
        }
    }
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let model_dir = PathBuf::from(env::args_os().nth(1).ok_or("Expected model directory")?);
    let dir = PathBuf::from(env::var("XDG_RUNTIME_DIR")?).join("hyprdikta");
    fs::create_dir_all(&dir)?;
    fs::set_permissions(&dir, Permissions::from_mode(0o700))?;
    let lock = File::create(dir.join("service.lock"))?;
    lock.try_lock()?;
    let path = dir.join("v1.sock");
    if path.exists() {
        fs::remove_file(&path)?
    }
    let config = env::var_os("XDG_CONFIG_HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from(env::var_os("HOME").unwrap()).join(".config"))
        .join("hyprdikta");
    fs::create_dir_all(&config)?;
    let preferences = config.join("settings.json");
    let history_dir = env::var_os("XDG_STATE_HOME")
        .map(PathBuf::from)
        .filter(|p| p.is_absolute())
        .unwrap_or_else(|| PathBuf::from(env::var_os("HOME").unwrap()).join(".local/state"))
        .join("hyprdikta");
    let languages = packs::installed(&model_dir);
    let worker = audio::worker(model_dir)?;
    let server = UnixListener::bind(&path)?;
    fs::set_permissions(&path, Permissions::from_mode(0o600))?;
    diagnostic!("event=ready");
    // One UI owns the socket and the microphone. A new connection starts empty.
    for incoming in server.incoming() {
        let Ok(stream) = incoming else { continue };
        let (settings, mut notice) = match fs::read(&preferences) {
            Ok(data) => serde_json::from_slice(&data)
                .map(|s| (s, String::new()))
                .unwrap_or_else(|_| {
                    (
                        Settings::default(),
                        "Invalid settings. Defaults are active.".into(),
                    )
                }),
            Err(_) => (Settings::default(), String::new()),
        };
        if !languages.iter().any(|l| l.value == settings.language) {
            notice = "Saved language unavailable. Choose an installed language.".into();
        }
        let state = State {
            version: VERSION,
            sequence: 0,
            request: 0,
            session: Session::default(),
            target: None,
            location: Location::Unavailable,
            store: history::History::open(&history_dir, settings.history_days),
            history: None,
            history_failed: false,
            settings,
            languages: languages.clone(),
            notice,
        };
        let mut controller = Controller {
            state,
            worker: worker.clone(),
            events: None,
            meter: None,
            preferences: preferences.clone(),
            enter: None,
        };
        diagnostic!("event=connected");
        let result = controller.run(stream);
        let s = &controller.state.session;
        diagnostic!(
            "event=disconnected session={} phase={:?} error={:?}",
            s.id,
            s.phase,
            result.err().map(|e| e.kind())
        );
    }
    Ok(())
}
