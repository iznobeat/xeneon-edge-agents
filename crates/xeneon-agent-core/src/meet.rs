use std::{
    collections::HashMap,
    path::{Path, PathBuf},
};

use serde::Deserialize;
use time::{OffsetDateTime, format_description::well_known::Rfc3339};

use crate::{
    config::MeetConfig,
    model::{MeetMeeting, MeetSnapshot},
};

pub const MEET_LIVE_FILE: &str = "favo-meet/live.json";
const MAX_LIVE_FILE_BYTES: u64 = 256 * 1024;
const MAX_MEETINGS: usize = 12;
const MAX_PEOPLE: usize = 16;
const MAX_TITLE_CHARS: usize = 80;
const MAX_NAME_CHARS: usize = 48;

#[derive(Debug, Default)]
pub struct MeetSample {
    pub snapshot: MeetSnapshot,
    /// `favomeet://join/<slug>` links by published meeting id.
    pub urls: HashMap<String, String>,
}

#[derive(Debug, Clone)]
pub struct MeetClient {
    live_file: Option<PathBuf>,
    proc_root: PathBuf,
}

#[derive(Debug, Deserialize)]
struct LiveFile {
    version: u32,
    #[serde(default)]
    pid: Option<u32>,
    #[serde(default = "signed_in_default")]
    signed_in: bool,
    #[serde(default)]
    meetings: Vec<LiveMeeting>,
}

fn signed_in_default() -> bool {
    true
}

#[derive(Debug, Deserialize)]
struct LiveMeeting {
    slug: String,
    #[serde(default)]
    title: Option<String>,
    #[serde(default)]
    kind: Option<String>,
    #[serde(default)]
    started_at: Option<String>,
    #[serde(default)]
    live_count: Option<u32>,
    #[serde(default)]
    people: Vec<LivePerson>,
    #[serde(default)]
    you_are_in: bool,
}

#[derive(Debug, Deserialize)]
struct LivePerson {
    #[serde(default)]
    name: String,
}

impl MeetClient {
    pub fn new(config: MeetConfig) -> Self {
        let live_file = config.live_file.or_else(|| {
            std::env::var_os("XDG_RUNTIME_DIR")
                .map(PathBuf::from)
                .map(|directory| directory.join(MEET_LIVE_FILE))
        });
        Self {
            live_file,
            proc_root: PathBuf::from("/proc"),
        }
    }

    #[cfg(test)]
    fn with_proc_root(mut self, proc_root: PathBuf) -> Self {
        self.proc_root = proc_root;
        self
    }

    pub async fn sample(&self) -> MeetSample {
        let Some(path) = &self.live_file else {
            return MeetSample::default();
        };
        match self.read(path).await {
            Ok(sample) => sample,
            Err(error) => {
                tracing::debug!(%error, "Favo Meet live file unavailable");
                MeetSample::default()
            }
        }
    }

    async fn read(&self, path: &Path) -> anyhow::Result<MeetSample> {
        let metadata = tokio::fs::metadata(path).await?;
        anyhow::ensure!(metadata.is_file(), "not a regular file");
        anyhow::ensure!(metadata.len() <= MAX_LIVE_FILE_BYTES, "file too large");
        let contents = tokio::fs::read(path).await?;
        let file: LiveFile = serde_json::from_slice(&contents)?;
        anyhow::ensure!(file.version == 1, "unsupported version {}", file.version);
        if let Some(pid) = file.pid {
            anyhow::ensure!(self.is_meet_process(pid).await, "writer {pid} is gone");
        }
        if !file.signed_in {
            return Ok(MeetSample::default());
        }
        Ok(sample_from(file))
    }

    async fn is_meet_process(&self, pid: u32) -> bool {
        let comm = self.proc_root.join(pid.to_string()).join("comm");
        tokio::fs::read_to_string(comm)
            .await
            .is_ok_and(|name| name.trim_end().starts_with("favo-meet"))
    }
}

fn sample_from(file: LiveFile) -> MeetSample {
    let mut sample = MeetSample {
        snapshot: MeetSnapshot {
            available: true,
            meetings: Vec::new(),
        },
        urls: HashMap::new(),
    };
    for meeting in file.meetings {
        if sample.snapshot.meetings.len() == MAX_MEETINGS {
            break;
        }
        if !is_meet_slug(&meeting.slug) || sample.urls.contains_key(&meeting.slug) {
            continue;
        }
        let people: Vec<String> = meeting
            .people
            .iter()
            .map(|person| clean_text(&person.name, MAX_NAME_CHARS))
            .filter(|name| !name.is_empty())
            .take(MAX_PEOPLE)
            .collect();
        let live_count = meeting
            .live_count
            .unwrap_or(0)
            .max(people.len() as u32)
            .min(999);
        let title = meeting
            .title
            .as_deref()
            .map(|title| clean_text(title, MAX_TITLE_CHARS))
            .filter(|title| !title.is_empty())
            .unwrap_or_else(|| meeting.slug.clone());
        let kind = meeting
            .kind
            .as_deref()
            .filter(|kind| {
                (1..=16).contains(&kind.len())
                    && kind
                        .bytes()
                        .all(|byte| byte.is_ascii_lowercase() || byte == b'_')
            })
            .unwrap_or("")
            .to_owned();
        let started_at = meeting
            .started_at
            .as_deref()
            .and_then(|at| OffsetDateTime::parse(at, &Rfc3339).ok())
            .map(|at| at.unix_timestamp().max(0) as u64)
            .unwrap_or(0);
        sample
            .urls
            .insert(meeting.slug.clone(), meet_link(&meeting.slug));
        sample.snapshot.meetings.push(MeetMeeting {
            id: meeting.slug,
            title,
            kind,
            started_at,
            live_count,
            people,
            you_are_in: meeting.you_are_in,
        });
    }
    sample.snapshot.meetings.sort_by(|left, right| {
        right
            .you_are_in
            .cmp(&left.you_are_in)
            .then(right.live_count.cmp(&left.live_count))
            .then(left.started_at.cmp(&right.started_at))
    });
    sample
}

