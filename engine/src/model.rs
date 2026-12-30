use serde::{Deserialize, Serialize};
use std::{
    collections::{BTreeMap, BTreeSet},
    fs,
    io::Write,
    path::Path,
    time::SystemTime,
};
use time::{macros::format_description, Date, Duration, Month, Weekday};

mod suggest;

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

// A six-week grid starts up to six days before the first of the month.
// Include every locale's possible grid, but only return previews for the selected day.
// A preview refers to the series, never to a second mutable task.
pub(crate) fn occurrences(day: &str, tasks: &[Item]) -> Result<serde_json::Value, String> {
    let selected = date(day).ok_or("Invalid agenda date")?;
    let first = selected.replace_day(1).map_err(|_| "Invalid agenda date")?;
    let mut ids = Vec::new();
    // Resolve each calendar date once. A filled dot needs no further series
    // checks, except on the selected date where every matching ID matters.
    let mut grid: Vec<_> = (-6..42)
        .filter_map(|delta| first.checked_add(Duration::days(delta)))
        .map(|d| (d, false))
        .collect();
    for t in tasks.iter().filter(|t| !t.done && t.repeat != "none") {
        let Some(start) = date(&t.day) else { continue };
        for (day, busy) in &mut grid {
            let d = *day;
            if d <= start || (*busy && d != selected) {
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
                *busy = true;
                if d == selected {
                    ids.push(&t.id);
                }
            }
        }
    }
    let busy: Vec<_> = grid
        .into_iter()
        .filter(|(_, busy)| *busy)
        .map(|(d, _)| d.to_string())
        .collect();
    Ok(serde_json::json!({"ids": ids, "busy": busy}))
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub struct Subtask {
    pub title: String,
    #[serde(default)]
    pub done: bool,
}

fn trim(text: &mut String) {
    let trimmed = text.trim();
    if trimmed.len() != text.len() {
        *text = trimmed.into();
    }
}

fn check_notes(text: &str) -> Result<(), &'static str> {
    if text.len() > 16_384 {
        return Err("Notes cannot exceed 16384 UTF-8 bytes.");
    }
    Ok(())
}

fn trim_subtasks(rows: &mut Vec<Subtask>) {
    rows.retain_mut(|row| {
        trim(&mut row.title);
        !row.title.is_empty()
    });
}

fn check_subtasks(rows: &[Subtask]) -> Result<(), &'static str> {
    if rows.len() > 64 {
        return Err("A task can have up to 64 subtasks.");
    }
    if rows.iter().any(|row| row.title.len() > 1024) {
        return Err("Subtask titles cannot exceed 1024 UTF-8 bytes.");
    }
    Ok(())
}

fn notes<'de, D: serde::Deserializer<'de>>(d: D) -> Result<String, D::Error> {
    let mut text =
        String::deserialize(d).map_err(|_| serde::de::Error::custom("Notes must be text."))?;
    trim(&mut text);
    check_notes(&text).map_err(serde::de::Error::custom)?;
    Ok(text)
}

fn subtasks<'de, D: serde::Deserializer<'de>>(d: D) -> Result<Vec<Subtask>, D::Error> {
    let mut rows = Vec::<Subtask>::deserialize(d).map_err(|_| {
        serde::de::Error::custom("Subtasks must be a list with text titles and boolean checkmarks.")
    })?;
    trim_subtasks(&mut rows);
    check_subtasks(&rows).map_err(serde::de::Error::custom)?;
    Ok(rows)
}

#[derive(Clone, Debug, Serialize, Deserialize, Default)]
#[serde(default)]
pub struct Item {
    pub id: String,
    pub title: String,
    #[serde(deserialize_with = "notes")]
    pub notes: String,
    #[serde(rename = "resumeNote", deserialize_with = "notes")]
    pub resume_note: String,
    #[serde(deserialize_with = "subtasks")]
    pub subtasks: Vec<Subtask>,
    #[serde(skip)]
    omitted_notes: bool,
    #[serde(skip)]
    omitted_resume_note: bool,
    #[serde(skip)]
    omitted_subtasks: bool,
    pub day: String, // local YYYY-MM-DD; empty = inbox
    pub minute: Option<u16>,
    pub minutes: u16, // zero = no estimate; starting a timer never fills it in
    pub repeat: String,
    pub done: bool,
    pub version: String,
    anchor: u8,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub completed_on: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    series: Option<String>,
}

