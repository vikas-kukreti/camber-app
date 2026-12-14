use serde::{Deserialize, Serialize};
use std::{collections::BTreeMap, fs, io::Write, path::Path, time::SystemTime};
use time::{macros::format_description, Date, Duration, Month, Weekday};

pub fn now() -> i64 {
    SystemTime::now()
        .duration_since(SystemTime::UNIX_EPOCH)
        .unwrap_or_default()
        .as_millis() as i64
}

pub fn id() -> String {
    uuid::Uuid::new_v4().to_string()
}

// Only called on a change, never for a countdown tick. The old file remains
// readable if the process dies before the replacement is durable.
pub fn persist(path: &Path, data: &impl Serialize) -> Result<(), String> {
    let bytes = serde_json::to_vec(data).map_err(|e| e.to_string())?;
    let temp = path.with_extension("pending");
    let mut options = fs::OpenOptions::new();
    options.create(true).truncate(true).write(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600);
    }
    let write = || -> std::io::Result<()> {
        let mut file = options.open(&temp)?;
        file.write_all(&bytes)?;
        file.sync_all()?;
        drop(file);
        fs::rename(temp, path)
    };
    write().map_err(|e| e.to_string())
}

fn date(day: &str) -> Option<Date> {
    Date::parse(day, format_description!("[year]-[month]-[day]")).ok()
}

fn anchored(year: i32, month: Month, day: u8) -> Option<Date> {
    (1..=day)
        .rev()
        .find_map(|n| Date::from_calendar_date(year, month, n).ok())
}

// Compute only the dates that could be visible in a locale's week strip.
// A preview refers to the series, never to a second mutable task.
pub(crate) fn occurrences(day: &str, tasks: &[Item]) -> Result<serde_json::Value, String> {
    let selected = date(day).ok_or("Invalid agenda date")?;
    let mut ids = Vec::new();
    let mut busy = std::collections::BTreeSet::new();
    for t in tasks.iter().filter(|t| !t.done && t.repeat != "none") {
        let Some(start) = date(&t.day) else { continue };
        for delta in -6..=6 {
            let Some(d) = selected.checked_add(Duration::days(delta)) else {
                continue;
            };
            if d <= start {
                continue;
            }
            let matches = match t.repeat.as_str() {
                "daily" => true,
                "weekdays" => !matches!(d.weekday(), Weekday::Saturday | Weekday::Sunday),
                "weekly" => d.weekday() == start.weekday(),
                "monthly" | "yearly" => {
                    (t.repeat == "monthly" || d.month() == start.month())
                        && anchored(d.year(), d.month(), t.anchor) == Some(d)
                }
                _ => false,
            };
            if matches {
                busy.insert(d);
                if d == selected {
                    ids.push(&t.id);
                }
            }
        }
    }
    let busy: Vec<_> = busy.iter().map(Date::to_string).collect();
    Ok(serde_json::json!({"ids": ids, "busy": busy}))
}

#[cfg(test)]
mod calendar_tests {
    use super::*;

    #[test]
    fn preview_dates_match_completion_without_moving_the_series() {
        for (rule, start, next, later, absent) in [
            (
                "daily",
                "2026-01-31",
                "2026-02-01",
                "2030-01-01",
                "2026-01-30",
            ),
            (
                "weekdays",
                "2026-01-30",
                "2026-02-02",
                "2026-02-06",
                "2026-02-01",
            ),
            (
                "weekly",
                "2026-01-31",
                "2026-02-07",
                "2026-02-14",
                "2026-02-06",
            ),
            (
                "monthly",
                "2026-01-31",
                "2026-02-28",
                "2026-03-31",
                "2026-03-28",
            ),
            (
                "yearly",
                "2024-02-29",
                "2025-02-28",
                "2028-02-29",
                "2028-02-28",
            ),
        ] {
            let mut task = Item {
                id: "series".into(),
                day: start.into(),
                repeat: rule.into(),
                anchor: date(start).unwrap().day(),
                ..Default::default()
            };
            let shows = |d: &str, t: &Item| {
                let result = occurrences(d, std::slice::from_ref(t)).unwrap();
                result["ids"][0] == "series"
            };
            assert!(!shows(start, &task));
            assert!(shows(next, &task) && shows(later, &task));
            assert!(!shows(absent, &task));
            task.complete(start, "v2");
            assert_eq!(task.day, next);
            assert!(!shows(next, &task) && shows(later, &task));
            task.done = true;
            assert!(!shows(later, &task));
        }
    }
}

