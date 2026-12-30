use crate::packs::Language;
use crate::session::{Control, Recognition};
use std::{
    io::{self, Read},
    os::fd::AsRawFd,
    path::PathBuf,
    process::{Child, Command, Stdio},
    sync::{
        Arc,
        atomic::{AtomicU8, Ordering},
        mpsc::{self, SyncSender},
    },
    thread,
    time::{Duration, Instant},
};
use tinyasr::{Event, Models, Options, Session, Word};

// Only the loudest block since the last display update matters. This never
// occupies the recognition queue or blocks audio capture on the UI.
#[derive(Clone, Default)]
pub struct Meter(Arc<AtomicU8>);

impl Meter {
    fn observe(&self, samples: &[f32]) {
        if samples.is_empty() {
            return;
        }
        let power = samples.iter().map(|x| x * x).sum::<f32>() / samples.len() as f32;
        // Compress -60 to -12 dBFS into the useful range of a tiny display.
        let level = ((10.0 * power.log10() + 60.0) / 48.0).clamp(0.0, 1.0);
        self.0
            .fetch_max((level * 100.0).round() as u8, Ordering::Relaxed);
    }

    pub fn take(&self) -> u8 {
        self.0.swap(0, Ordering::Relaxed)
    }
}

pub struct Request {
    pub meter: Option<Meter>,
    pub language: Language,
    pub control: Control,
    pub events: SyncSender<Recognition>,
}

// The worker owns the models throughout its lifetime. No borrowed Session crosses threads.
pub fn worker(folder: PathBuf) -> Result<SyncSender<Request>, String> {
    let (tx, rx) = mpsc::sync_channel::<Request>(1);
    let (ready, start) = mpsc::channel();
    thread::spawn(move || {
        let load = |id: &str| {
            let mut models = Models::load_file(
                folder.join(format!("{id}.tzf")),
                folder.join("silero_vad.onnx"),
            )
            .map_err(|_| "TinyASR model loading failed. Verify the installation.")?;
            models.set_threads(2);
            Ok::<_, &'static str>(models)
        };
        let mut current = String::from("en-ru-uk");
        let Ok(mut models) = load(&current) else {
            return;
        };
        if ready.send(()).is_err() {
            return;
        }
        for request in rx {
            if request.control.cancelled() {
                continue;
            }
            // A change applies at the next recording boundary, never mid-sentence.
            let result = (|| {
                if current != request.language.pack {
                    models = load(&request.language.pack)?;
                    current.clone_from(&request.language.pack);
                }
                if request.control.cancelled() || request.control.stopping() {
                    return Ok(());
                }
                capture(&models, &request)
            })();
            if !request.control.cancelled() {
                let _ = request.events.send(match result {
                    Ok(()) => Recognition::Finished,
                    Err(e) => Recognition::Failed(e),
                });
            }
        }
    });
    start
        .recv()
        .map_err(|_| "TinyASR model loading failed. Verify the installation.")?;
    Ok(tx)
}
fn words(mut has_prefix: bool, groups: impl Iterator<Item = Word>) -> String {
    let mut text = String::new();
    for word in groups {
        if has_prefix && !word.join {
            text.push(' ')
        }
        text.push_str(&word.text);
        has_prefix = true;
    }
    text
}
struct Microphone(Child);
impl Drop for Microphone {
    fn drop(&mut self) {
        let _ = self.0.kill();
        let _ = self.0.wait();
    }
}
const MIC: &str = "Capture stopped unexpectedly. Check the system microphone and PipeWire.";
fn capture(models: &Models, req: &Request) -> Result<(), &'static str> {
    let start = Instant::now();
    let mut session = Session::new(
        models,
        &req.language.value,
        Options {
            beam: 4,
            clock: Some(Box::new(move || start.elapsed().as_secs_f64())),
            ..Default::default()
        },
    )
    .map_err(|_| "Unsupported language for this model.")?;
    let mut has_prefix = false;
    let mut handle = |event| {
        let update = match event {
            Event::Commit(w) => {
                let delta = words(has_prefix, w.into_iter());
                has_prefix |= !delta.is_empty();
                Recognition::Commit(delta)
            }
            Event::Partial { open, tail } => {
                Recognition::Partial(words(has_prefix, open.into_iter().chain(tail)))
            }
            Event::Replace(w) => Recognition::Replace(words(false, w.into_iter())),
            Event::Eou { .. } => return Ok(()),
        };
        req.events.send(update).map_err(|_| MIC)
    };
    // Each resume opens a fresh PipeWire stream. Keep the same TinyASR
    // session and word prefix until Stop so a pause cannot repeat a segment.
    loop {
        record(req, |block| {
            for event in session.push(block) {
                handle(event)?;
            }
            Ok(())
        })?;
        if !req.control.paused() {
            break;
        }
        if let Some(meter) = &req.meter {
            meter.take();
        }
        req.events.send(Recognition::Paused).map_err(|_| MIC)?;
        if !req.control.wait_for_resume() {
            break;
        }
    }
    if !req.control.cancelled() {
        for event in session.finish() {
            handle(event)?;
        }
    }
    Ok(())
}