impl Item {
    pub fn needs_flexible_focus(&self) -> bool {
        self.minutes == 0 || !self.resume_note.is_empty()
    }

    pub fn focus_minutes(&self) -> u16 {
        if self.minutes == 0 {
            25
        } else {
            self.minutes
        }
    }

    pub fn has_details(&self) -> bool {
        !self.notes.is_empty() || !self.resume_note.is_empty() || !self.subtasks.is_empty()
    }

    fn details_conflict(&self, stored: &Self) -> bool {
        self.has_details()
            && (self.notes != stored.notes
                || self.resume_note != stored.resume_note
                || self.subtasks != stored.subtasks)
    }

    pub fn valid(&self) -> bool {
        self.validate().is_ok()
    }

    fn validate(&self) -> Result<(), &'static str> {
        check_notes(&self.notes)?;
        check_notes(&self.resume_note)?;
        check_subtasks(&self.subtasks)?;
        if self.title.trim().is_empty() {
            return Err("Enter a task title.");
        }
        if self.title.len() > 1024 {
            return Err("Task titles cannot exceed 1024 UTF-8 bytes.");
        }
        if self.minutes <= 1440
            && self.minute.is_none_or(|m| m < 1440)
            && matches!(
                self.repeat.as_str(),
                "none" | "daily" | "weekdays" | "weekly" | "monthly" | "yearly"
            )
            && (date(&self.day).is_some()
                || (self.day.is_empty() && self.minute.is_none() && self.repeat == "none"))
        {
            Ok(())
        } else {
            Err("Check the date, start time and duration. Repeats need a date.")
        }
    }

    fn complete(&mut self, today: &str, version: &str) {
        self.version = version.into();
        // A completed one-off can acquire a repeat rule in the editor.
        // Its next checkbox action must still reopen it on the same date.
        if self.repeat == "none" || self.done {
            self.done = !self.done;
            self.completed_on = (self.done
                && !self.day.is_empty()
                && self.day.as_str() < today
                && date(today).is_some())
            .then(|| today.to_owned());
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
        // The previous occurrence's handoff is retained in its history snapshot.
        self.resume_note.clear();
        for row in &mut self.subtasks {
            row.done = false;
        }
    }
}

pub const COUNTDOWN_MS: i64 = 5_000;

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Session {
    pub id: String,
    pub task: String,
    pub title: String,
    pub day: String,
    pub today: String,
    pub start: i64,
    /// Start of the current uninterrupted run. `start` shifts on resume.
    #[serde(default)]
    pub since: Option<i64>,
    pub end: i64,
    /// Stopwatches have no deadline. `end` remains zero, including on resume.
    #[serde(default, rename = "countUp")]
    pub count_up: bool,
    pub pause: Option<i64>,
    pub rest: u16,
    pub resting: bool,
    // Old sessions and queued events keep their original deadlines.
    #[serde(default)]
    pub countdown: bool,
    #[serde(default)]
    pub preparing: bool,
    #[serde(default, rename = "keepOpen")]
    pub keep_open: bool,
    /// Planned focus minutes after this interval. Never includes rest or lead-ins.
    #[serde(default, rename = "remainingFocus")]
    pub remaining_focus: u16,
}

impl Session {
    pub fn needs_focus_support(&self) -> bool {
        self.remaining_focus > 0 || self.keep_open || self.count_up
    }

    fn through(&self, at: i64) -> i64 {
        if self.count_up {
            at
        } else {
            at.min(self.end)
        }
    }