#[derive(Clone, Debug, Serialize, Deserialize, Default)]
#[serde(default)]
pub struct Item {
    pub id: String,
    pub title: String,
    pub day: String, // local YYYY-MM-DD; empty = inbox
    pub minute: Option<u16>,
    pub minutes: u16,
    pub repeat: String,
    pub done: bool,
    pub version: String,
    anchor: u8,
}

impl Item {
    pub fn valid(&self) -> bool {
        !self.title.trim().is_empty()
            && self.title.len() <= 1024
            && (1..=1440).contains(&self.minutes)
            && self.minute.is_none_or(|m| m < 1440)
            && matches!(
                self.repeat.as_str(),
                "none" | "daily" | "weekdays" | "weekly" | "monthly" | "yearly"
            )
            && (date(&self.day).is_some()
                || (self.day.is_empty() && self.minute.is_none() && self.repeat == "none"))
    }

    fn complete(&mut self, today: &str, version: &str) {
        self.version = version.into();
        if self.repeat == "none" {
            self.done = !self.done;
            return;
        }
        let Some(mut d) = date(&self.day) else { return };
        let until = date(today).unwrap_or(d).max(d);
        if self.repeat == "daily" || self.repeat == "weekdays" {
            d = until;
        }
        if self.repeat == "weekly" {
            d += Duration::weeks((until - d).whole_weeks());
        }
        loop {
            let next = match self.repeat.as_str() {
                "yearly" | "monthly" => {
                    let m = if self.repeat == "yearly" {
                        d.month()
                    } else {
                        d.month().next()
                    };
                    let year = d.year() + i32::from(self.repeat == "yearly" || m == Month::January);
                    anchored(year, m, self.anchor)
                }
                "weekly" => d.checked_add(Duration::days(7)),
                _ => d.next_day(),
            };
            let Some(next) = next else {
                self.done = true;
                return;
            };
            d = next;
            if d > until
                && !(self.repeat == "weekdays"
                    && matches!(d.weekday(), Weekday::Saturday | Weekday::Sunday))
            {
                break;
            }
        }
        self.day = d.to_string();
    }
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Session {
    pub id: String,
    pub task: String,
    pub title: String,
    pub day: String,
    pub today: String,
    pub start: i64,
    pub end: i64,
    pub pause: Option<i64>,
    pub rest: u16,
    pub resting: bool,
}

#[derive(Clone, Default, Debug, Serialize, Deserialize)]
pub struct Board {
    pub tasks: BTreeMap<String, Item>,
    pub session: Option<Session>,
}

#[derive(Clone, Default, Debug, Serialize, Deserialize)]
#[serde(default)]
pub struct Command {
    pub op: String,
    pub task: Option<Item>,
    pub target: String,
    pub version: String,
    pub today: String,
    pub rest: u16,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Event {
    pub seq: u64,
    pub key: String,
    pub at: i64,
    pub command: Command,
}

impl Board {
    pub fn deadline(&self) -> Option<i64> {
        self.session
            .as_ref()
            .filter(|s| s.pause.is_none())
            .map(|s| s.end)
    }

