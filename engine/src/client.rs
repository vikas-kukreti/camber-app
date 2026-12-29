use crate::*;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::{
    ffi::{c_char, CStr, CString},
    fs,
    path::PathBuf,
    sync::{Condvar, Mutex, Once, OnceLock},
    thread,
    time::Duration,
};

const UPDATE_RELAY: &str =
    "Update your sync relay to sync this plan. Your changes are saved on this device.";
const CHECK_TOKEN: &str =
    "The server rejected the pairing token. Check the token in Sync devices. Your changes are saved here.";
const QUEUE_WARNING_MS: i64 = 30_000;
const QUEUE_WARNING: &str =
    "Changes are still queued on this device. Check your connection and server URL. Camber will retry automatically.";
const CONFLICT: &str = "An action conflicted with a more recent change. Review your plan.";
const SIZE_LIMIT: &str = "This plan exceeds the sync relay's size limit.";

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum SyncError {
    Network,
    Token,
    Unconfirmed,
    Blocked(&'static str),
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Connection {
    Checking,
    Online,
    Failed(SyncError),
}

fn keep_open_default() -> bool {
    true
}

fn validate_connection(server: &str, token: &str) -> Result<(), &'static str> {
    if server.is_empty() && token.is_empty() {
        return Ok(());
    }
    if server.is_empty() || token.is_empty() {
        return Err("Enter a full server URL and pairing token.");
    }
    const BAD_URL: &str = "Enter a full server URL starting with https:// or http://.";
    let uri: ureq::http::Uri = server.parse().map_err(|_| BAD_URL)?;
    let authority = uri.authority().ok_or(BAD_URL)?;
    let host = authority.host();
    if !matches!(uri.scheme_str(), Some("http" | "https")) || host.is_empty() {
        return Err(BAD_URL);
    }
    if authority.as_str().contains('@') || server.contains(['?', '#']) {
        return Err("Remove credentials, query parameters and fragments from the server URL.");
    }
    if host.starts_with('[')
        && host
            .trim_matches(['[', ']'])
            .parse::<std::net::Ipv6Addr>()
            .is_err()
    {
        return Err(BAD_URL);
    }
    if host != authority.as_str() && authority.port_u16().is_none_or(|port| port == 0) {
        return Err("Use a server port between 1 and 65535.");
    }
    if token.chars().any(char::is_control) {
        return Err("Remove line breaks and control characters from the pairing token.");
    }
    if token.len() < 24 {
        return Err("The pairing token must be at least 24 characters.");
    }
    Ok(())
}

// Retain the last confirmed relay's outbox while a new URL is unverified.
// Returning after a failed pairing must still replay edits, including deletes,
// against the original device's sequence.
#[derive(Clone, Serialize, Deserialize)]
struct PreviousRelay {
    url: String,
    device: String,
    seq: u64,
    pending: Vec<Event>,
    legacy_relay: bool,
}

#[derive(Clone, Default, Serialize, Deserialize)]
struct Disk {
    device: String,
    board: Board,
    pending: Vec<Event>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    queued_since: Option<i64>,
    #[serde(default)]
    seed: Option<Board>,
    #[serde(default)]
    paired: bool,
    #[serde(default)]
    paired_url: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    previous_relay: Option<PreviousRelay>,
    #[serde(default)]
    legacy_relay: bool,
    #[serde(default)]
    repeat_undo: bool,
    seq: u64,
    url: String,
    token: String,
    revision: String,
    offset: i64,
    rest: u16,
    #[serde(default)]
    muted: bool,
    // Local wall-clock minutes; -1 disables reminders on this device.
    #[serde(default)]
    reminder: Option<i16>,
    // Older plans may have an explicit false. Do not change a saved preference.
    #[serde(default = "keep_open_default", alias = "keepOpen")]
    keep_open: bool,
    #[serde(default)]
    intervals: bool,
    #[serde(default)]
    goal: u16,
}

struct Runtime {
    path: PathBuf,
    disk: Disk,
    visible: bool,
    connection: Connection,
    generation: u64,
    poll_agent: Option<ureq::Agent>,
    write_agent: Option<ureq::Agent>,
    queue_delayed: bool,
    conflict: bool,
    serial: u64,
    break_prompt: Option<String>,
    continue_task: Option<String>,
}
struct Client {
    state: Mutex<Runtime>,
    changed: Condvar,
}

impl Disk {
    fn pair(&mut self, url: &str) {
        // Disconnect only clears credentials. A token correction, restart or
        // return to the same URL must never re-import a stale local snapshot.
        if url.is_empty() || self.paired_url == url {
            return;
        }
        if let Some(previous) = self.previous_relay.take() {
            self.device = previous.device;
            self.seq = previous.seq;
            self.paired_url = previous.url;
            self.legacy_relay = previous.legacy_relay;
            self.seed = None;
            let edits = std::mem::replace(&mut self.pending, previous.pending);
            for mut event in edits {
                self.seq += 1;
                event.seq = self.seq;
                self.pending.push(event);
            }
            if self.paired_url == url {
                return;
            }
        }
        if self.paired && self.seed.is_none() && !self.paired_url.is_empty() {
            self.previous_relay = Some(PreviousRelay {
                url: std::mem::take(&mut self.paired_url),
                device: std::mem::take(&mut self.device),
                seq: self.seq,
                pending: std::mem::take(&mut self.pending),
                legacy_relay: self.legacy_relay,
            });
        }
        // The snapshot already incorporates every old pending edit. Use a
        // fresh identity on a different server and queue only later edits.
        if self.paired {
            self.device = id();
        }
        self.paired = true;
        self.paired_url = url.to_owned();
        self.legacy_relay = false;
        self.seq = 0;
        self.pending.clear();
        self.seed = Some(self.board.clone());
    }

    fn queued(&self) -> bool {
        self.seed.is_some() || !self.pending.is_empty()
    }

    fn track_queue(&mut self, at: i64) {
        // Keep one device-clock timestamp across edits and restarts. Older
        // stores have only event timestamps, which include the relay offset.
        if !self.queued() {
            self.queued_since = None;
        } else if self.queued_since.is_none_or(|since| since > at) {
            let first = self
                .pending
                .first()
                .map(|e| e.at.saturating_sub(self.offset));
            self.queued_since = Some(first.unwrap_or(at).min(at));
        }
    }

    fn sync_format(&self) -> SyncFormat {
        let mut format = self.board.sync_format();
        if let Some(seed) = &self.seed {
            format = format.max(seed.sync_format());
        }
        // The visible board may no longer contain a queued creation or timer.
        for event in &self.pending {
            if format == SyncFormat::GuardedFinish {
                break;
            }
            format = format.max(event.command.sync_format());
        }
        format
    }

    fn can_undo_repeat(&self) -> bool {
        !self.paired || self.repeat_undo
    }

    fn apply(&mut self, command: Command, at: i64) -> Result<(), String> {
        let event = Event {
            command,
            at,
            seq: self.seq + 1,
            key: id(),
        };
        self.board.apply(&event)?;
        if self.paired {
            self.seq = event.seq;
            self.pending.push(event);
        }
        Ok(())
    }
}
static CLIENT: OnceLock<Client> = OnceLock::new();
static NETWORK: Once = Once::new();

impl Runtime {
    fn new(path: PathBuf, mut disk: Disk) -> Self {
        // Older connected plans stored the URL only alongside the token.
        if disk.paired_url.is_empty() && !disk.url.is_empty() {
            disk.paired_url.clone_from(&disk.url);
        }
        disk.track_queue(now());
        Self {
            path,
            disk,
            visible: true,
            connection: Connection::Checking,
            generation: 0,
            poll_agent: None,
            write_agent: None,
            queue_delayed: false,
            conflict: false,
            serial: 1,
            break_prompt: None,
            continue_task: None,
        }
    }

    fn clock(&self) -> i64 {
        now() + self.disk.offset
    }
    fn recheck(&mut self) {
        // Cancel the held poll, including its socket. Let the single writer
        // finish any in-flight batch and process its acknowledgement once.
        if let Some(poll) = self.poll_agent.take() {
            poll.shutdown();
        }
        self.write_agent = None;
        self.connection = Connection::Checking;
    }
    fn queue_deadline(&self) -> Option<i64> {
        if self.queue_delayed || self.disk.url.is_empty() {
            return None;
        }
        self.disk
            .queued_since
            .map(|t| t.saturating_add(QUEUE_WARNING_MS))
    }
    fn sync_status(&self) -> (&'static str, &'static str, &'static str) {
        if self.disk.url.is_empty() {
            return (
                "On device",
                "Use the same server and pairing token on each device.",
                "",
            );
        }
        let (status, detail) = match self.connection {
            Connection::Failed(SyncError::Token) => return ("Check token", CHECK_TOKEN, CHECK_TOKEN),
            Connection::Failed(SyncError::Blocked(issue)) => return ("Offline", issue, issue),
            Connection::Failed(SyncError::Unconfirmed) => (
                "Offline",
                "The server didn't confirm sync. Check the server URL. Camber will retry automatically.",
            ),
            Connection::Failed(SyncError::Network) => (
                "Offline",
                if self.disk.queued() {
                    "Changes are queued on this device. Check your connection and server URL. Camber will retry automatically."
                } else {
                    "Can't reach the server. Check your connection and server URL. Camber will retry automatically."
                },
            ),
            Connection::Checking => ("Sending", "Checking the server and pairing token…"),
            Connection::Online if self.disk.queued() => ("Sending", "Syncing your changes…"),
            Connection::Online => ("Live", "Connected to the server. Your plan is up to date."),
        };
        if self.queue_delayed {
            (status, QUEUE_WARNING, QUEUE_WARNING)
        } else if self.conflict && self.connection == Connection::Online {
            (status, CONFLICT, CONFLICT)
        } else {
            (status, detail, "")
        }
    }
    fn view(&self) -> Value {
        let d = &self.disk;
        let mut tasks: Vec<_> = d
            .board
            .tasks
            .values()
            .map(|t| {
                let mut row = std::borrow::Cow::Borrowed(t);
                if let Some(day) = &t.completed_on {
                    row.to_mut().day.clone_from(day);
                }
                row
            })
            .collect();
        fn order(t: &Item) -> (bool, bool, &str, u16, &str) {
            (
                t.done,
                t.day.is_empty(),
                &t.day,
                t.minute.unwrap_or(1440),
                &t.title,
            )
        }
        tasks.sort_by(|a, b| order(a).cmp(&order(b)));
        // Only real occurrences have a due date. Recurring previews become
        // eligible when completing the preceding occurrence advances the task.
        let mut anytime = std::collections::BTreeMap::new();
        for task in &tasks {
            if !task.done && !task.day.is_empty() && task.minute.is_none() {
                *anytime.entry(&task.day).or_insert(0) += 1;
            }
        }
        let (status, detail, issue) = self.sync_status();
        let mut session = d.board.session.clone();
        if let Some(timer) = session
            .as_mut()
            .filter(|timer| timer.task.is_empty() && !timer.count_up)
        {
            // Existing plans and older relays may still use the legacy label.
            timer.title = "Pomodoro".into();
        }
        json!({"tasks":tasks,"session":session,"serial":self.serial,"offset":d.offset,
            "anytime":anytime,"reminder":d.reminder.unwrap_or(540),
            "keepOpen":d.keep_open,"intervals":d.intervals,"goal":d.goal,
            "continueTask":self.continue_task.as_ref().filter(|id| d.board.tasks.get(*id).is_some_and(|t| !t.done)),
            "repeatUndo":d.can_undo_repeat().then(|| d.board.history.reversible()),
            "url":d.url,"rest":d.rest,"sounds":!d.muted,"issue":issue,"breakPrompt":self.break_prompt,
            "status":status,"syncDetail":detail,"syncPending":d.queued(),
            "syncVerified":self.connection == Connection::Online})
    }
    fn commit(&mut self, mut disk: Disk) -> Result<(), String> {
        disk.track_queue(now());
        persist(&self.path, &disk)?;
        // A local prompt, not a new shared session. Include a device that slept
        // through the entire break, but never prompt on pause, skip or switch.
        if disk.board.session.is_some() {
            self.break_prompt = None;
            self.continue_task = None;
        } else if let Some(s) = self.disk.board.session.as_ref().filter(|s| !s.count_up) {
            let end = s.planned_end();
            if s.pause.is_none()
                && (s.resting || s.rest > 0 || s.keep_open)
                && (0..3_600_000).contains(&(now() + disk.offset - end))
            {
                self.break_prompt = Some(s.id.clone());
                self.continue_task = s.keep_open.then(|| s.task.clone());
            }
        }
        self.queue_delayed &= disk.queued();
        self.disk = disk;
        self.serial += 1;
        Ok(())
    }
    fn edit(&mut self, input: Value) -> Result<(), String> {
        let mut d = self.disk.clone();
        let connecting = input["op"] == "connect";
        let mut plan_edit = false;
        match input["op"].as_str().unwrap_or("") {
            "connect" => {
                let server = input["url"].as_str().unwrap_or("").trim();
                let url = server.trim_end_matches('/');
                let token = input["token"].as_str().unwrap_or("").trim();
                // Only two empty fields mean disconnect. A token without its
                // server is an incomplete edit, not a request to unpair.
                validate_connection(server, token)?;
                if !d.url.is_empty() && d.url != url && !url.is_empty() {
                    return Err("Disconnect before changing servers.".into());
                }
                d.pair(url);
                d.url = url.into();
                d.repeat_undo = false;
                d.token = if url.is_empty() {
                    String::new()
                } else {
                    token.into()
                };
                d.revision.clear();
            }
            "sounds" => d.muted = !input["value"].as_bool().ok_or("Missing sound setting")?,
            "keepOpen" => d.keep_open = input["value"].as_bool().ok_or("Missing task setting")?,
            "intervals" => {
                d.intervals = input["value"].as_bool().ok_or("Missing interval setting")?
            }
            "goal" => {
                d.goal = match input["minutes"].as_u64() {
                    Some(n @ 0..=1440) => n as u16,
                    _ => return Err("Invalid daily goal".into()),
                }
            }
            "reminder" => {
                d.reminder = match input["minute"].as_i64() {
                    Some(n @ -1..=1439) => Some(n as i16),
                    _ => return Err("Invalid reminder time".into()),
                };
            }
            "rest" => {
                d.rest = match input["minutes"].as_u64() {
                    Some(n @ (0 | 5 | 10)) => n as u16,
                    _ => return Err("Invalid break".into()),
                };
            }
            _ => {
                plan_edit = true;
                let at = self.clock();
                let previous = input["previous"].as_str().unwrap_or_default().to_owned();
                let skip_breaks = input["skipBreaks"] == true;
                let customized = input.get("minutes").is_some();
                let note = input["value"].as_str().map(|text| text.trim().to_owned());
                let mut command: Command =
                    serde_json::from_value(input).map_err(|e| e.to_string())?;
                command.rest = if skip_breaks { 0 } else { d.rest };
                if command.op == "free" && !command.count_up && d.legacy_relay && !d.url.is_empty()
                {
                    return Err("Update your sync relay to start a Pomodoro.".into());
                }
                if command.op == "undoRepeat" && !d.can_undo_repeat() {
                    return Err("Connect to an updated sync relay to undo a repeat.".into());
                }
                // Validate both halves on the private snapshot, then persist and publish once.
                // Existing relays understand the two ordinary, ordered session commands.
                if command.op == "switch" {
                    d.apply(
                        Command {
                            op: "stop".into(),
                            cancel_intervals: d
                                .board
                                .session
                                .as_ref()
                                .is_some_and(|s| s.remaining_focus > 0),
                            target: previous,
                            ..Default::default()
                        },
                        at,
                    )?;
                    command.op = "start".into();
                } else if command.op == "finish" {
                    // A delayed action must never finish a replacement session,
                    // even if both sessions target the same unchanged task.
                    d.board.advance(at);
                    let task = d
                        .board
                        .session
                        .as_ref()
                        .filter(|s| !s.resting && s.id == command.target)
                        .and_then(|s| d.board.tasks.get(&s.task))
                        .filter(|t| !t.done)
                        .ok_or("This session has already ended.")?;
                    // Timer views carry the displayed version. Notification
                    // controls only know the session ID.
                    if command.version.is_empty() {
                        command.version.clone_from(&task.version);
                    }
                    command.op = "done".into();
                    command.expected_session = Some(command.target);
                    command.target = task.id.clone();
                } else if matches!(command.op.as_str(), "step" | "moveToday" | "resumeNote") {
                    // Translate to a versioned save. Never apply a stale tap to
                    // the following step or overwrite a newer resume note.
                    d.board.advance(at);
                    let step = command.op == "step";
                    let target = if step {
                        &d.board
                            .session
                            .as_ref()
                            .filter(|s| !s.resting && s.id == command.target)
                            .ok_or("This session has already ended.")?
                            .task
                    } else {
                        &command.target
                    };
                    let mut task = d
                        .board
                        .tasks
                        .get(target)
                        .filter(|t| !t.done && t.version == command.version)
                        .ok_or("This task has changed.")?
                        .clone();
                    if command.op == "resumeNote" {
                        task.resume_note = note.ok_or("Missing resume note.")?;
                    } else if step {
                        task.subtasks
                            .iter_mut()
                            .find(|s| !s.done)
                            .ok_or("No open steps.")?
                            .done = true;
                    } else {
                        if task.day.is_empty() || task.day >= command.today {
                            return Err("This task is no longer overdue.".into());
                        }
                        task.day.clone_from(&command.today);
                    }
                    command.op = "save".into();
                    command.task = Some(task);
                }
                let starting = matches!(command.op.as_str(), "start" | "free");
                command.count_up &= starting;
                command.countdown = starting && !command.count_up;
                command.keep_open = d.keep_open && command.op == "start";
                let mut duration = command.minutes;
                if command.count_up {
                    command.rest = 0;
                    command.minutes = 0;
                } else if command.op == "start" {
                    if customized && !(1..=1440).contains(&duration) {
                        return Err("Invalid focus duration".into());
                    }
                    if let Some(task) = d.board.tasks.get(&command.target) {
                        if !customized || task.minutes == duration {
                            duration = task.focus_minutes();
                            // A normal start still works on earlier relays.
                            command.minutes = 0;
                        }
                    }
                }
                command.intervals =
                    command.countdown && d.intervals && command.rest > 0 && duration > 30;
                d.apply(command, at)?;
            }
        }
        self.commit(d)?;
        if plan_edit || connecting {
            self.conflict = false;
        }
        if connecting {
            // Invalidate even a held request for the same URL and token.
            self.generation += 1;
            self.recheck();
        }
        Ok(())
    }
    fn merge(&mut self, reply: Reply) -> Result<(), SyncError> {
        if (!reply.task_details && self.disk.sync_format() >= SyncFormat::Details)
            || (!reply.flexible_focus && self.disk.sync_format() >= SyncFormat::Flexible)
        {
            return Err(SyncError::Blocked(UPDATE_RELAY));
        }
        let mut d = self.disk.clone();
        if reply.ack < d.seq - d.pending.len() as u64 || reply.ack > d.seq {
            return Err(SyncError::Blocked(
                "Sync history differs. Check that the server has the right plan for this device.",
            ));
        }
        d.seed = None;
        d.previous_relay = None;
        d.legacy_relay = !reply.history_sync;
        d.repeat_undo = reply.repeat_undo;
        let old = d.board;
        d.board = reply.board;
        if d.legacy_relay {
            // Older relays omit history. Preserve the local ledger across replies.
            d.board.history = old.history;
            if let (Some(prev), Some(s)) = (old.session, &mut d.board.session) {
                if prev.id == s.id && prev.start == s.start {
                    s.since = prev.since;
                }
            }
        }
        d.offset = reply.now - now();
        d.revision = reply.revision;
        d.pending.retain(|e| e.seq > reply.ack);
        for e in &d.pending {
            let _ = d.board.apply(e);
        }
        d.board.advance(reply.now);
        self.commit(d).map_err(|_| {
            SyncError::Blocked(
                "Can't save the synced plan. Check storage space and permissions on this device.",
            )
        })?;
        self.conflict |= reply.conflict;
        Ok(())
    }
}

fn request_body(mut req: Request, format: SyncFormat) -> Result<Vec<u8>, SyncError> {
    // A batch of 200 full checklists can exceed the relay body limit.
    loop {
        let payload = format.wrap(&req);
        let bytes = serde_json::to_vec(&payload).map_err(|_| SyncError::Unconfirmed)?;
        if bytes.len() <= SYNC_LIMIT {
            return Ok(bytes);
        }
        if req.events.is_empty() || (req.seed.is_none() && req.events.len() == 1) {
            return Err(SyncError::Blocked(SIZE_LIMIT));
        }
        req.events.truncate(req.events.len() / 2);
    }
}

fn sync_agent(writer: bool) -> ureq::Agent {
    ureq::Agent::config_builder()
        .max_redirects(0)
        .timeout_resolve(Some(Duration::from_secs(6)))
        .timeout_connect(Some(Duration::from_secs(6)))
        .timeout_global(Some(Duration::from_secs(if writer { 15 } else { 260 })))
        .build()
        .new_agent()
}

// Two fixed workers. Verification and writes share the short request lane.
// Neither owns the state lock during DNS, TLS or a network wait.
fn network(client: &Client, writer: bool) {
    let mut delay = 1;
    loop {
        let mut rt = client.state.lock().unwrap();
        while !rt.visible
            || rt.disk.url.is_empty()
            || writer != (rt.connection != Connection::Online || rt.disk.queued())
        {
            rt = client.changed.wait(rt).unwrap();
        }
        let agent = if writer {
            &mut rt.write_agent
        } else {
            &mut rt.poll_agent
        }
        .get_or_insert_with(|| sync_agent(writer))
        .clone();
        let d = &rt.disk;
        let generation = rt.generation;
        let (url, token) = (d.url.clone(), d.token.clone());
        let revision = d.revision.clone();
        let format = d.sync_format();
        let sending_events = !d.pending.is_empty() && d.seed.is_none();
        let req = Request {
            device: d.device.clone(),
            revision: if rt.connection == Connection::Online {
                revision.clone()
            } else {
                String::new()
            },
            events: d.pending.iter().take(200).cloned().collect(),
            seed: d.seed.clone(),
        };
        drop(rt);
        let exchange = || -> Result<Option<Reply>, SyncError> {
            let body = request_body(req, format)?;
            let res = agent
                .post(format!("{url}/sync"))
                .header("Authorization", format!("Bearer {token}"))
                .header("Content-Type", "application/json")
                .header("X-Camber-Focus", "1")
                .header("X-Camber-Flexible", "1")
                .send(&body)
                .map_err(|e| match e {
                    ureq::Error::StatusCode(401 | 403) => SyncError::Token,
                    ureq::Error::StatusCode(413) => SyncError::Blocked(SIZE_LIMIT),
                    ureq::Error::StatusCode(422) if format != SyncFormat::Plain => {
                        SyncError::Blocked(UPDATE_RELAY)
                    }
                    _ => SyncError::Network,
                })?;
            // Only a long poll can confirm "no change". An empty response
            // cannot verify a server or acknowledge a seed or event batch.
            if res.status() == 204 && !writer {
                return Ok(None);
            }
            if res.status() != 200 {
                return Err(SyncError::Unconfirmed);
            }
            res.into_body()
                .into_with_config()
                .limit(16 << 20)
                .read_json()
                .map(Some)
                .map_err(|_| SyncError::Unconfirmed)
        };
        let result = exchange();
        let mut rt = client.state.lock().unwrap();
        if rt.generation != generation || rt.disk.revision != revision {
            delay = 1;
            continue;
        }
        // The long poll can race the reply to our own write. Only the
        // writer knows whether its operation conflicted.
        // Only this worker can install the next poll agent. A missing agent
        // means recheckSync invalidated this poll, even on the same revision.
        if !writer
            && (rt.poll_agent.is_none() || rt.disk.queued() || rt.connection != Connection::Online)
        {
            continue;
        }
        if writer && rt.write_agent.is_none() && matches!(result, Err(SyncError::Network)) {
            // A network change interrupted a write. Retry on the fresh
            // connection immediately instead of backing off on the old one.
            delay = 1;
            continue;
        }
        let result = result.and_then(|reply| {
            if let Some(r) = reply {
                // A seed can fill the whole request. Otherwise the server must
                // advance the acknowledgement before we send the next batch.
                if sending_events && r.ack == rt.disk.seq - rt.disk.pending.len() as u64 {
                    return Err(SyncError::Unconfirmed);
                }
                rt.merge(r)
            } else {
                Ok(())
            }
        });
        let connection = match result {
            Ok(()) => Connection::Online,
            Err(error) => Connection::Failed(error),
        };
        if rt.connection != connection {
            rt.connection = connection;
            rt.serial += 1
        }
        client.changed.notify_all();
        if result.is_err() {
            let (guard, _) = client
                .changed
                .wait_timeout(rt, Duration::from_secs(delay))
                .unwrap();
            delay = if guard.generation == generation && guard.write_agent.is_some() {
                (delay * 2).min(60)
            } else {
                1
            };
        } else {
            delay = 1;
        }
    }
}

fn dispatch(input: &str) -> Result<Value, String> {
    let mut v: Value = serde_json::from_str(input).map_err(|e| e.to_string())?;
    let op = v["op"].as_str().unwrap_or("");
    if op == "parseCapture" {
        return crate::capture::parse(&v);
    }
    // A pure calendar query on the caller's snapshot: no store lock, disk or sync.
    if op == "occurrences" {
        let tasks: Vec<Item> =
            serde_json::from_value(v["tasks"].take()).map_err(|e| e.to_string())?;
        return model::occurrences(v["day"].as_str().unwrap_or_default(), &tasks);
    }
    if op == "open" && CLIENT.get().is_none() {
        let path = PathBuf::from(v["path"].as_str().ok_or("Missing path")?);
        let disk = match fs::read(&path) {
            Ok(bytes) => serde_json::from_slice(&bytes).map_err(|_| {
                "The saved plan is unreadable. The file was left unchanged. Restore a backup and try again."
            })?,
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => Disk {
                device: id(),
                rest: 5,
                keep_open: keep_open_default(),
                ..Default::default()
            },
            Err(_) => return Err("Check access to the saved plan and try again.".into()),
        };
        let _ = CLIENT.set(Client {
            state: Mutex::new(Runtime::new(path, disk)),
            changed: Condvar::new(),
        });
    }
    let client = CLIENT.get().ok_or("Open the local store first")?;
    let mut rt = client.state.lock().unwrap();
    if op == "suggestFocus" {
        return rt.disk.board.suggest_focus(&v);
    }
    if op == "dayLog" {
        let from = v["from"].as_i64().ok_or("Missing day start")?;
        let to = v["to"].as_i64().ok_or("Missing day end")?;
        if to <= from || to.saturating_sub(from) > 172_800_000 {
            return Err("Invalid day range".into());
        }
        return Ok(rt.disk.board.day_log(
            v["day"].as_str().unwrap_or_default(),
            from,
            to,
            rt.clock(),
        ));
    }
    if op == "wait" {
        while Some(rt.serial) == v["serial"].as_u64() {
            // One extra wake-up per delayed queue, even without another edit
            // or network response. Timer deadlines use the relay clock.
            let timer = rt.disk.board.deadline().map(|end| end - rt.clock());
            let warning = rt.queue_deadline().map(|end| end - now());
            if let Some(delay) = timer.into_iter().chain(warning).min() {
                if delay <= 0 {
                    break;
                }
                rt = client
                    .changed
                    .wait_timeout(rt, Duration::from_millis(delay as u64))
                    .unwrap()
                    .0;
            } else {
                rt = client.changed.wait(rt).unwrap();
            }
        }
    }
    if rt.queue_deadline().is_some_and(|end| end <= now()) {
        rt.queue_delayed = true;
        rt.serial += 1;
        client.changed.notify_all();
    }
    if rt.disk.board.deadline().is_some_and(|t| t <= rt.clock()) {
        let mut d = rt.disk.clone();
        d.board.advance(rt.clock());
        rt.commit(d)?;
        client.changed.notify_all();
    }
    match op {
        "open" | "read" | "wait" => {}
        "recheckSync" => {
            if !rt.disk.url.is_empty() && rt.connection != Connection::Checking {
                rt.recheck();
                rt.serial += 1;
                client.changed.notify_all();
            }
        }
        "dismissBreak" => {
            if rt.break_prompt.is_some() && rt.break_prompt.as_deref() == v["target"].as_str() {
                rt.break_prompt = None;
                rt.continue_task = None;
                rt.serial += 1;
                client.changed.notify_all();
            }
        }
        "visible" => {
            let visible = v["value"] == true;
            if rt.visible != visible {
                rt.visible = visible;
                client.changed.notify_all();
            }
        }
        _ => {
            rt.edit(v)?;
            client.changed.notify_all();
        }
    }
    if !rt.disk.url.is_empty() {
        NETWORK.call_once(|| {
            for writer in [false, true] {
                thread::spawn(move || network(client, writer));
            }
        });
    }
    Ok(rt.view())
}

fn call(s: &str) -> String {
    dispatch(s)
        .unwrap_or_else(|error| json!({"error":error}))
        .to_string()
}

/// # Safety
/// `input` must be a live, nul-terminated UTF-8 string for this call.
#[no_mangle]
pub unsafe extern "C" fn day_call(input: *const c_char) -> *mut c_char {
    CString::new(call(CStr::from_ptr(input).to_str().unwrap_or("")))
        .unwrap()
        .into_raw()
}

/// # Safety
/// Pass exactly once the pointer returned by day_call.
#[no_mangle]
pub unsafe extern "C" fn day_free(ptr: *mut c_char) {
    drop(CString::from_raw(ptr));
}

#[cfg(any(target_os = "android", feature = "android-test"))]
#[no_mangle]
pub extern "system" fn Java_app_focuscore_planner_Engine_call(
    mut env: jni::JNIEnv,
    _: jni::objects::JObject,
    input: jni::objects::JString,
) -> jni::sys::jstring {
    let text: String = env.get_string(&input).unwrap().into();
    env.new_string(call(&text)).unwrap().into_raw()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn validate_server_and_token_before_changing_a_connection() {
        let valid = "0123456789abcdefghijklmn";
        for server in [
            "https://sync.example.com/private/",
            "http://localhost",
            "http://127.0.0.1:5123",
            "https://[::1]:5123",
        ] {
            assert_eq!(validate_connection(server, valid), Ok(()), "{server}");
        }
        assert_eq!(validate_connection("", ""), Ok(()));
        for server in [
            "https://",
            "http:///sync",
            "https://:443",
            "example.com",
            "ftp://sync",
            "http://bad host",
            "http://localhost:0",
            "http://localhost:65536",
            "https://localhost:",
            "http://localhost:bad",
            "https://[]",
            "https://user:secret@sync.example.com",
            "http://user@localhost",
            "https://sync.example.com/path?secret=1",
            "https://sync.example.com/#fragment",
        ] {
            assert!(validate_connection(server, valid).is_err(), "{server}");
        }
        for token in [
            "",
            "short",
            "0123456789abcdefghijklm",
            "0123456789abc\ndefghijklmn",
        ] {
            assert!(validate_connection("https://sync.example.com", token)
                .unwrap_err()
                .contains("pairing token"));
        }
    }

    #[test]
    fn recheck_interrupts_a_held_poll_without_waiting_for_a_server_response() {
        use std::{io::Read, net::TcpListener, sync::mpsc};
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let url = format!("http://{}/sync", listener.local_addr().unwrap());
        let mut rt = Runtime::new(PathBuf::new(), Disk::default());
        let poll = sync_agent(false);
        rt.poll_agent = Some(poll.clone());
        let (tx, rx) = mpsc::channel();
        let worker = thread::spawn(move || {
            let failed = poll.post(url).send(b"{}").is_err();
            let _ = tx.send(failed);
        });
        let (mut stream, _) = listener.accept().unwrap();
        stream
            .set_read_timeout(Some(Duration::from_secs(3)))
            .unwrap();
        stream.read_exact(&mut [0; 4]).unwrap();
        rt.recheck();
        assert!(rx.recv_timeout(Duration::from_secs(3)).unwrap());
        worker.join().unwrap();
    }

    #[test]
    fn finish_guard_survives_restart_and_is_never_sent_as_an_unguarded_checkmark() {
        let mut disk = Disk {
            paired: true,
            ..Default::default()
        };
        let create = serde_json::from_value(json!({
            "op":"save","task":{"title":"Read","minutes":25,"repeat":"none"}
        }))
        .unwrap();
        disk.apply(create, 1).unwrap();
        let task = disk.pending[0].key.clone();
        let start = serde_json::from_value(json!({
            "op":"start","target":task,"version":task
        }))
        .unwrap();
        disk.apply(start, 2).unwrap();
        let session = disk.pending[1].key.clone();
        let finish = serde_json::from_value(json!({
            "op":"done","target":task,"version":task,"expectedSession":session
        }))
        .unwrap();
        disk.apply(finish, 3).unwrap();
        let disk: Disk = serde_json::from_value(json!(disk)).unwrap();
        let request = Request {
            device: "phone".into(),
            revision: String::new(),
            events: disk.pending.clone(),
            seed: None,
        };
        let body = request_body(request, disk.sync_format()).unwrap();
        let wire: Value = serde_json::from_slice(&body).unwrap();
        assert!(wire.get("device").is_none());
        assert_eq!(
            wire["guarded_finish"]["events"][2]["command"]["expectedSession"],
            session
        );
        let decoded: SyncEnvelope<Request> = serde_json::from_slice(&body).unwrap();
        assert_eq!(
            decoded.into_inner().events[2]
                .command
                .expected_session
                .as_ref(),
            Some(&session)
        );
    }

    #[test]
    fn legacy_connected_plan_keeps_its_url_and_sequence_after_disconnect() {
        let disk = Disk {
            paired: true,
            device: "tablet".into(),
            seq: 10,
            url: "https://one.example".into(),
            ..Default::default()
        };
        let mut disk = Runtime::new(PathBuf::new(), disk).disk;
        disk.url.clear();
        let mut disk: Disk = serde_json::from_value(json!(disk)).unwrap();
        disk.pair("https://one.example");
        assert_eq!(disk.device, "tablet");
        assert_eq!(disk.seq, 10);
        assert!(!disk.queued());
        disk.pair("https://another.example");
        assert_ne!(disk.device, "tablet");
        assert_eq!(disk.seq, 0);
        assert!(disk.seed.is_some());
    }

    #[test]
    fn old_queued_events_use_device_time_and_keep_their_warning_until_acknowledged() {
        let mut disk = Disk {
            url: "https://example.com".into(),
            paired: true,
            offset: 60_000,
            ..Default::default()
        };
        let first = now() - QUEUE_WARNING_MS;
        disk.apply(
            serde_json::from_value(json!({"op":"free","countUp":true})).unwrap(),
            first + disk.offset,
        )
        .unwrap();
        let mut rt = Runtime::new(PathBuf::new(), disk);
        assert_eq!(rt.queue_deadline(), Some(first + QUEUE_WARNING_MS));
        rt.disk.offset = 0;
        rt.disk.track_queue(now());
        assert_eq!(rt.disk.queued_since, Some(first));
        rt.queue_delayed = true;
        assert!(rt.queue_deadline().is_none());
        rt.connection = Connection::Online;
        assert_eq!(rt.sync_status(), ("Sending", QUEUE_WARNING, QUEUE_WARNING));
        assert_eq!(rt.view()["syncVerified"], true);
        rt.connection = Connection::Failed(SyncError::Token);
        assert_eq!(rt.sync_status(), ("Check token", CHECK_TOKEN, CHECK_TOKEN));
        assert_eq!(rt.view()["syncVerified"], false);
        rt.disk.pending.clear();
        rt.disk.track_queue(now());
        assert_eq!(rt.disk.queued_since, None);
    }

    #[test]
    fn queued_stopwatch_requires_support_even_after_stop_and_restart() {
        let mut disk = Disk {
            paired: true,
            ..Default::default()
        };
        disk.apply(
            serde_json::from_value(json!({"op":"free", "countUp":true})).unwrap(),
            1,
        )
        .unwrap();
        let target = disk.board.session.as_ref().unwrap().id.clone();
        disk.apply(
            Command {
                op: "stop".into(),
                target,
                ..Default::default()
            },
            2,
        )
        .unwrap();
        let disk: Disk = serde_json::from_slice(&serde_json::to_vec(&disk).unwrap()).unwrap();
        assert_eq!(disk.board.sync_format(), SyncFormat::Plain);
        assert_eq!(disk.sync_format(), SyncFormat::Flexible);
        let req = Request {
            device: "phone".into(),
            revision: String::new(),
            events: disk.pending.clone(),
            seed: None,
        };
        let body = request_body(req, disk.sync_format()).unwrap();
        let body: Value = serde_json::from_slice(&body).unwrap();
        for key in ["device", "task_details", "focus_sessions"] {
            assert!(body.get(key).is_none());
        }
        assert_eq!(
            body["flexible_focus"]["events"][0]["command"]["countUp"],
            true
        );
    }

    #[test]
    fn pending_details_stay_protected_even_after_the_task_is_deleted() {
        let mut disk = Disk {
            paired: true,
            ..Default::default()
        };
        let save = serde_json::from_value(json!({
            "op":"save","task":{"title":"A","minutes":1,"repeat":"none","notes":"Keep"}
        }))
        .unwrap();
        disk.apply(save, 1).unwrap();
        let key = disk.pending[0].key.clone();
        disk.apply(
            Command {
                op: "delete".into(),
                target: key.clone(),
                version: key,
                ..Default::default()
            },
            2,
        )
        .unwrap();
        assert!(!disk.board.has_details());
        let disk: Disk = serde_json::from_slice(&serde_json::to_vec(&disk).unwrap()).unwrap();
        let request = Request {
            device: "phone".into(),
            revision: String::new(),
            events: disk.pending.clone(),
            seed: None,
        };
        let body = request_body(request, disk.sync_format()).unwrap();
        assert!(serde_json::from_slice::<Request>(&body).is_err());
        let sync = serde_json::from_slice::<SyncEnvelope<Request>>(&body).unwrap();
        assert_eq!(sync.into_inner().events.len(), 2);

        let mut runtime = Runtime::new(PathBuf::new(), disk);
        let old_reply = serde_json::from_value(json!({
            "history_sync":true,"repeat_undo":true,"revision":"old","ack":2,
            "board":{"tasks":{},"session":null},"now":3,"conflict":false
        }))
        .unwrap();
        assert_eq!(
            runtime.merge(old_reply).unwrap_err(),
            SyncError::Blocked(UPDATE_RELAY)
        );
        assert_eq!(runtime.disk.pending.len(), 2);
    }
}