    pub fn planned_end(&self) -> i64 {
        let blocks = i64::from(self.remaining_focus.div_ceil(30));
        self.end
            + if self.resting {
                0
            } else {
                self.break_duration()
            }
            + i64::from(self.remaining_focus) * 60_000
            + blocks * (self.break_duration() + if self.countdown { COUNTDOWN_MS } else { 0 })
    }

    fn next_focus(&mut self, at: i64) {
        let minutes = self.remaining_focus.min(30);
        // Each phase needs a stable ID for its history span and delayed controls.
        let root = self.id.trim_end_matches("-rest").split(':').next().unwrap();
        self.id = format!("{root}:{}", self.remaining_focus);
        self.remaining_focus -= minutes;
        self.resting = false;
        self.pause = None;
        self.preparing = self.countdown;
        self.start = at + if self.countdown { COUNTDOWN_MS } else { 0 };
        self.since = Some(self.start);
        self.end = self.start + i64::from(minutes) * 60_000;
    }

    pub fn break_duration(&self) -> i64 {
        if self.rest == 0 {
            return 0;
        }
        i64::from(self.rest) * 60_000 + if self.countdown { COUNTDOWN_MS } else { 0 }
    }
}

#[derive(Clone, Default, Debug, Serialize, Deserialize)]
pub struct Board {
    pub tasks: BTreeMap<String, Item>,
    pub session: Option<Session>,
    #[serde(default)]
    pub history: History,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
struct Span {
    task: String,
    title: String,
    from: i64,
    to: i64,
}

#[derive(Clone, Default, Debug, Serialize, Deserialize)]
pub struct History {
    // The closing event (or the timer ID at expiry) is the same on every device.
    spans: BTreeMap<String, Span>,
    completed: BTreeMap<String, Item>,
    // Only the latest, untouched successor can be rolled back. The displayed
    // completion date can differ from the scheduled day for overdue work.
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    reversible: BTreeMap<String, PriorOccurrence>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
struct PriorOccurrence {
    day: String,
    version: String,
}

impl History {
    pub(crate) fn reversible(&self) -> BTreeMap<&str, &str> {
        self.reversible
            .iter()
            .map(|(id, prior)| (id.as_str(), prior.version.as_str()))
            .collect()
    }

    pub fn import(&mut self, other: &Self, undone: &BTreeSet<String>) -> bool {
        let mut conflict = false;
        for (key, span) in &other.spans {
            self.spans
                .entry(key.clone())
                .or_insert_with(|| span.clone());
        }
        for (key, item) in &other.completed {
            if undone.contains(key) {
                continue;
            }
            let stored = self
                .completed
                .entry(key.clone())
                .or_insert_with(|| item.clone());
            conflict |= item.details_conflict(stored);
        }
        conflict
    }

    fn record(&mut self, s: &Session, at: i64, key: &str) {
        let from = s.since.unwrap_or(s.start);
        let to = s.through(at);
        if !s.resting && s.pause.is_none() && from < to {
            self.spans.insert(
                key.into(),
                Span {
                    task: s.task.clone(),
                    title: s.title.clone(),
                    from,
                    to,
                },
            );
        }
    }

    fn complete(&mut self, t: &mut Item, today: &str, key: &str) {
        if t.repeat != "none" && !t.done {
            self.reversible.insert(
                t.id.clone(),
                PriorOccurrence {
                    day: t.day.clone(),
                    version: t.version.clone(),
                },
            );
            let mut snapshot = t.clone();
            snapshot.series = Some(t.id.clone());
            snapshot.id = format!("history:{key}");
            snapshot.version = snapshot.id.clone();
            snapshot.done = true;
            if date(today).is_some() && snapshot.day.as_str() < today {
                snapshot.day = today.into();
            }
            self.completed.insert(key.into(), snapshot);
        }
        t.complete(today, key);
    }
}

// A save from an older editor can omit detail fields. Keep that distinction
// through pending-event persistence and replay, but always return all fields
// on the board (including tasks loaded from older files).
mod save_task {
    use super::*;
    use serde_json::Value;

