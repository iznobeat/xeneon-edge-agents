use std::{
    collections::HashMap,
    path::PathBuf,
    process::Stdio,
    sync::{Arc, Mutex},
    time::{Duration, Instant, SystemTime},
};

use serde::Deserialize;
use tokio::{process::Command, time::timeout};

use crate::{
    config::PintomindConfig,
    model::{PintomindSlot, PintomindSnapshot, PintomindWorktree},
};

pub const PINTOMIND_STATUS_FILE: &str = "xeneon-edge-agents/pintomind-status.json";
const WATCHER_UNIT: &str = "xeneon-edge-pintomind-status";
// The watcher rewrites the file every 3 s; older than this, it has stopped.
const STATUS_STALE: Duration = Duration::from_secs(15);
const WATCHER_RETRY: Duration = Duration::from_secs(30);
const MAX_STATUS_BYTES: u64 = 512 * 1024;
// `bin/env status` finds which checkout owns a slot through /proc of the
// listening server, which the daemon's sandbox cannot see, so a watcher
// outside it writes the status to a file until the daemon exits.
const WATCHER_SCRIPT: &str = r#"while kill -0 "$3" 2>/dev/null; do
  "$1" status --json >"$2.tmp" 2>/dev/null && mv -f "$2.tmp" "$2"
  sleep 3
done
rm -f "$2" "$2.tmp""#;
const ACTION_TIMEOUT: Duration = Duration::from_secs(240);
const MAX_WORKTREES: usize = 24;
const MAX_MESSAGE_CHARS: usize = 160;

#[derive(Debug, Default)]
pub struct PintomindSample {
    pub snapshot: PintomindSnapshot,
    /// Checkout paths by published worktree name; never sent to the portal.
    pub paths: HashMap<String, PathBuf>,
}

/// One `bin/env` operation the portal may ask for, resolved against the
/// last published sample.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum PintomindOperation {
    Up { path: PathBuf, slot: String },
    Down { path: PathBuf },
    Devices { slot: String },
    Tailscale { slot: String },
}

impl PintomindOperation {
    fn args(&self) -> Vec<String> {
        match self {
            Self::Up { path, slot } => vec![
                "up".into(),
                path.display().to_string(),
                slot.clone(),
                "--replace".into(),
            ],
            Self::Down { path } => vec!["down".into(), path.display().to_string()],
            Self::Devices { slot } => vec!["test-devices".into(), slot.clone()],
            Self::Tailscale { slot } => vec!["tailscale".into(), slot.clone()],
        }
    }
}

#[derive(Debug, Clone)]
pub struct PintomindClient {
    config: PintomindConfig,
    status_file: Option<PathBuf>,
    watcher_started: Arc<Mutex<Option<Instant>>>,
}

#[derive(Debug, Deserialize)]
struct Status {
    #[serde(default)]
    test_devices: StatusDevices,
    #[serde(default)]
    tailscale: StatusTailscale,
    #[serde(default)]
    slots: Vec<StatusSlot>,
    main: StatusCheckout,
    #[serde(default)]
    worktrees: Vec<StatusCheckout>,
}

#[derive(Debug, Default, Deserialize)]
struct StatusDevices {
    #[serde(default)]
    slot: String,
    #[serde(default)]
    ids: String,
}

#[derive(Debug, Default, Deserialize)]
struct StatusTailscale {
    #[serde(default)]
    host: String,
    #[serde(default)]
    slot: String,
}

#[derive(Debug, Deserialize)]
struct StatusSlot {
    slot: String,
    #[serde(default)]
    port: u16,
    #[serde(default)]
    host: String,
    #[serde(default)]
    state: String,
    #[serde(default)]
    checkout: String,
    #[serde(default)]
    branch: String,
}

#[derive(Debug, Deserialize)]
struct StatusCheckout {
    name: String,
    path: String,
    #[serde(default)]
    branch: String,
    #[serde(default)]
    slot: String,
}

