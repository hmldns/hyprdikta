//! A recording owns one row from the first words to its final outcome.
//! Interrupted checkpoints are inert text. Only an explicit user action can reuse them.
use crate::{
    session::{Phase, Session},
    target::{self, Delivery, FocusGuard, Location, Target},
};
use rusqlite::{Connection, OptionalExtension, params};
use serde::Deserialize;
use serde_json::{Value, json};
use std::{
    fs,
    os::unix::fs::{DirBuilderExt, OpenOptionsExt, PermissionsExt},
    path::Path,
    time::{SystemTime, UNIX_EPOCH},
};

const SCHEMA: &str = "PRAGMA secure_delete=ON;
        PRAGMA synchronous=FULL;
        CREATE TABLE IF NOT EXISTS runs (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            started INTEGER NOT NULL, updated INTEGER NOT NULL,
            verdict TEXT NOT NULL, body TEXT NOT NULL, sent INTEGER NOT NULL
        );";
const DAY: i64 = 86400;
const PAGE: i64 = 12;

fn now() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs() as i64
}

#[derive(Deserialize)]
#[serde(tag = "op", rename_all = "lowercase")]
pub enum Request {
    List {
        #[serde(default)]
        page: u32,
        before: Option<i64>,
    },
    Open {
        entry: i64,
    },
    Delete {
        entry: i64,
    },
    Insert {
        entry: i64,
        token: u64,
        destination: String,
    },
}

pub struct History {
    db: Option<Connection>,
    days: u8,
    started: i64,
    active: bool,
    row: Option<i64>,
    // Only the last visible list or preview can authorize one insert.
    offered: Option<(u64, Vec<i64>)>,
    pub failed: bool,
}

fn connect(dir: &Path) -> Result<Connection, Box<dyn std::error::Error>> {
    fs::DirBuilder::new()
        .recursive(true)
        .mode(0o700)
        .create(dir)?;
    if dir.is_symlink() {
        return Err("Invalid history folder".into());
    }
    fs::set_permissions(dir, fs::Permissions::from_mode(0o700))?;
    let path = dir.join("history.sqlite3");
    let file = fs::OpenOptions::new()
        .create(true)
        .append(true)
        .mode(0o600)
        .custom_flags(libc::O_NOFOLLOW)
        .open(&path)?;
    file.set_permissions(fs::Permissions::from_mode(0o600))?;
    let db = Connection::open(&path)?;
    db.busy_timeout(std::time::Duration::from_millis(200))?;
    db.execute_batch(SCHEMA)?;
    Ok(db)
}

impl History {
    pub fn open(dir: &Path, days: u8) -> Self {
        let db = connect(dir).ok();
        let mut store = Self {
            db,
            days,
            active: false,
            started: now(),
            row: None,
            offered: None,
            failed: false,
        };
        store.retain(days);
        store
    }

    pub fn begin(&mut self, enabled: bool) {
        self.row = None;
        self.active = enabled;
        self.started = now();
        self.offered = None;
    }

    fn connection(&self) -> rusqlite::Result<&Connection> {
        self.db.as_ref().ok_or(rusqlite::Error::InvalidQuery)
    }

    fn prune(&self, time: i64) -> rusqlite::Result<()> {
        let db = self.connection()?;
        db.execute(
            "DELETE FROM runs WHERE updated<=?1 AND id!=?2",
            params![time - i64::from(self.days) * DAY, self.row.unwrap_or(0)],
        )?;
        Ok(())
    }

    pub fn retain(&mut self, days: u8) {
        self.days = match days {
            1 | 3 | 7 | 30 => days,
            _ => 3,
        };
        self.offered = None;
        if self.prune(now()).is_err() {
            self.failed = true;
        }
    }

    pub fn checkpoint(&mut self, s: &Session, cancelled: bool) {
        if !self.active || s.phase == Phase::Idle {
            return;
        }
        if self.write(s, cancelled).is_err() {
            if !self.failed {
                diagnostic!("event=history_write_failed");
            }
            self.failed = true;
        }
    }

    fn write(&mut self, s: &Session, cancelled: bool) -> rusqlite::Result<()> {
        let db = self.connection()?;
        if !s.has_words() {
            if let Some(id) = self.row {
                db.execute("DELETE FROM runs WHERE id=?1", [id])?;
                self.row = None;
            }
            return Ok(());
        }
        let verdict = match s.phase {
            Phase::Sent if s.submitted => "submitted",
            Phase::Sent => "inserted",
            Phase::Error => "failed",
            _ if cancelled => "cancelled",
            Phase::Waiting | Phase::Review if !s.sent.is_empty() => "partial",
            Phase::Waiting | Phase::Review => "pending",
            _ => "interrupted",
        };
        // A conflicting final replacement already contains the full transcript.
        let prefix = if s.revised { "" } else { &s.sent };
        let body = format!("{}{}{}", prefix, s.pending, s.partial);
        let sent = s.sent.chars().count() as i64;
        if let Some(id) = self.row {
            db.execute(
                "UPDATE runs SET updated=?1, verdict=?2, body=?3, sent=?4 WHERE id=?5
                AND (verdict!=?2 OR body!=?3 OR sent!=?4)",
                params![now(), verdict, body, sent, id],
            )?;
        } else {
            db.execute(
                "INSERT INTO runs(started, updated, verdict, body, sent) VALUES (?1,?2,?3,?4,?5)",
                params![self.started, now(), verdict, body, sent],
            )?;
            self.row = Some(db.last_insert_rowid());
        }
        Ok(())
    }

