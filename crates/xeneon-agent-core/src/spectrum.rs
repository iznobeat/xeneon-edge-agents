use std::{
    path::PathBuf,
    process::Stdio,
    sync::{
        Arc, Mutex,
        atomic::{AtomicBool, Ordering},
    },
    time::{Duration, Instant},
};

use tokio::{
    io::{AsyncBufReadExt, BufReader},
    process::Command,
    sync::watch,
    time::{MissedTickBehavior, interval},
};

use crate::model::{SCHEMA_VERSION, ServerMessage};

pub const SPECTRUM_BARS: usize = 112;
const LEASE: Duration = Duration::from_secs(6);
const RETRY_AFTER: Duration = Duration::from_secs(30);

// Runs cava only while a portal keeps asking for it, and fans its frames out
// to every connected portal as `spectrum` messages.
#[derive(Clone)]
pub struct SpectrumHub {
    inner: Arc<Inner>,
}

struct Inner {
    bin: String,
    config_path: PathBuf,
    frames: watch::Sender<Option<String>>,
    lease_until: Mutex<Instant>,
    failed_at: Mutex<Option<Instant>>,
    running: AtomicBool,
}

impl SpectrumHub {
    pub fn new(bin: impl Into<String>, config_path: PathBuf) -> Self {
        let (frames, _) = watch::channel(None);
        Self {
            inner: Arc::new(Inner {
                bin: bin.into(),
                config_path,
                frames,
                lease_until: Mutex::new(Instant::now()),
                failed_at: Mutex::new(None),
                running: AtomicBool::new(false),
            }),
        }
    }

    pub fn subscribe(&self) -> watch::Receiver<Option<String>> {
        self.inner.frames.subscribe()
    }

    pub fn request(&self) {
        *self.inner.lease_until.lock().expect("lease lock") = Instant::now() + LEASE;
        if self
            .inner
            .failed_at
            .lock()
            .expect("failure lock")
            .is_some_and(|at| at.elapsed() < RETRY_AFTER)
        {
            return;
        }
        if self.inner.running.swap(true, Ordering::SeqCst) {
            return;
        }
        let hub = self.clone();
        tokio::spawn(async move {
            if let Err(error) = hub.run().await {
                tracing::warn!(%error, "audio spectrum unavailable");
                *hub.inner.failed_at.lock().expect("failure lock") = Some(Instant::now());
            }
            hub.inner.frames.send_replace(None);
            hub.inner.running.store(false, Ordering::SeqCst);
        });
    }

    fn leased(&self) -> bool {
        Instant::now() < *self.inner.lease_until.lock().expect("lease lock")
    }

    async fn run(&self) -> anyhow::Result<()> {
        tokio::fs::write(&self.inner.config_path, cava_config()).await?;
        let mut child = Command::new(&self.inner.bin)
            .arg("-p")
            .arg(&self.inner.config_path)
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .kill_on_drop(true)
            .spawn()?;
        let stdout = child
            .stdout
            .take()
            .ok_or_else(|| anyhow::anyhow!("cava has no stdout"))?;
        let mut lines = BufReader::new(stdout).lines();
        let mut lease_check = interval(Duration::from_secs(1));
        lease_check.set_missed_tick_behavior(MissedTickBehavior::Delay);
        let mut frames = 0u64;
        while self.leased() {
            tokio::select! {
                line = lines.next_line() => {
                    let Some(line) = line? else {
                        anyhow::bail!("cava exited");
                    };
                    let bands = parse_frame(&line);
                    if bands.len() == SPECTRUM_BARS {
                        frames += 1;
                        let message = ServerMessage::Spectrum {
                            schema_version: SCHEMA_VERSION,
                            bands,
                        };
                        self.inner.frames.send_replace(Some(serde_json::to_string(&message)?));
                    }
                }
                _ = lease_check.tick() => {}
            }
        }
        child.kill().await.ok();
        tracing::debug!(frames, "audio spectrum stopped");
        Ok(())
    }
}

fn cava_config() -> String {
    format!(
        "[general]\nbars = {SPECTRUM_BARS}\nframerate = 30\nautosens = 1\n\
         [input]\nmethod = pipewire\nsource = auto\n\
         [output]\nmethod = raw\nchannels = mono\nmono_option = average\nraw_target = /dev/stdout\n\
         data_format = ascii\nascii_max_range = 100\nbar_delimiter = 59\nframe_delimiter = 10\n\
         [smoothing]\nnoise_reduction = 70\n"
    )
}

fn parse_frame(line: &str) -> Vec<u8> {
    line.split(';')
        .filter(|part| !part.is_empty())
        .take(SPECTRUM_BARS + 1)
        .map(|part| {
            part.trim()
                .parse::<u32>()
                .map_or(0, |value| value.min(100) as u8)
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn frames_are_clamped_and_counted() {
        let line = (0..SPECTRUM_BARS)
            .map(|index| (index * 3).to_string())
            .collect::<Vec<_>>()
            .join(";")
            + ";";
        let bands = parse_frame(&line);
        assert_eq!(bands.len(), SPECTRUM_BARS);
        assert_eq!(bands[10], 30);
        assert_eq!(bands[SPECTRUM_BARS - 1], 100);
        assert_eq!(parse_frame("x;5;"), vec![0, 5]);
    }

    #[test]
    fn config_asks_for_raw_mono_ascii() {
        let config = cava_config();
        assert!(config.contains("bars = 112"));
        assert!(config.contains("method = raw"));
        assert!(config.contains("channels = mono"));
        assert!(config.contains("ascii_max_range = 100"));
    }
}