fn record(
    req: &Request,
    mut push: impl FnMut(&[f32]) -> Result<(), &'static str>,
) -> Result<(), &'static str> {
    let start = Instant::now();
    let mut mic = Microphone(
        Command::new("pw-record")
            .args([
                "--raw",
                "--rate",
                "16000",
                "--channels",
                "1",
                "--latency",
                "40ms",
                "--format",
                "s16",
                "-",
            ])
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .spawn()
            .map_err(|_| MIC)?,
    );
    let mut pipe = mic.0.stdout.take().unwrap();
    let mut stopping = None;
    let mut last_data = start;
    let mut started = false;
    let mut buffer = [0u8; 1280];
    let mut spare = 0;
    loop {
        if req.control.cancelled() {
            return Ok(());
        }
        if req.control.stopping() && stopping.is_none() {
            // Signal only this owned, unreaped child. Drain its remaining PCM before finish.
            unsafe {
                libc::kill(mic.0.id() as i32, libc::SIGTERM);
            }
            stopping = Some(Instant::now());
        }
        if stopping.is_some_and(|t| t.elapsed() > Duration::from_secs(3))
            || last_data.elapsed() > Duration::from_secs(5)
        {
            return Err(MIC);
        }
        let mut fd = libc::pollfd {
            fd: pipe.as_raw_fd(),
            events: libc::POLLIN,
            revents: 0,
        };
        // poll gets a live descriptor and a single writable pollfd.
        let n = unsafe { libc::poll(&mut fd, 1, 25) };
        if n == 0 {
            continue;
        }
        if n < 0 {
            if io::Error::last_os_error().kind() == io::ErrorKind::Interrupted {
                continue;
            }
            return Err(MIC);
        }
        let n = pipe.read(&mut buffer[spare..]).map_err(|_| MIC)?;
        if n == 0 {
            if stopping.is_none() || spare != 0 {
                return Err(MIC);
            }
            break;
        }
        last_data = Instant::now();
        if !started {
            req.events.send(Recognition::Started).map_err(|_| MIC)?;
            started = true
        }
        let total = n + spare;
        let mut samples = [0.0; 640];
        for (sample, pair) in samples.iter_mut().zip(buffer[..total].chunks_exact(2)) {
            *sample = i16::from_le_bytes([pair[0], pair[1]]) as f32 / 32768.;
        }
        spare = total % 2;
        if spare != 0 {
            buffer[0] = buffer[total - 1]
        }
        let block = &samples[..total / 2];
        if let Some(meter) = &req.meter {
            meter.observe(block);
        }
        push(block)?;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::Meter;

    #[test]
    fn meter_tracks_audio_and_resets_between_frames() {
        let meter = Meter::default();
        meter.observe(&[]);
        meter.observe(&[0.0, 0.0]);
        assert_eq!(meter.take(), 0);
        meter.observe(&[-0.01, 0.01]);
        let quiet = meter.take();
        meter.observe(&[0.1, -0.1]);
        meter.observe(&[0.0]);
        let loud = meter.take();
        assert!(0 < quiet && quiet < loud && loud < 100);
        assert_eq!(meter.take(), 0);
        meter.observe(&[-1.0, 1.0]);
        assert_eq!(meter.take(), 100);
    }
}