    pub fn maintenance(&mut self) {
        if self.prune(now()).is_err() {
            self.failed = true;
        }
    }

    pub fn finish(&mut self) {
        self.active = false;
        self.row = None;
    }

    pub fn request(&mut self, req: Request, serial: u64, idle: bool) -> Value {
        let previous = self.offered.take();
        match req {
            Request::Insert { .. } if !idle => {
                return json!({"error":"Finish the current dictation before inserting."});
            }
            Request::Open { entry } | Request::Delete { entry } if self.row == Some(entry) => {
                return json!({"error":"This dictation is still in progress."});
            }
            _ => {}
        }
        match self.query(req, serial, previous) {
            Ok(value) => value,
            Err(_) => json!({"error":"History is unavailable. Check local storage."}),
        }
    }

    fn query(
        &mut self,
        req: Request,
        serial: u64,
        previous: Option<(u64, Vec<i64>)>,
    ) -> rusqlite::Result<Value> {
        self.prune(now())?;
        let db = self.connection()?;
        match req {
            Request::List { page, before } => {
                // A row can disappear (or a recording finish) between scrolls.
                // Continue from the last ID so offsets cannot skip or repeat text.
                let mut stmt = db.prepare(
                    "SELECT id, started, verdict, substr(body,1,120), sent, updated
                    FROM runs WHERE id!=?3 AND id<?4 ORDER BY id DESC LIMIT ?1 OFFSET ?2",
                )?;
                let mut items = stmt
                    .query_map(
                        [
                            PAGE + 1,
                            i64::from(page) * PAGE,
                            self.row.unwrap_or(0),
                            before.unwrap_or(i64::MAX),
                        ],
                        |r| entry(r, self.days),
                    )?
                    .collect::<Result<Vec<_>, _>>()?;
                drop(stmt);
                let more = items.len() > PAGE as usize;
                items.truncate(PAGE as usize);
                let ids = items.iter().filter_map(|v| v["id"].as_i64()).collect();
                self.offered = Some((serial, ids));
                Ok(json!({"items":items,"page":page,"more":more,"token":serial}))
            }
            Request::Open { entry: id } => {
                let item = db
                    .query_row(
                        "SELECT id, started, verdict, body, sent, updated FROM runs WHERE id=?1",
                        [id],
                        |r| entry(r, self.days),
                    )
                    .optional()?;
                let Some(item) = item else {
                    return Ok(json!({"error":"Entry expired or deleted."}));
                };
                self.offered = Some((serial, vec![id]));
                Ok(json!({"item":item,"token":serial}))
            }
            Request::Delete { entry } => {
                db.execute("DELETE FROM runs WHERE id=?1", [entry])?;
                Ok(json!({"deleted":true}))
            }
            Request::Insert {
                entry,
                token,
                destination,
            } => {
                if !previous.is_some_and(|(t, ids)| t == token && ids.contains(&entry)) {
                    return Ok(json!({"error":"Reopen the entry to insert again."}));
                }
                let text: Option<String> = db
                    .query_row("SELECT body FROM runs WHERE id=?1", [entry], |r| r.get(0))
                    .optional()?;
                let Some(text) = text else {
                    return Ok(json!({"error":"Entry expired or deleted."}));
                };
                match insert(&text, &destination) {
                    Ok(()) => Ok(json!({"inserted":true})),
                    Err(reason) => Ok(json!({"error":reason})),
                }
            }
        }
    }
}

fn entry(r: &rusqlite::Row<'_>, days: u8) -> rusqlite::Result<Value> {
    Ok(json!({"id":r.get::<_,i64>(0)?, "time":r.get::<_,i64>(1)?,
              "verdict":r.get::<_,String>(2)?, "text":r.get::<_,String>(3)?,
              "sent":r.get::<_,i64>(4)?, "expires":r.get::<_,i64>(5)?+i64::from(days)*DAY}))
}