impl PintomindClient {
    pub fn new(config: PintomindConfig) -> Self {
        let status_file = std::env::var_os("XDG_RUNTIME_DIR")
            .map(PathBuf::from)
            .map(|directory| directory.join(PINTOMIND_STATUS_FILE));
        Self {
            config,
            status_file,
            watcher_started: Arc::new(Mutex::new(None)),
        }
    }

    #[cfg(test)]
    fn with_status_file(mut self, status_file: PathBuf) -> Self {
        self.status_file = Some(status_file);
        self
    }

    fn bin_env(&self) -> PathBuf {
        self.config.checkout.join("bin/env")
    }

    pub async fn sample(&self) -> PintomindSample {
        match self.status().await {
            Ok(status) => sample_from(status),
            Err(error) => {
                tracing::debug!(%error, "bin/env status unavailable");
                PintomindSample::default()
            }
        }
    }

    async fn status(&self) -> anyhow::Result<Status> {
        let Some(path) = &self.status_file else {
            anyhow::bail!("XDG_RUNTIME_DIR is not set");
        };
        let fresh = tokio::fs::metadata(path)
            .await
            .ok()
            .filter(|metadata| metadata.is_file() && metadata.len() <= MAX_STATUS_BYTES)
            .and_then(|metadata| metadata.modified().ok())
            .and_then(|modified| SystemTime::now().duration_since(modified).ok())
            .is_some_and(|age| age < STATUS_STALE);
        if !fresh {
            self.start_watcher().await;
            anyhow::bail!("no fresh bin/env status yet");
        }
        Ok(serde_json::from_slice(&tokio::fs::read(path).await?)?)
    }

    async fn start_watcher(&self) {
        let Some(path) = &self.status_file else {
            return;
        };
        {
            let mut started = self
                .watcher_started
                .lock()
                .unwrap_or_else(|poisoned| poisoned.into_inner());
            if started.is_some_and(|at| at.elapsed() < WATCHER_RETRY) {
                return;
            }
            *started = Some(Instant::now());
        }
        let result = timeout(
            Duration::from_secs(10),
            Command::new(&self.config.systemd_run_bin)
                .args(["--user", "--quiet", "--collect"])
                .arg(format!("--unit={WATCHER_UNIT}"))
                .arg(format!(
                    "--working-directory={}",
                    self.config.checkout.display()
                ))
                .args(["--", "/bin/sh", "-c", WATCHER_SCRIPT, "xeneon-pintomind"])
                .arg(self.bin_env())
                .arg(path)
                .arg(std::process::id().to_string())
                .stdin(Stdio::null())
                .stdout(Stdio::null())
                .stderr(Stdio::null())
                .kill_on_drop(true)
                .status(),
        )
        .await;
        if !matches!(result, Ok(Ok(status)) if status.success()) {
            tracing::debug!("the bin/env status watcher did not start (it may already run)");
        }
    }

    /// Runs one operation as its own transient user service, outside the
    /// daemon's sandbox: `up` starts Docker services, writes nginx config, and
    /// opens the server in Herdr. Returns whether it succeeded and its last
    /// line of output.
    pub async fn run(&self, operation: &PintomindOperation) -> (bool, String) {
        let mut command = Command::new(&self.config.systemd_run_bin);
        command
            .args(["--user", "--pipe", "--wait", "--quiet", "--collect"])
            .arg(format!(
                "--working-directory={}",
                self.config.checkout.display()
            ))
            // The plain herdr runner picks the Herdr app only inside an hc terminal;
            // herdr-hc is that runner without the check, as the daemon runs outside Herdr.
            .args([
                "--setenv=P2M_RUNNER=herdr-hc",
                "--setenv=P2M_RUNNER_STRICT=1",
            ]);
        if let Some(space) = &self.config.herdr_space {
            command.arg(format!("--setenv=P2M_HERDR_SPACE={space}"));
        }
        command
            .arg("--")
            .arg(self.bin_env())
            .args(operation.args())
            .stdin(Stdio::null())
            .kill_on_drop(true);
        match timeout(ACTION_TIMEOUT, command.output()).await {
            Ok(Ok(output)) => {
                let mut text = String::from_utf8_lossy(&output.stdout).into_owned();
                text.push_str(&String::from_utf8_lossy(&output.stderr));
                (output.status.success(), last_line(&text))
            }
            Ok(Err(error)) => (false, format!("could not run bin/env: {error}")),
            Err(_) => (false, "bin/env took too long".into()),
        }
    }
}