    pub fn deserialize<'de, D: serde::Deserializer<'de>>(d: D) -> Result<Option<Item>, D::Error> {
        let Some(value) = Option::<Value>::deserialize(d)? else {
            return Ok(None);
        };
        let omitted_notes = value.get("notes").is_none();
        let omitted_resume_note = value.get("resumeNote").is_none();
        let omitted_subtasks = value.get("subtasks").is_none();
        let mut task: Item = serde_json::from_value(value).map_err(serde::de::Error::custom)?;
        task.omitted_notes = omitted_notes;
        task.omitted_resume_note = omitted_resume_note;
        task.omitted_subtasks = omitted_subtasks;
        Ok(Some(task))
    }

    pub fn serialize<S: serde::Serializer>(task: &Option<Item>, s: S) -> Result<S::Ok, S::Error> {
        let Some(t) = task
            .as_ref()
            .filter(|t| t.omitted_notes || t.omitted_resume_note || t.omitted_subtasks)
        else {
            return task.serialize(s);
        };
        let mut value = serde_json::to_value(t).map_err(serde::ser::Error::custom)?;
        if let Value::Object(fields) = &mut value {
            if t.omitted_notes {
                fields.remove("notes");
            }
            if t.omitted_resume_note {
                fields.remove("resumeNote");
            }
            if t.omitted_subtasks {
                fields.remove("subtasks");
            }
        }
        value.serialize(s)
    }
}

#[derive(Clone, Default, Debug, Serialize, Deserialize)]
#[serde(default)]
pub struct Command {
    pub op: String,
    #[serde(with = "save_task")]
    pub task: Option<Item>,
    #[serde(rename = "restoreAnchor", skip_serializing_if = "std::ops::Not::not")]
    pub restore_anchor: bool,
    pub target: String,
    // Timer Finish is conditional on this exact session. Ordinary task-list
    // checkmarks and pre-existing events have no session precondition.
    #[serde(rename = "expectedSession", skip_serializing_if = "Option::is_none")]
    pub expected_session: Option<String>,
    pub version: String,
    pub today: String,
    pub rest: u16,
    pub minutes: u16,
    #[serde(rename = "countUp")]
    pub count_up: bool,
    pub countdown: bool,
    pub keep_open: bool,
    pub intervals: bool,
    pub cancel_intervals: bool,
}

impl Command {
    pub(crate) fn sync_format(&self) -> SyncFormat {
        if self.expected_session.is_some() {
            SyncFormat::GuardedFinish
        } else if self.count_up || self.task.as_ref().is_some_and(Item::needs_flexible_focus) {
            SyncFormat::Flexible
        } else if self.keep_open
            || self.intervals
            || self.cancel_intervals
            || (self.op == "start" && self.minutes > 0)
        {
            SyncFormat::Focus
        } else if self.task.as_ref().is_some_and(Item::has_details) {
            SyncFormat::Details
        } else {
            SyncFormat::Plain
        }
    }
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Event {
    pub seq: u64,
    pub key: String,
    pub at: i64,
    pub command: Command,
}

#[derive(Default, Serialize)]
#[serde(rename_all = "camelCase")]
struct FocusTotal {
    task: String,
    title: String,
    ms: i64,
    display_ms: i64,
    #[serde(skip)]
    last: i64,
    running: bool,
    free: bool,
}

impl Board {
    pub fn sync_format(&self) -> SyncFormat {
        if self.needs_flexible_focus() {
            SyncFormat::Flexible
        } else if self
            .session
            .as_ref()
            .is_some_and(Session::needs_focus_support)
        {
            SyncFormat::Focus
        } else if self.has_details() {
            SyncFormat::Details
        } else {
            SyncFormat::Plain
        }
    }

    pub fn needs_flexible_focus(&self) -> bool {
        self.session.as_ref().is_some_and(|s| s.count_up)
            || self
                .tasks
                .values()
                .chain(self.history.completed.values())
                .any(Item::needs_flexible_focus)
    }