fn clean_text(text: &str, limit: usize) -> String {
    text.chars()
        .map(|character| {
            if character.is_control() {
                ' '
            } else {
                character
            }
        })
        .collect::<String>()
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
        .chars()
        .take(limit)
        .collect()
}

/// Favo Meet room slugs, as the Linux client accepts them in join links.
pub fn is_meet_slug(slug: &str) -> bool {
    let bytes = slug.as_bytes();
    (2..=40).contains(&bytes.len())
        && bytes
            .iter()
            .all(|byte| byte.is_ascii_lowercase() || byte.is_ascii_digit() || *byte == b'-')
        && bytes[0] != b'-'
        && bytes[bytes.len() - 1] != b'-'
}

fn meet_link(slug: &str) -> String {
    format!("favomeet://join/{slug}")
}

/// Only `favomeet://join/<slug>` links built from validated slugs are opened.
pub fn is_meet_link(link: &str) -> bool {
    link.strip_prefix("favomeet://join/")
        .is_some_and(is_meet_slug)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn client(dir: &Path) -> MeetClient {
        MeetClient::new(MeetConfig {
            live_file: Some(dir.join("live.json")),
        })
        .with_proc_root(dir.join("proc"))
    }

    fn write_proc(dir: &Path, pid: u32, name: &str) {
        let path = dir.join("proc").join(pid.to_string());
        std::fs::create_dir_all(&path).unwrap();
        std::fs::write(path.join("comm"), format!("{name}\n")).unwrap();
    }

    #[tokio::test]
    async fn missing_file_is_unavailable() {
        let dir = tempfile::tempdir().unwrap();
        let sample = client(dir.path()).sample().await;
        assert!(!sample.snapshot.available);
        assert!(sample.urls.is_empty());
    }

    #[tokio::test]
    async fn live_meetings_are_published_with_join_links() {
        let dir = tempfile::tempdir().unwrap();
        write_proc(dir.path(), 42, "favo-meet");
        std::fs::write(
            dir.path().join("live.json"),
            r#"{"version":1,"pid":42,"signed_in":true,"server":"https://meet.favo.dev",
                "meetings":[
                  {"slug":"standup","title":"Standup","kind":"team","started_at":"2026-12-11T09:00:00Z",
                   "live_count":2,"people":[{"name":"Kari\nNordmann","avatar_url":"x"},{"name":"Ola"}],"you_are_in":false},
                  {"slug":"Bad Slug","title":"Nope"},
                  {"slug":"design","title":"","live_count":5,"people":[],"you_are_in":false}
                ]}"#,
        )
        .unwrap();
        let sample = client(dir.path()).sample().await;
        assert!(sample.snapshot.available);
        let ids: Vec<_> = sample
            .snapshot
            .meetings
            .iter()
            .map(|m| m.id.as_str())
            .collect();
        assert_eq!(ids, ["design", "standup"]);
        let standup = &sample.snapshot.meetings[1];
        assert_eq!(standup.people, ["Kari Nordmann", "Ola"]);
        assert_eq!(standup.started_at, 1_796_979_600);
        assert_eq!(sample.snapshot.meetings[0].title, "design");
        assert_eq!(sample.urls["standup"], "favomeet://join/standup");
        assert!(sample.urls.values().all(|url| is_meet_link(url)));
    }

    #[tokio::test]
    async fn a_file_left_by_a_dead_process_is_ignored() {
        let dir = tempfile::tempdir().unwrap();
        write_proc(dir.path(), 7, "bash");
        std::fs::write(
            dir.path().join("live.json"),
            r#"{"version":1,"pid":7,"meetings":[{"slug":"standup"}]}"#,
        )
        .unwrap();
        assert!(!client(dir.path()).sample().await.snapshot.available);
    }

    #[tokio::test]
    async fn signed_out_is_unavailable() {
        let dir = tempfile::tempdir().unwrap();
        std::fs::write(
            dir.path().join("live.json"),
            r#"{"version":1,"signed_in":false,"meetings":[{"slug":"standup"}]}"#,
        )
        .unwrap();
        assert!(!client(dir.path()).sample().await.snapshot.available);
    }

    #[test]
    fn only_join_links_with_valid_slugs_open() {
        assert!(is_meet_link("favomeet://join/standup"));
        assert!(is_meet_link("favomeet://join/team-42"));
        for link in [
            "favomeet://join/",
            "favomeet://join/-x",
            "favomeet://join/x",
            "favomeet://join/Standup",
            "favomeet://join/a/b",
            "favomeet://join/a?move=1",
            "favomeet://auth?code=1",
            "https://meet.favo.dev/standup",
        ] {
            assert!(!is_meet_link(link), "{link}");
        }
    }
}