fn last_line(text: &str) -> String {
    let line = text
        .lines()
        .map(strip_ansi)
        .map(|line| line.trim().to_owned())
        .rfind(|line| !line.is_empty())
        .unwrap_or_default();
    line.chars()
        .filter(|character| !character.is_control())
        .take(MAX_MESSAGE_CHARS)
        .collect()
}

fn strip_ansi(line: &str) -> String {
    let mut out = String::with_capacity(line.len());
    let mut chars = line.chars().peekable();
    while let Some(character) = chars.next() {
        if character == '\u{1b}' {
            if chars.peek() == Some(&'[') {
                chars.next();
                for next in chars.by_ref() {
                    if next.is_ascii_alphabetic() {
                        break;
                    }
                }
            }
            continue;
        }
        out.push(character);
    }
    out
}

fn sample_from(status: Status) -> PintomindSample {
    let mut paths = HashMap::new();
    let mut worktrees = Vec::new();
    for (index, checkout) in std::iter::once(status.main)
        .chain(status.worktrees)
        .enumerate()
    {
        if worktrees.len() == MAX_WORKTREES {
            break;
        }
        if !is_pintomind_name(&checkout.name) || paths.contains_key(&checkout.name) {
            continue;
        }
        let path = PathBuf::from(&checkout.path);
        if !path.is_absolute() {
            continue;
        }
        paths.insert(checkout.name.clone(), path);
        worktrees.push(PintomindWorktree {
            name: checkout.name,
            branch: clean(&checkout.branch),
            slot: if is_pintomind_name(&checkout.slot) {
                checkout.slot
            } else {
                String::new()
            },
            main: index == 0,
        });
    }
    let devices_slot = if status.test_devices.ids.trim().is_empty() {
        String::new()
    } else {
        status.test_devices.slot
    };
    let slots = status
        .slots
        .into_iter()
        .filter(|slot| is_pintomind_name(&slot.slot))
        .take(6)
        .map(|slot| {
            let worktree = paths
                .iter()
                .find(|(_, path)| path.to_string_lossy() == slot.checkout)
                .map(|(name, _)| name.clone())
                .unwrap_or_default();
            let state = match slot.state.as_str() {
                "free" | "checkout" | "other" => slot.state.clone(),
                _ => "other".into(),
            };
            PintomindSlot {
                devices: !devices_slot.is_empty() && devices_slot == slot.slot,
                tailscale: status.tailscale.slot == slot.slot,
                slot: slot.slot,
                port: slot.port,
                host: clean(&slot.host),
                state,
                worktree,
                branch: clean(&slot.branch),
            }
        })
        .collect();
    PintomindSample {
        snapshot: PintomindSnapshot {
            available: true,
            slots,
            worktrees,
            test_devices: !status.test_devices.ids.trim().is_empty(),
            tailscale_host: clean(&status.tailscale.host),
            ..PintomindSnapshot::default()
        },
        paths,
    }
}

fn clean(text: &str) -> String {
    text.chars()
        .filter(|character| !character.is_control())
        .take(120)
        .collect()
}

/// Worktree and slot names: what `bin/env` makes from branch names.
pub fn is_pintomind_name(name: &str) -> bool {
    (1..=64).contains(&name.len())
        && !name.starts_with(['-', '.'])
        && name
            .bytes()
            .all(|byte| byte.is_ascii_alphanumeric() || b"._-".contains(&byte))
}

#[cfg(test)]
mod tests {
    use super::*;