    // Downlevel clients require a positive duration, even for archived repeats.
    // Only adapt the reply's copy; the relay retains the original task.
    pub fn use_legacy_estimates(&mut self) {
        for item in self
            .tasks
            .values_mut()
            .chain(self.history.completed.values_mut())
        {
            item.minutes = item.focus_minutes();
        }
    }

    pub fn has_details(&self) -> bool {
        self.tasks
            .values()
            .chain(self.history.completed.values())
            .any(Item::has_details)
    }

    // Only a newly imported series can bring its undo record. A backup must
    // never make an already edited successor reversible again.
    pub fn import_task(&mut self, task: &Item, history: &History) -> bool {
        if let Some(stored) = self.tasks.get(&task.id) {
            return task.details_conflict(stored);
        }
        if let Some(prior) = history.reversible.get(&task.id) {
            if self
                .history
                .completed
                .get(&task.version)
                .is_some_and(|snapshot| snapshot.series.as_ref() == Some(&task.id))
            {
                self.history
                    .reversible
                    .insert(task.id.clone(), prior.clone());
            }
        }
        self.tasks.insert(task.id.clone(), task.clone());
        false
    }

    // The client supplies consecutive local midnights (including 23/25-hour days).
    // Only send this day's totals and completed repeats across the native bridge.
    pub fn day_log(&self, day: &str, from: i64, to: i64, now: i64) -> serde_json::Value {
        let mut entries = BTreeMap::<&str, FocusTotal>::new();
        let mut total = 0;
        for span in self.history.spans.values() {
            let ms = span.to.min(to).saturating_sub(span.from.max(from));
            if ms <= 0 {
                continue;
            }
            let row = entries.entry(&span.task).or_default();
            if row.title.is_empty() {
                row.title = self
                    .tasks
                    .get(&span.task)
                    .map_or(&span.title, |t| &t.title)
                    .clone();
            }
            row.ms += ms;
            row.last = row.last.max(span.to.min(to));
            total += ms;
        }
        if let Some(s) = self
            .session
            .as_ref()
            .filter(|s| !s.resting && s.pause.is_none())
        {
            let start = s.since.unwrap_or(s.start).max(from);
            let end = s.through(to);
            if start < end && start <= now {
                let ms = now.min(end) - start;
                let row = entries.entry(&s.task).or_default();
                row.title.clone_from(&s.title);
                row.ms += ms;
                row.last = now.min(end);
                total += ms;
                row.running = now < end;
            }
        }
        if let Some(free) = entries.get_mut("") {
            free.free = true;
            free.title = "Other".into();
        }
        for (id, entry) in &mut entries {
            entry.task = (*id).into();
        }
        // Link by identity, never title. Older snapshots can still be linked by
        // their completion event or the interval closed by that event.
        let mut completed = Vec::new();
        for (key, item) in &self.history.completed {
            if item.day != day {
                continue;
            }
            let mut snapshot = item.clone();
            if snapshot.series.is_none() {
                snapshot.series =
                    self.history
                        .spans
                        .get(key)
                        .map(|s| s.task.clone())
                        .or_else(|| {
                            self.tasks
                                .values()
                                .find(|t| t.version == *key)
                                .map(|t| t.id.clone())
                        });
            }
            if let Some(row) = snapshot
                .series
                .as_deref()
                .and_then(|id| entries.get_mut(id))
            {
                row.task.clone_from(&snapshot.id);
            }
            completed.push(snapshot);
        }
        let mut rows: Vec<_> = entries.into_values().collect();
        // Carry fractional seconds forward instead of truncating every row.
        // The live row goes last so it ticks with the total without changing
        // any finished labels. The ledger keeps exact milliseconds.
        rows.sort_by_key(|row| (row.running, row.last));
        let mut carry = 0;
        for row in &mut rows {
            row.display_ms = row.ms + carry;
            carry = row.display_ms % 1000;
        }
        rows.sort_by(|a, b| b.ms.cmp(&a.ms).then_with(|| a.title.cmp(&b.title)));
        let until = if self
            .session
            .as_ref()
            .is_some_and(|s| s.count_up && s.pause.is_none())
        {
            to
        } else {
            self.deadline().unwrap_or(now).min(to)
        };
        serde_json::json!({"completed":completed, "entries":rows, "total":total, "asOf":now,
            "until":until})
    }

