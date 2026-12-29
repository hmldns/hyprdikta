mod audio;
mod session;
mod target;

use serde::{Deserialize, Serialize};
use session::{Phase, Session, Settings};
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
#[derive(Deserialize)]
#[serde(rename_all = "kebab-case")]
enum Action {
    Start,
    Stop,
    StopOnly,
    StopEnter,
    Review,
    Cancel,
    Insert,
    GoTo,
    Check,
    Configure,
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
    notice: String,
}
impl State {
    fn snapshot(&mut self, stream: &mut UnixStream) -> io::Result<()> {
        self.sequence += 1;
        let mut data = serde_json::to_vec(self)?;
        data.push(b'\n');
        stream.write_all(&data)
    }
    fn refresh(&mut self, manual: bool) {
        let Some(target) = &self.target else { return };
        if matches!(self.location, Location::Closed | Location::Blocked) {
            return;
        }
        self.location = target.location();
        let s = &mut self.session;
        if matches!(self.location, Location::Closed | Location::Blocked) {
            s.fail("Destination closed or blocked. Review the unsent text here.");
            return;
        }
        if self.location != Location::Here || !(manual || s.ready_to_send()) {
            return;
        }
        if s.uncertain || s.pending.is_empty() {
            return;
        }
        if !target::printable(&s.pending) {
            s.fail("Unsafe control characters. Review the text instead.");
        } else if target::type_once(&s.pending) {
            s.delivered()
        } else {
            s.uncertain = true;
            s.fail("Delivery could not be confirmed. Inspect the destination before copying.")
        }
    }
}

fn save(path: &Path, prefs: Settings) -> io::Result<()> {
    let tmp = path.with_extension("json.tmp");
    let mut out = File::options()
        .create(true)
        .truncate(true)
        .write(true)
        .mode(0o600)
        .open(&tmp)?;
    serde_json::to_writer_pretty(&mut out, &prefs)?;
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
    enter: Option<target::EnterGuard>,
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
            return;
        }
        state.request = cmd.request;
        match cmd.action {
            Action::Configure => {
                if let Some(prefs) = cmd.settings {
                    if save(&self.preferences, prefs).is_ok() {
                        state.settings = prefs;
                        state.notice.clear()
                    } else {
                        state.notice =
                            "Unable to save settings. Check the configuration directory.".into()
                    }
                }
            }
            Action::Start if matches!(s.phase, Phase::Idle | Phase::Sent) => {
                *s = Session::new(s.id + 1, false);
                state.target = None;
                state.location = Location::Unavailable;
                let target = match Target::bind() {
                    Ok(t) => t,
                    Err(error) => {
                        s.fail(error);
                        return;
                    }
                };
                s.armed = target.terminal && state.settings.live;
                state.target = Some(target);
                state.location = Location::Here;
                let (tx, rx) = mpsc::sync_channel(64);
                self.events = Some(rx);
                self.meter = cmd.meter.then(audio::Meter::default);
                if self
                    .worker
                    .try_send(audio::Request {
                        meter: self.meter.clone(),
                        language: state.settings.language,
                        control: s.control.clone(),
                        events: tx,
                    })
                    .is_err()
                {
                    s.fail("The recognizer is unavailable. Cancel and retry.")
                }
            }
            Action::StopEnter
                if s.phase == Phase::Recording && s.armed && state.location == Location::Here =>
            {
                let Some(t) = state.target.as_ref().filter(|t| t.terminal) else {
                    return;
                };
                let guard = target::EnterGuard::watch();
                state.location = t.location();
                if state.location != Location::Here {
                    return;
                }
                // Hold the final suffix until recognition has finished successfully.
                s.stop(false);
                self.enter = guard;
                if self.enter.is_none() {
                    s.fail("Cannot verify focus. Enter was skipped. Check the original prompt.");
                }
            }
            Action::Stop | Action::StopOnly => {
                self.enter = None;
                s.stop(matches!(cmd.action, Action::Stop))
            }
            Action::Cancel => {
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
            Action::Check if s.capturing() || matches!(s.phase, Phase::Review | Phase::Waiting) => {
                state.refresh(false)
            }
            _ => (),
        }
    }
    fn finish_enter(&mut self) {
        let Some(guard) = self.enter.take() else {
            return;
        };
        let state = &mut self.state;
        let s = &state.session;
        if !matches!(s.phase, Phase::Sent | Phase::Review) || s.uncertain {
            return;
        }
        if s.pending.trim().is_empty() && s.sent.trim().is_empty() {
            state.session.fail("No words to submit. Enter was skipped.");
            return;
        }
        state.refresh(true);
        if state.session.phase != Phase::Sent || !state.session.pending.is_empty() {
            if state.session.phase == Phase::Review {
                state.session.error =
                    "Focus changed. Review remaining words. Enter was skipped.".into();
            }
            return;
        }
        if let Some(t) = &state.target {
            if let Err(reason) = guard.submit(t) {
                state.session.fail(reason)
            }
        }
    }

    fn run(&mut self, mut stream: UnixStream) -> io::Result<()> {
        stream.set_write_timeout(Some(Duration::from_secs(2)))?;
        let commands = commands(stream.try_clone()?);
        self.state.snapshot(&mut stream)?;
        let mut checked = Instant::now();
        let mut metered = Instant::now();
        loop {
            use mpsc::RecvTimeoutError::*;
            let busy = self.events.is_some() || self.state.session.phase == Phase::Waiting;
            let timeout = if busy {
                Duration::from_millis(15)
            } else {
                Duration::from_secs(3600)
            };
            match commands.recv_timeout(timeout) {
                Ok(cmd) => {
                    self.handle(cmd);
                    self.state.snapshot(&mut stream)?;
                    continue;
                }
                Err(Disconnected) => return Ok(()),
                Err(Timeout) => (),
            }
            if let Some(events) = &self.events {
                match events.try_recv() {
                    Ok(event) => {
                        let s = &mut self.state.session;
                        s.event(event);
                        if !s.capturing() {
                            self.events = None;
                            self.finish_enter();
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
    let worker = audio::worker(model_dir)?;
    let server = UnixListener::bind(&path)?;
    fs::set_permissions(&path, Permissions::from_mode(0o600))?;
    // One UI owns the socket and the microphone. A new connection starts empty.
    for incoming in server.incoming() {
        let Ok(stream) = incoming else { continue };
        let (settings, notice) = match fs::read(&preferences) {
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
        let state = State {
            version: VERSION,
            sequence: 0,
            request: 0,
            session: Session::default(),
            target: None,
            location: Location::Unavailable,
            settings,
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
        let _ = controller.run(stream);
    }
    Ok(())
}