fn insert(text: &str, destination: &str) -> Result<(), &'static str> {
    if !target::printable(text) {
        return Err("Use Copy to review control characters.");
    }
    let target = Target::bind()?;
    const CHANGED: &str = "Focus changed. Check the destination and reopen the entry.";
    if destination.strip_prefix("0x") != Some(target.address.as_str()) {
        return Err(CHANGED);
    }
    let guard = FocusGuard::watch(&target.address).ok_or(CHANGED)?;
    if target.location() != Location::Here {
        return Err(CHANGED);
    }
    match guard.type_once(text) {
        Delivery::Sent => Ok(()),
        Delivery::Held => Err(CHANGED),
        Delivery::Uncertain(reason) => Err(reason),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::session::{Insertion, Recognition::*};
    fn history() -> History {
        let db = Connection::open_in_memory().unwrap();
        db.execute_batch(SCHEMA).unwrap();
        History {
            db: Some(db),
            days: 3,
            started: now(),
            row: None,
            active: true,
            offered: None,
            failed: false,
        }
    }
    fn list(h: &mut History) -> Value {
        // Inspect checkpoints as they would appear after a lost connection.
        let active = h.row.take();
        let rows = h.request(
            Request::List {
                page: 0,
                before: None,
            },
            1,
            true,
        )["items"]
            .take();
        h.row = active;
        rows
    }
    #[test]
    fn scroll_after_delete_keeps_the_next_entry_and_full_text() {
        let mut h = history();
        let text = "Long dictation. ".repeat(20);
        for id in 1..=PAGE + 2 {
            let mut s = Session::new(id as u64, Insertion::Live);
            h.begin(true);
            s.event(Commit(text.clone()));
            h.checkpoint(&s, false);
            h.finish();
        }
        let first = list(&mut h);
        assert_eq!(first.as_array().unwrap().len(), PAGE as usize);
        let before = first[PAGE as usize - 1]["id"].as_i64();
        h.request(Request::Delete { entry: PAGE + 2 }, 2, true);
        let older = h.request(Request::List { page: 0, before }, 3, true);
        assert_eq!(older["more"], false);
        assert_eq!(older["items"][0]["id"], 2);
        assert_eq!(older["items"][1]["id"], 1);
        assert_eq!(older["items"][1]["text"].as_str().unwrap().len(), 120);
        assert_eq!(
            h.request(Request::Open { entry: 1 }, 4, true)["item"]["text"],
            text
        );
    }
    #[test]
    fn active_run_is_private_and_protected() {
        let mut h = history();
        let mut s = Session::new(1, Insertion::Live);
        s.event(Partial("still recording".into()));
        h.checkpoint(&s, false);
        let entry = h.row.unwrap();
        assert_eq!(
            h.request(
                Request::List {
                    page: 0,
                    before: None
                },
                1,
                false
            )["items"],
            json!([])
        );
        for req in [Request::Open { entry }, Request::Delete { entry }] {
            assert!(h.request(req, 2, false)["error"].is_string());
        }
        h.finish();
        assert_eq!(list(&mut h)[0]["text"], "still recording");
    }
    #[test]
    fn one_row_follows_edits_and_delivery() {
        let mut h = history();
        let mut s = Session::new(1, Insertion::Live);
        h.checkpoint(&s, false);
        assert_eq!(list(&mut h), json!([]));
        s.event(Partial("Test".into()));
        h.checkpoint(&s, false);
        s.event(Commit("Testing".into()));
        h.checkpoint(&s, false);
        s.delivered();
        s.event(Partial(" again".into()));
        h.checkpoint(&s, false);
        let row = list(&mut h);
        assert_eq!(row.as_array().unwrap().len(), 1);
        assert_eq!(row[0]["text"], "Testing again");
        assert_eq!(row[0]["verdict"], "interrupted");
        s.event(Commit(" again!".into()));
        s.event(Finished);
        h.checkpoint(&s, false);
        assert_eq!(list(&mut h)[0]["verdict"], "partial");
        s.delivered();
        h.checkpoint(&s, false);
        assert_eq!(list(&mut h)[0]["verdict"], "inserted");
        s.submitted = true;
        h.checkpoint(&s, false);
        h.finish();
        h.checkpoint(&s, true);
        let result = list(&mut h);
        assert_eq!(result.as_array().unwrap().len(), 1);
        assert_eq!(result[0]["id"], row[0]["id"]);
        assert_eq!(result[0]["text"], "Testing again!");
        assert_eq!(result[0]["verdict"], "submitted");
    }
    #[test]
    fn cancellation_expiry_and_disabled_history() {
        let mut h = history();
        let mut s = Session::new(1, Insertion::Review);
        s.event(Commit("words".into()));
        s.event(Finished);
        h.checkpoint(&s, false);
        assert_eq!(list(&mut h)[0]["verdict"], "pending");
        h.checkpoint(&s, true);
        h.finish();
        let rows = list(&mut h);
        assert_eq!(rows[0]["verdict"], "cancelled");
        let end = rows[0]["expires"].as_i64().unwrap();
        h.prune(end - 1).unwrap();
        assert_eq!(list(&mut h), rows);
        h.prune(end).unwrap();
        assert_eq!(list(&mut h), json!([]));
        h.begin(true);
        h.checkpoint(&s, false);
        let saved = list(&mut h);
        h.begin(false);
        h.checkpoint(&s, false);
        assert_eq!(list(&mut h), saved);
    }
    #[test]
    fn conflicting_replacement_is_a_complete_draft() {
        let mut h = history();
        let mut s = Session::new(1, Insertion::Live);
        s.event(Commit("Good morning".into()));
        s.delivered();
        s.event(Replace("Good evening".into()));
        h.checkpoint(&s, false);
        let row = list(&mut h);
        assert_eq!(row[0]["verdict"], "failed");
        assert_eq!(row[0]["text"], "Good evening");
        assert!(insert("text\n", "0x1").is_err());
    }
}