    pub fn deadline(&self) -> Option<i64> {
        self.session
            .as_ref()
            .filter(|s| s.pause.is_none() && !s.count_up)
            .map(|s| if s.preparing { s.start } else { s.end })
    }

    pub fn advance(&mut self, at: i64) -> bool {
        if self.deadline().is_none_or(|end| end > at) {
            return false;
        }
        let mut s = self.session.take().unwrap();
        // A sleeping device may cross several deadlines. Anchor each interval to
        // the previous deadline so every synced device records identical spans.
        while at >= s.end {
            if s.resting {
                if s.remaining_focus == 0 {
                    return true;
                }
                s.next_focus(s.end);
                continue;
            }
            self.history.record(&s, s.end, &s.id);
            if !s.keep_open && s.remaining_focus == 0 {
                if let Some(t) = self.tasks.get_mut(&s.task) {
                    if !t.done && t.day == s.day {
                        self.history.complete(t, &s.today, &s.id);
                    }
                }
            }
            if s.rest == 0 {
                return true;
            }
            s.end += s.break_duration();
            s.start = s.end - i64::from(s.rest) * 60_000;
            s.since = Some(s.start);
            s.resting = true;
            s.id.push_str("-rest");
        }
        s.preparing = at < s.start;
        self.session = Some(s);
        true
    }

