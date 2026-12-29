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

fn keep_open_default() -> bool {
    true
}

#[derive(Clone, Default, Serialize, Deserialize)]
struct Disk {
    device: String,
    board: Board,
    pending: Vec<Event>,
    #[serde(default)]
    seed: Option<Board>,
    #[serde(default)]
    paired: bool,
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
    online: bool,
    issue: String,
    serial: u64,
    break_prompt: Option<String>,
    continue_task: Option<String>,
}
struct Client {
    state: Mutex<Runtime>,
    changed: Condvar,
}

impl Disk {
    fn sync_format(&self) -> SyncFormat {
        let mut format = self.board.sync_format();
        if let Some(seed) = &self.seed {
            format = format.max(seed.sync_format());
        }
        // The visible board may no longer contain a queued creation or timer.
        for event in &self.pending {
            if format == SyncFormat::Flexible {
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
    fn clock(&self) -> i64 {
        now() + self.disk.offset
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
        let (status, detail) = if d.url.is_empty() {
            (
                "On device",
                "Use the same server and pairing token on each device.",
            )
        } else if !self.online {
            (
                "Offline",
                "Changes are saved here and will sync when connected.",
            )
        } else if !d.pending.is_empty() || d.seed.is_some() {
            ("Sending", "Syncing your changes…")
        } else {
            ("Live", "Connected. Your plan is up to date.")
        };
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
            "url":d.url,"rest":d.rest,"sounds":!d.muted,"issue":self.issue,"breakPrompt":self.break_prompt,
            "status":status,"syncDetail":if self.issue.is_empty() {detail} else {&self.issue}})
    }
    fn commit(&mut self, disk: Disk) -> Result<(), String> {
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
        self.disk = disk;
        self.serial += 1;
        Ok(())
    }
    fn edit(&mut self, input: Value) -> Result<(), String> {
        let mut d = self.disk.clone();
        match input["op"].as_str().unwrap_or("") {
            "connect" => {
                let server = input["url"].as_str().unwrap_or("").trim();
                let url = server.trim_end_matches('/');
                let token = input["token"].as_str().unwrap_or("").trim();
                // Only two empty fields mean disconnect. A token without its
                // server is an incomplete edit, not a request to unpair.
                if server.is_empty() != token.is_empty()
                    || (!server.is_empty()
                        && !(url.starts_with("https://") || url.starts_with("http://")))
                {
                    return Err("Enter a full server URL and pairing token.".into());
                }
                if !d.url.is_empty() && d.url != url && !url.is_empty() {
                    return Err("Disconnect before changing servers.".into());
                }
                // Import the current local plan once, not a lifetime of past
                // sessions. New edits queue behind this immutable snapshot.
                if !url.is_empty() && !d.paired {
                    d.paired = true;
                    d.seed = Some(d.board.clone());
                }
                d.url = url.into();
                d.repeat_undo = false;
                d.token = if url.is_empty() {
                    String::new()
                } else {
                    token.into()
                };
                d.revision.clear();
                self.online = false;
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
                    command.target.clone_from(&task.id);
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
        if self.issue != UPDATE_RELAY
            || self.disk.url.is_empty()
            || self.disk.sync_format() == SyncFormat::Plain
        {
            self.issue.clear();
        }
        Ok(())
    }
    fn merge(&mut self, reply: Reply) -> Result<(), String> {
        if (!reply.task_details && self.disk.sync_format() >= SyncFormat::Details)
            || (!reply.flexible_focus && self.disk.sync_format() == SyncFormat::Flexible)
        {
            return Err(UPDATE_RELAY.into());
        }
        let mut d = self.disk.clone();
        if reply.ack < d.seq - d.pending.len() as u64 || reply.ack > d.seq {
            return Err("Relay history does not match this device".into());
        }
        d.seed = None;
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
        self.commit(d)?;
        if self.issue == UPDATE_RELAY {
            self.issue.clear();
        }
        if reply.conflict {
            self.issue = "An action conflicted with a more recent change. Review your plan.".into()
        }
        Ok(())
    }
}

fn request_body(mut req: Request, format: SyncFormat) -> Result<Vec<u8>, String> {
    // A batch of 200 full checklists can exceed the relay body limit.
    loop {
        let payload = format.wrap(&req);
        let bytes = serde_json::to_vec(&payload).map_err(|e| e.to_string())?;
        if bytes.len() <= SYNC_LIMIT {
            return Ok(bytes);
        }
        if req.events.is_empty() || (req.seed.is_none() && req.events.len() == 1) {
            return Err("This plan exceeds the sync relay's size limit.".into());
        }
        req.events.truncate(req.events.len() / 2);
    }
}

// A held request for inbound changes and a separate lane for outgoing actions.
// Neither owns the state lock during DNS, TLS or a network wait.
fn network(client: &Client, writer: bool) {
    let agent = ureq::Agent::config_builder()
        .max_redirects(0)
        .timeout_connect(Some(Duration::from_secs(6)))
        .timeout_global(Some(Duration::from_secs(if writer { 15 } else { 260 })))
        .build()
        .new_agent();
    let mut delay = 1;
    loop {
        let mut rt = client.state.lock().unwrap();
        while !rt.visible
            || rt.disk.url.is_empty()
            || writer == (rt.disk.pending.is_empty() && rt.disk.seed.is_none())
        {
            rt = client.changed.wait(rt).unwrap();
        }
        let d = &rt.disk;
        let (url, token) = (d.url.clone(), d.token.clone());
        let revision = d.revision.clone();
        let format = d.sync_format();
        let req = Request {
            device: d.device.clone(),
            revision: if rt.online {
                revision.clone()
            } else {
                String::new()
            },
            events: d.pending.iter().take(200).cloned().collect(),
            seed: d.seed.clone(),
        };
        drop(rt);
        let exchange = || -> Result<Option<Reply>, String> {
            let body = request_body(req, format)?;
            let res = agent
                .post(format!("{url}/sync"))
                .header("Authorization", format!("Bearer {token}"))
                .header("Content-Type", "application/json")
                .header("X-Camber-Focus", "1")
                .header("X-Camber-Flexible", "1")
                .send(&body)
                .map_err(|e| match e {
                    ureq::Error::StatusCode(422) if format != SyncFormat::Plain => {
                        UPDATE_RELAY.into()
                    }
                    _ => e.to_string(),
                })?;
            if res.status() == 204 {
                return Ok(None);
            }
            res.into_body()
                .into_with_config()
                .limit(16 << 20)
                .read_json()
                .map(Some)
                .map_err(|e| e.to_string())
        };
        let result = exchange();
        let mut rt = client.state.lock().unwrap();
        if rt.disk.url != url || rt.disk.token != token || rt.disk.revision != revision {
            continue;
        }
        // The long poll can race the reply to our own write. Only the
        // writer knows whether its operation conflicted.
        if !writer && !rt.disk.pending.is_empty() {
            continue;
        }
        let result = result.and_then(|reply| {
            if let Some(r) = reply {
                rt.merge(r)
            } else {
                Ok(())
            }
        });
        if matches!(&result, Err(e) if e == UPDATE_RELAY) && rt.issue != UPDATE_RELAY {
            rt.issue = UPDATE_RELAY.into();
            rt.serial += 1;
        }
        if rt.online != result.is_ok() {
            rt.online = result.is_ok();
            rt.serial += 1
        }
        client.changed.notify_all();
        if result.is_err() {
            let _guard = client
                .changed
                .wait_timeout(rt, Duration::from_secs(delay))
                .unwrap();
            delay = (delay * 2).min(60);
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
        let rt = Runtime {
            path,
            disk,
            visible: true,
            online: false,
            issue: String::new(),
            serial: 1,
            break_prompt: None,
            continue_task: None,
        };
        let _ = CLIENT.set(Client {
            state: Mutex::new(rt),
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
            if let Some(end) = rt.disk.board.deadline() {
                let delay = end - rt.clock();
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
    if rt.disk.board.deadline().is_some_and(|t| t <= rt.clock()) {
        let mut d = rt.disk.clone();
        d.board.advance(rt.clock());
        rt.commit(d)?;
        client.changed.notify_all();
    }
    match op {
        "open" | "read" | "wait" => {}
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

        let mut runtime = Runtime {
            path: PathBuf::new(),
            disk,
            visible: true,
            online: false,
            issue: String::new(),
            serial: 0,
            break_prompt: None,
            continue_task: None,
        };
        let old_reply = serde_json::from_value(json!({
            "history_sync":true,"repeat_undo":true,"revision":"old","ack":2,
            "board":{"tasks":{},"session":null},"now":3,"conflict":false
        }))
        .unwrap();
        assert_eq!(runtime.merge(old_reply).unwrap_err(), UPDATE_RELAY);
        assert_eq!(runtime.disk.pending.len(), 2);
    }
}