    pub fn advance(&mut self, at: i64) -> bool {
        if self.deadline().is_none_or(|end| end > at) {
            return false;
        }
        let mut s = self.session.take().unwrap();
        if !s.resting {
            if let Some(t) = self.tasks.get_mut(&s.task) {
                if !t.done && t.day == s.day {
                    t.complete(&s.today, &s.id);
                }
            }
            s.start = s.end;
            s.end += i64::from(s.rest) * 60_000;
            if s.end > at {
                s.resting = true;
                s.id.push_str("-rest");
                self.session = Some(s);
            }
        }
        true
    }

    pub fn apply(&mut self, e: &Event) -> Result<(), &'static str> {
        self.advance(e.at);
        let c = &e.command;
        let stale = "This changed on another device. Check the latest plan.";
        match c.op.as_str() {
            "save" => {
                let mut item = c.task.clone().ok_or("Missing task")?;
                item.title = item.title.trim().into();
                if !item.valid() {
                    return Err(
                        "Check the title, date, start time and duration. Repeats need a date.",
                    );
                }
                if item.id.is_empty() {
                    item.id = e.key.clone();
                    if self.tasks.contains_key(&item.id) {
                        return Err(stale);
                    }
                    item.done = false;
                } else {
                    let old = self.tasks.get(&item.id).ok_or(stale)?;
                    if old.version != item.version {
                        return Err(stale);
                    }
                    item.done = old.done;
                    if old.day == item.day {
                        item.anchor = old.anchor
                    } else {
                        item.anchor = 0
                    }
                }
                if item.anchor == 0 || item.anchor > 31 {
                    item.anchor = date(&item.day).map(|d| d.day()).unwrap_or(1);
                }
                item.version = e.key.clone();
                if let Some(s) = self.session.as_mut().filter(|s| s.task == item.id) {
                    s.title.clone_from(&item.title);
                }
                self.tasks.insert(item.id.clone(), item);
            }
            "done" | "delete" => {
                let t = self.tasks.get_mut(&c.target).ok_or(stale)?;
                if t.version != c.version {
                    return Err(stale);
                }
                if c.op == "delete" {
                    self.tasks.remove(&c.target);
                } else {
                    t.complete(&c.today, &e.key);
                }
                if self
                    .session
                    .as_ref()
                    .is_some_and(|s| s.task == c.target && !s.resting)
                {
                    self.session = None
                }
            }
            "start" => {
                if self.session.is_some() {
                    return Err("Finish or stop the active session first.");
                }
                let t = self.tasks.get(&c.target).ok_or(stale)?;
                if t.done || c.version != t.version || !matches!(c.rest, 0 | 5 | 10) {
                    return Err(stale);
                }
                self.session = Some(Session {
                    id: e.key.clone(),
                    task: t.id.clone(),
                    title: t.title.clone(),
                    day: t.day.clone(),
                    today: c.today.clone(),
                    start: e.at,
                    end: e.at + i64::from(t.minutes) * 60_000,
                    pause: None,
                    rest: c.rest,
                    resting: false,
                });
            }
            "pause" | "resume" | "stop" => {
                let s = self
                    .session
                    .as_mut()
                    .filter(|s| s.id == c.target)
                    .ok_or(stale)?;
                match c.op.as_str() {
                    "pause" if s.pause.is_none() => s.pause = Some(e.at.max(s.start)),
                    "resume" if s.pause.is_some() => {
                        let gap = (e.at - s.pause.take().unwrap()).max(0);
                        s.start += gap;
                        s.end += gap;
                    }
                    "stop" => self.session = None,
                    _ => return Err(stale),
                }
            }
            _ => return Err("Unknown action"),
        }
        Ok(())
    }
}

#[derive(Serialize, Deserialize)]
pub struct Request {
    pub device: String,
    pub revision: String,
    pub events: Vec<Event>,
    pub seed: Option<Board>,
}

#[derive(Serialize, Deserialize)]
pub struct Reply {
    pub revision: String,
    pub board: Board,
    pub ack: u64,
    pub now: i64,
    pub conflict: bool,
}
