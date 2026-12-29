//! Single-process experiment. stdin is mono, signed 16-bit little-endian PCM at 16 kHz.
use std::{
    env,
    io::{self, Read},
    time::Instant,
};
use tinyasr::{Event, Models, Options, SAMPLE_RATE, Session, Transcription, Word};

fn append(text: &mut String, words: Vec<Word>) {
    for word in words {
        if !text.is_empty() && !word.join {
            text.push(' ');
        }
        text.push_str(&word.text);
    }
}

fn event(text: &mut String, e: Event) {
    match e {
        Event::Commit(words) => {
            append(text, words);
            if env::var_os("HYPRDIKTA_COMMITS").is_some() {
                eprintln!("commit  {text}");
            }
        }
        Event::Replace(words) => {
            text.clear();
            append(text, words);
        }
        Event::Partial { open, tail } => {
            let mut draft = text.clone();
            append(&mut draft, open);
            append(&mut draft, tail);
            if !draft.is_empty() {
                eprintln!("draft  {draft}");
            }
        }
        Event::Eou { at, p } => eprintln!("pause {at:.2}s  turn probability {p:.2}"),
    }
}

fn audio(mut input: impl Read, mut push: impl FnMut(&[f32])) -> io::Result<usize> {
    let mut bytes = [0; 640]; // 20 ms
    let mut samples = [0.; 320];
    let mut count = 0;
    loop {
        let mut used = 0;
        while used < bytes.len() {
            let n = input.read(&mut bytes[used..])?;
            if n == 0 {
                break;
            }
            used += n;
        }
        if used % 2 != 0 {
            return Err(io::Error::new(
                io::ErrorKind::UnexpectedEof,
                "truncated PCM",
            ));
        }
        if used == 0 {
            break;
        }
        for (sample, pair) in samples.iter_mut().zip(bytes[..used].chunks_exact(2)) {
            *sample = i16::from_le_bytes([pair[0], pair[1]]) as f32 / 32768.;
        }
        push(&samples[..used / 2]);
        count += used / 2;
    }
    if count == 0 {
        return Err(io::Error::new(io::ErrorKind::UnexpectedEof, "no audio"));
    }
    Ok(count)
}

fn setting(key: &str, default: usize, max: usize) -> Result<usize, String> {
    let value = env::var(key).unwrap_or_else(|_| default.to_string());
    value
        .parse::<usize>()
        .ok()
        .filter(|n| (1..=max).contains(n))
        .ok_or_else(|| format!("{key} must be 1..={max}"))
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let lang = env::var("HYPRDIKTA_LANG").unwrap_or_else(|_| "en".into());
    let threads = setting("THREADS", 1, 16)?;
    let beam = setting("BEAM", 4, 16)?;
    let runs = setting("RUNS", 5, 100)?;
    let hints = env::var("PHRASES").unwrap_or_default();
    let phrases: Vec<_> = hints
        .split('|')
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .collect();
    let start = Instant::now();
    let mut models = Models::load_file("assets/en-ru-uk.tzf", "assets/silero_vad.onnx")?;
    models.set_threads(threads);
    eprintln!(
        "load {:.1} ms   lang={lang} threads={threads} beam={beam}",
        start.elapsed().as_secs_f64() * 1000.
    );
    let input = io::stdin().lock();
    match env::args().nth(1).as_deref() {
        Some("stream") => {
            let mut session = Session::new(
                &models,
                &lang,
                Options {
                    beam,
                    low_cpu: env::var("LOW_CPU").as_deref() == Ok("1"),
                    clock: Some(Box::new(move || start.elapsed().as_secs_f64())),
                    ..Default::default()
                },
            )?;
            session.set_context_phrases(&phrases, 0.);
            let mut text = String::new();
            let mut elapsed = std::time::Duration::ZERO;
            let mut first = None;
            let mut fed = 0;
            audio(input, |chunk| {
                let t = Instant::now();
                fed += chunk.len();
                for e in session.push(chunk) {
                    if matches!(&e,Event::Partial{open,tail} if !open.is_empty() || !tail.is_empty())
                        || matches!(&e,Event::Commit(w) if !w.is_empty())
                    {
                        first.get_or_insert(fed);
                    }
                    event(&mut text, e);
                }
                elapsed += t.elapsed();
            })?;
            let t = Instant::now();
            for e in session.finish() {
                event(&mut text, e);
            }
            eprintln!(
                "first words at {} ms of input, push total {:.1} ms, finish {:.1} ms",
                first.map_or_else(
                    || "n/a".to_string(),
                    |n| (n * 1000 / SAMPLE_RATE as usize).to_string()
                ),
                elapsed.as_secs_f64() * 1000.,
                t.elapsed().as_secs_f64() * 1000.
            );
            println!("{text}");
        }
        Some("bench") => {
            let mut pcm = Vec::new();
            audio(input, |x| pcm.extend_from_slice(x))?;
            let seconds = pcm.len() as f64 / SAMPLE_RATE as f64;
            let mut times = Vec::new();
            let mut baseline = None;
            for i in 0..=runs {
                let t = Instant::now();
                let mut tx = Transcription::new(&models, &lang, beam)?;
                tx.set_context_phrases(&phrases, 0.);
                let mut text = String::new();
                for chunk in pcm.chunks(16000) {
                    tx.push(chunk);
                    for words in tx.by_ref() {
                        append(&mut text, words);
                    }
                }
                tx.finish();
                for words in tx {
                    append(&mut text, words);
                }
                let elapsed = t.elapsed().as_secs_f64();
                if i == 0 {
                    eprintln!("warmup {:.1} ms", elapsed * 1000.);
                    baseline = Some(text);
                } else {
                    if baseline.as_ref() != Some(&text) {
                        return Err("transcript changed between runs".into());
                    }
                    times.push(elapsed);
                }
            }
            times.sort_by(f64::total_cmp);
            let median = (times[(runs - 1) / 2] + times[runs / 2]) / 2.;
            eprintln!(
                "{seconds:.2}s audio  {runs} runs  median {:.1} ms  {:.1}x realtime",
                median * 1000.,
                seconds / median
            );
            println!("{}", baseline.unwrap());
        }
        _ => return Err("expected bench or stream".into()),
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn pcm_boundaries() {
        let input = [0, 128, 0, 0, 255, 127];
        audio(&input[..], |s| assert_eq!(s, [-1., 0., 32767. / 32768.])).unwrap();
        assert!(audio(&input[..5], |_| {}).is_err());
        assert!(audio(&input[..0], |_| {}).is_err());
    }
    #[test]
    fn revisions_do_not_duplicate() {
        let words = |s: &str| {
            vec![Word {
                text: s.into(),
                start: 0.,
                end: 0.,
                join: false,
            }]
        };
        let mut text = String::new();
        event(
            &mut text,
            Event::Partial {
                open: words("draft"),
                tail: vec![],
            },
        );
        assert!(text.is_empty());
        event(&mut text, Event::Commit(words("one")));
        event(&mut text, Event::Commit(words("two")));
        assert_eq!(text, "one two");
        event(&mut text, Event::Replace(words("One, two.")));
        assert_eq!(text, "One, two.");
    }
}