    const STATUS: &str = r#"{"time":"13:50:40",
      "test_devices":{"slot":"local","ids":"123,456","label":false},
      "tailscale":{"host":"box.ts.net","slot":"develop","expires":"2027-02-01"},
      "slots":[
        {"slot":"develop","port":3000,"host":"https://develop.infoskjermen.no","state":"checkout","checkout":"/w/pintomind-develop","name":"pintomind-develop","branch":"develop"},
        {"slot":"local","port":3001,"host":"https://local.pintomind.com","state":"checkout","checkout":"/w/wt/redpanda","name":"redpanda","branch":"feature/redpanda"},
        {"slot":"main","port":3002,"host":"https://main.infoskjermen.no","state":"free","checkout":"","name":"","branch":""}],
      "main":{"name":"pintomind-develop","path":"/w/pintomind-develop","branch":"develop","slot":"develop"},
      "worktrees":[
        {"name":"redpanda","path":"/w/wt/redpanda","branch":"feature/redpanda","slot":"local"},
        {"name":"../evil","path":"/etc","branch":"x","slot":""},
        {"name":"relative","path":"wt/relative","branch":"x","slot":""},
        {"name":"main","path":"/w/wt/main","branch":"main","slot":""}]}"#;

    #[tokio::test]
    async fn a_fresh_status_file_is_read() {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("status.json");
        std::fs::write(&file, STATUS).unwrap();
        let client = PintomindClient::new(PintomindConfig {
            checkout: "/w/pintomind-develop".into(),
            herdr_space: None,
            systemd_run_bin: "/bin/false".into(),
        })
        .with_status_file(file);
        let sample = client.sample().await;
        assert!(sample.snapshot.available);
        assert_eq!(sample.snapshot.slots.len(), 3);
    }

    #[tokio::test]
    async fn a_missing_status_file_is_unavailable() {
        let dir = tempfile::tempdir().unwrap();
        let client = PintomindClient::new(PintomindConfig {
            checkout: "/w/pintomind-develop".into(),
            herdr_space: None,
            systemd_run_bin: "/bin/false".into(),
        })
        .with_status_file(dir.path().join("status.json"));
        assert!(!client.sample().await.snapshot.available);
    }

    #[test]
    fn status_becomes_slots_and_worktrees() {
        let sample = sample_from(serde_json::from_str(STATUS).unwrap());
        let snapshot = sample.snapshot;
        assert!(snapshot.available);
        let names: Vec<_> = snapshot.worktrees.iter().map(|w| w.name.as_str()).collect();
        assert_eq!(names, ["pintomind-develop", "redpanda", "main"]);
        assert!(snapshot.worktrees[0].main);
        assert_eq!(snapshot.slots[1].worktree, "redpanda");
        assert!(snapshot.slots[1].devices);
        assert!(snapshot.slots[0].tailscale);
        assert_eq!(snapshot.slots[2].state, "free");
        assert_eq!(sample.paths["redpanda"], PathBuf::from("/w/wt/redpanda"));
    }

    #[test]
    fn operations_pass_only_fixed_subcommands() {
        let up = PintomindOperation::Up {
            path: "/w/wt/redpanda".into(),
            slot: "main".into(),
        };
        assert_eq!(up.args(), ["up", "/w/wt/redpanda", "main", "--replace"]);
        assert_eq!(
            PintomindOperation::Devices {
                slot: "local".into()
            }
            .args(),
            ["test-devices", "local"]
        );
    }

    #[test]
    fn last_line_drops_colour_and_blank_lines() {
        assert_eq!(
            last_line("Starting...\n\u{1b}[32mStarted redpanda in main\u{1b}[0m\n\n"),
            "Started redpanda in main"
        );
    }

    #[test]
    fn names_reject_paths_and_flags() {
        assert!(is_pintomind_name("imagician-conversions"));
        assert!(is_pintomind_name("pintomind_develop.2"));
        for bad in ["", "-x", ".x", "a/b", "a b", "../x"] {
            assert!(!is_pintomind_name(bad), "{bad}");
        }
    }
}