    pub fn apply(&mut self, e: &Event) -> Result<(), &'static str> {
        self.advance(e.at);
        let c = &e.command;
        // Local auto-completion can invalidate an open editor just like a remote edit.
        let stale = "The plan changed. Check the latest version and try again.";
        match c.op.as_str() {
            "save" => {
                let mut item = c.task.clone().ok_or("Missing task")?;
                item.series = None;
                trim(&mut item.title);
                trim(&mut item.notes);
                trim(&mut item.resume_note);
                trim_subtasks(&mut item.subtasks);
                item.validate()?;
                if item.id.is_empty() {
                    item.completed_on = None;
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
                    if item.omitted_notes {
                        item.notes.clone_from(&old.notes);
                    }
                    if item.omitted_resume_note {
                        item.resume_note.clone_from(&old.resume_note);
                    }
                    if item.omitted_subtasks {
                        item.subtasks.clone_from(&old.subtasks);
                    }
                    item.done = old.done;
                    item.completed_on = old.completed_on.clone().filter(|_| item.day == old.day);
                    // Undoing Move to today saves the earlier occurrence with
                    // its original anchor. A February 28 occurrence may still
                    // belong to a series scheduled for the 31st.
                    let restores_short_month = c.restore_anchor
                        && item.day < old.day
                        && item.repeat == old.repeat
                        && matches!(item.repeat.as_str(), "monthly" | "yearly")
                        && item.anchor <= 31
                        && date(&item.day).is_some_and(|d| {
                            item.anchor > d.day()
                                && anchored(d.year(), d.month(), item.anchor) == Some(d)
                        });
                    if old.day == item.day {
                        item.anchor = old.anchor;
                    } else if !restores_short_month {
                        item.anchor = 0;
                    }
                }
                item.omitted_notes = false;
                item.omitted_resume_note = false;
                item.omitted_subtasks = false;
                if item.anchor == 0 || item.anchor > 31 {
                    item.anchor = date(&item.day).map(|d| d.day()).unwrap_or(1);
                }
                item.version = e.key.clone();
                if let Some(s) = self.session.as_mut().filter(|s| s.task == item.id) {
                    s.title.clone_from(&item.title);
                }
                self.history.reversible.remove(&item.id);
                self.tasks.insert(item.id.clone(), item);
            }
            "undoRepeat" => {
                let t = self.tasks.get_mut(&c.target).ok_or(stale)?;
                let prior = self.history.reversible.get(&c.target).ok_or(stale)?;
                if t.version != c.version
                    || self
                        .session
                        .as_ref()
                        .is_some_and(|s| s.task == c.target && !s.resting)
                {
                    return Err(stale);
                }
                // Retract exactly this completion. Never unwind time already worked.
                let snapshot = self.history.completed.remove(&t.version).ok_or(stale)?;
                t.day.clone_from(&prior.day);
                t.done = false;
                t.notes = snapshot.notes;
                t.resume_note = snapshot.resume_note;
                t.subtasks = snapshot.subtasks;
                self.history.reversible.remove(&c.target);
                t.version.clone_from(&e.key);
            }
            "done" | "delete" => {
                let t = self.tasks.get_mut(&c.target).ok_or(stale)?;
                if t.version != c.version {
                    return Err(stale);
                }
                if let Some(expected) = &c.expected_session {
                    if t.done
                        || !self
                            .session
                            .as_ref()
                            .is_some_and(|s| !s.resting && s.task == c.target && s.id == *expected)
                    {
                        return Err(stale);
                    }
                }
                self.history.reversible.remove(&c.target);
                if c.op == "delete" {
                    self.tasks.remove(&c.target);
                } else {
                    self.history.complete(t, &c.today, &e.key);
                }
                if self
                    .session
                    .as_ref()
                    .is_some_and(|s| s.task == c.target && (!s.resting || s.remaining_focus > 0))
                {
                    self.history
                        .record(&self.session.take().unwrap(), e.at, &e.key);
                }
            }
            "start" | "free" => {
                if self.session.is_some() {
                    return Err("Finish or stop the active session first.");
                }
                let (task, title, day, minutes) = if c.op == "free" {
                    if !c.count_up && !(1..=1440).contains(&c.minutes) {
                        return Err("Invalid focus duration");
                    }
                    let title = if c.count_up { "Stopwatch" } else { "Pomodoro" };
                    (String::new(), title.into(), c.today.clone(), c.minutes)
                } else {
                    let t = self.tasks.get(&c.target).ok_or(stale)?;
                    if t.done || c.version != t.version {
                        return Err(stale);
                    }
                    // An explicit session length leaves the task's estimate intact.
                    let minutes = match c.minutes {
                        0 => t.focus_minutes(),
                        1..=1440 => c.minutes,
                        _ => return Err("Invalid focus duration"),
                    };
                    (t.id.clone(), t.title.clone(), t.day.clone(), minutes)
                };
                if !matches!(c.rest, 0 | 5 | 10) {
                    return Err(stale);
                }
                self.history.reversible.remove(&task);
                let countdown = c.countdown && !c.count_up;
                let rest = if c.count_up { 0 } else { c.rest };
                let start = e.at + if countdown { COUNTDOWN_MS } else { 0 };
                let remaining_focus = if c.intervals && rest > 0 {
                    minutes.saturating_sub(30)
                } else {
                    0
                };
                self.session = Some(Session {
                    id: e.key.clone(),
                    task,
                    title,
                    day,
                    today: c.today.clone(),
                    start,
                    since: Some(start),
                    end: if c.count_up {
                        0
                    } else {
                        start + i64::from(minutes - remaining_focus) * 60_000
                    },
                    count_up: c.count_up,
                    pause: None,
                    rest,
                    resting: false,
                    countdown,
                    preparing: countdown,
                    keep_open: (c.keep_open || c.count_up) && c.op == "start",
                    remaining_focus,
                });
            }
            "pause" | "resume" | "stop" => {
                let s = self
                    .session
                    .as_mut()
                    .filter(|s| s.id == c.target)
                    .ok_or(stale)?;
                match c.op.as_str() {
                    "pause" if s.pause.is_none() => {
                        self.history.record(s, e.at, &e.key);
                        s.pause = Some(if s.preparing {
                            e.at.max(s.start - COUNTDOWN_MS)
                        } else {
                            e.at.max(s.since.unwrap_or(s.start))
                        });
                    }
                    "resume" if s.pause.is_some() => {
                        let paused = s.pause.take().unwrap();
                        let gap = (e.at - paused).max(0);
                        s.start += gap;
                        s.since = Some(s.start.max(e.at.max(paused)));
                        if !s.count_up {
                            s.end += gap;
                        }
                    }
                    "stop" if s.resting && s.remaining_focus > 0 && !c.cancel_intervals => {
                        s.next_focus(e.at);
                    }
                    "stop" => {
                        self.history.record(s, e.at, &e.key);
                        self.session = None;
                    }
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

// A capability flag alone would be ignored by older relays. The envelope
// makes them reject a protected request before importing a seed or advancing
// the event acknowledgement. It also stops a downgraded relay from rewriting
// a database containing details. Ordinary plans keep the original format.
#[derive(Serialize, Deserialize)]
#[serde(untagged)]
pub enum SyncEnvelope<T> {
    WithGuardedFinish { guarded_finish: T },
    WithFlexibleFocus { flexible_focus: T },
    WithFocus { focus_sessions: T },
    WithDetails { task_details: T },
    Plain(T),
}

// Formats are cumulative. A batch must use its newest required format.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum SyncFormat {
    Plain,
    Details,
    Focus,
    Flexible,
    GuardedFinish,
}

impl SyncFormat {
    pub fn wrap<T>(self, data: T) -> SyncEnvelope<T> {
        match self {
            Self::GuardedFinish => SyncEnvelope::WithGuardedFinish {
                guarded_finish: data,
            },
            Self::Flexible => SyncEnvelope::WithFlexibleFocus {
                flexible_focus: data,
            },
            Self::Focus => SyncEnvelope::WithFocus {
                focus_sessions: data,
            },
            Self::Details => SyncEnvelope::WithDetails { task_details: data },
            Self::Plain => SyncEnvelope::Plain(data),
        }
    }
}

impl<T> SyncEnvelope<T> {
    pub fn into_inner(self) -> T {
        match self {
            Self::WithGuardedFinish { guarded_finish } => guarded_finish,
            Self::WithFlexibleFocus { flexible_focus } => flexible_focus,
            Self::WithFocus { focus_sessions } => focus_sessions,
            Self::WithDetails { task_details } => task_details,
            Self::Plain(data) => data,
        }
    }
}

pub const SYNC_LIMIT: usize = 8 << 20;

#[derive(Serialize, Deserialize)]
pub struct Reply {
    #[serde(default)]
    pub flexible_focus: bool,
    #[serde(default)]
    pub history_sync: bool,
    #[serde(default)]
    pub repeat_undo: bool,
    #[serde(default)]
    pub task_details: bool,
    pub revision: String,
    pub board: Board,
    pub ack: u64,
    pub now: i64,
    pub conflict: bool,
}

#[cfg(test)]
mod calendar_tests {
    use super::*;

    #[test]
    fn month_dots_cover_leading_and_trailing_weeks_without_extra_previews() {
        let task = Item {
            id: "series".into(),
            day: "2026-11-01".into(),
            repeat: "daily".into(),
            ..Default::default()
        };
        let weekly = Item {
            id: "weekday".into(),
            day: "2026-12-08".into(),
            repeat: "weekly".into(),
            ..Default::default()
        };
        let result = occurrences("2026-12-15", &[task, weekly]).unwrap();
        assert_eq!(result["busy"][0], "2026-11-25");
        assert_eq!(result["busy"][47], "2027-01-11");
        assert_eq!(result["busy"].as_array().unwrap().len(), 48);
        assert_eq!(result["ids"], serde_json::json!(["series", "weekday"]));
    }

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
