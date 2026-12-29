use axum::{
    extract::{DefaultBodyLimit, State},
    http::{HeaderMap, StatusCode},
    routing::post,
    Json, Router,
};
use planner_engine::*;
use serde::{Deserialize, Serialize};
use std::{
    collections::{BTreeMap, BTreeSet},
    env, fs,
    path::PathBuf,
    sync::{Arc, Mutex},
    time::Duration,
};
use tokio::sync::watch;

#[derive(Clone, Default, Serialize, Deserialize)]
struct Database {
    board: Board,
    revision: String,
    ack: BTreeMap<String, u64>,
    // A fresh pairing may carry an older backup. Keep retractions on the
    // relay, outside the board sent on every synchronization.
    #[serde(default)]
    undone: BTreeSet<String>,
}

struct Relay {
    data: Mutex<Database>,
    path: PathBuf,
    authorization: String,
    changes: watch::Sender<()>,
}

impl Relay {
    fn exchange(
        &self,
        req: &Request,
        clock: i64,
        flexible: bool,
    ) -> Result<Option<Reply>, StatusCode> {
        let mut data = self.data.lock().unwrap();
        // Do not acknowledge queued edits behind an unsupported stopwatch.
        // A legacy client will retry them after the session is stopped.
        if !flexible && data.board.session.as_ref().is_some_and(|s| s.count_up) {
            return Err(StatusCode::UPGRADE_REQUIRED);
        }
        let expired = data.board.deadline().is_some_and(|t| t <= clock);
        if !expired && req.events.is_empty() && req.seed.is_none() && req.revision == data.revision
        {
            return Ok(None);
        }
        let mut ack = data.ack.get(&req.device).copied().unwrap_or(0);
        let mut conflict = false;
        let initial = req
            .seed
            .as_ref()
            .filter(|_| !data.ack.contains_key(&req.device));
        if expired || initial.is_some() || req.events.last().is_some_and(|e| e.seq > ack) {
            let mut next = data.clone();
            if let Some(seed) = initial {
                next.board.advance(clock);
                conflict |= next.board.history.import(&seed.history, &next.undone);
                for (key, task) in &seed.tasks {
                    if !task.valid() || task.id != *key || key.is_empty() || key.len() > 64 {
                        return Err(StatusCode::BAD_REQUEST);
                    }
                    conflict |= next.board.import_task(task, &seed.history);
                }
                if let Some(session) = &seed.session {
                    let invalid_duration = if session.count_up {
                        !flexible
                            || session.end != 0
                            || session.preparing
                            || session.countdown
                            || session.rest != 0
                            || session.resting
                            || session.remaining_focus != 0
                    } else {
                        session.end < session.start
                            || session.end.saturating_sub(session.start) > 86_400_000
                    };
                    if session.start < 0
                        || invalid_duration
                        || !matches!(session.rest, 0 | 5 | 10)
                        || session.remaining_focus > 1410
                        || (session.remaining_focus > 0 && session.rest == 0)
                        || (!session.task.is_empty() && !seed.tasks.contains_key(&session.task))
                    {
                        return Err(StatusCode::BAD_REQUEST);
                    }
                    if next.board.session.is_none() {
                        next.board.session = Some(session.clone());
                    } else {
                        conflict = true;
                    }
                }
            }
            for e in &req.events {
                if e.seq <= ack {
                    continue;
                }
                if e.seq != ack + 1 || e.at < 0 || e.key.len() > 64 || e.key.is_empty() {
                    return Err(StatusCode::BAD_REQUEST);
                }
                let mut event = e.clone();
                event.at = event.at.min(clock);
                if !flexible {
                    if event.command.count_up {
                        return Err(StatusCode::UPGRADE_REQUIRED);
                    }
                    if let Some(task) = &mut event.command.task {
                        if let Some(stored) = next.board.tasks.get(&task.id) {
                            // An unchanged fallback sent back by an old editor
                            // must not turn into a real estimate.
                            if stored.minutes == 0 && task.minutes == stored.focus_minutes() {
                                task.minutes = 0;
                            }
                            task.resume_note.clone_from(&stored.resume_note);
                        }
                    }
                }
                // A delayed offline start must not replace a newer live session.
                if next.board.apply(&event).is_err() {
                    conflict = true;
                } else if event.command.op == "undoRepeat" {
                    next.undone.insert(event.command.version);
                }
                ack = e.seq;
            }
            next.board.advance(clock);
            if ack > 0 || initial.is_some() {
                next.ack.insert(req.device.clone(), ack);
            }
            next.revision = id();
            let file = next.board.sync_format().wrap(&next);
            persist(&self.path, &file).map_err(|err| {
                eprintln!("Save: {err}");
                StatusCode::INTERNAL_SERVER_ERROR
            })?;
            *data = next;
            self.changes.send_replace(());
        }
        let mut board = data.board.clone();
        if !flexible {
            board.use_legacy_estimates();
        }
        Ok(Some(Reply {
            flexible_focus: true,
            history_sync: true,
            repeat_undo: true,
            task_details: true,
            revision: data.revision.clone(),
            board,
            ack,
            now: clock,
            conflict,
        }))
    }
}

async fn sync(
    State(relay): State<Arc<Relay>>,
    headers: HeaderMap,
    Json(req): Json<SyncEnvelope<Request>>,
) -> Result<Json<Reply>, StatusCode> {
    if headers.get("Authorization").map(|h| h.as_bytes()) != Some(relay.authorization.as_bytes()) {
        return Err(StatusCode::UNAUTHORIZED);
    }
    let req = req.into_inner();
    let flexible = headers.contains_key("X-Camber-Flexible");
    if req.device.is_empty() || req.device.len() > 64 {
        return Err(StatusCode::BAD_REQUEST);
    }
    // Subscribe before the read so updates between the read and wait cannot get lost.
    let mut changes = relay.changes.subscribe();
    let respond = |reply: Reply| {
        // An old client would treat an intermediate deadline as completion.
        if !headers.contains_key("X-Camber-Focus")
            && reply
                .board
                .session
                .as_ref()
                .is_some_and(Session::needs_focus_support)
        {
            Err(StatusCode::UPGRADE_REQUIRED)
        } else {
            Ok(Json(reply))
        }
    };
    if let Some(reply) = relay.exchange(&req, now(), flexible)? {
        return respond(reply);
    }
    let deadline = relay.data.lock().unwrap().board.deadline();
    let wait = deadline
        .map(|end| (end - now()).clamp(0, 240_000))
        .unwrap_or(240_000);
    let _ = tokio::time::timeout(Duration::from_millis(wait as u64), changes.changed()).await;
    relay
        .exchange(&req, now(), flexible)?
        .ok_or(StatusCode::NO_CONTENT)
        .and_then(respond)
}

#[tokio::main(flavor = "current_thread")]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let path = PathBuf::from(env::var("DAY_FILE").unwrap_or("relay.json".into()));
    let token = env::var("DAY_TOKEN")
        .map_err(|_| "Set DAY_TOKEN to a private random string of at least 24 characters")?;
    if token.len() < 24 {
        return Err("DAY_TOKEN must have at least 24 characters".into());
    }
    let data = if path.try_exists()? {
        serde_json::from_slice::<SyncEnvelope<Database>>(&fs::read(&path)?)?.into_inner()
    } else {
        Database {
            revision: id(),
            ..Default::default()
        }
    };
    let relay = Arc::new(Relay {
        data: Mutex::new(data),
        path,
        authorization: format!("Bearer {token}"),
        changes: watch::channel(()).0,
    });
    let app = Router::new()
        .route("/sync", post(sync))
        .layer(DefaultBodyLimit::max(SYNC_LIMIT))
        .with_state(relay);
    let listener =
        tokio::net::TcpListener::bind(env::var("DAY_BIND").unwrap_or("127.0.0.1:5123".into()))
            .await?;
    println!("Listening on {}", listener.local_addr()?);
    axum::serve(listener, app).await?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn database_reads_old_plans_and_prevents_destructive_downgrades() {
        let old = br#"{"board":{"tasks":{},"session":null},"revision":"v1","ack":{"phone":2}}"#;
        let mut db = serde_json::from_slice::<SyncEnvelope<Database>>(old)
            .unwrap()
            .into_inner();
        let item = serde_json::from_str(
            r#"{"title":"Check","minutes":25,"notes":"Hi","subtasks":[{"title":"A","done":true}]}"#,
        )
        .unwrap();
        db.board.tasks.insert("task".into(), item);
        assert_eq!(db.board.sync_format(), SyncFormat::Details);
        let file = serde_json::to_vec(&db.board.sync_format().wrap(&db)).unwrap();
        assert!(serde_json::from_slice::<Database>(&file).is_err());
        let loaded = serde_json::from_slice::<SyncEnvelope<Database>>(&file)
            .unwrap()
            .into_inner();
        assert_eq!(loaded.ack["phone"], 2);
        assert_eq!(loaded.board.tasks["task"].notes, "Hi");
        assert!(loaded.board.tasks["task"].subtasks[0].done);
        db.board.tasks.get_mut("task").unwrap().minutes = 0;
        assert_eq!(db.board.sync_format(), SyncFormat::Flexible);
        let file = serde_json::to_vec(&db.board.sync_format().wrap(&db)).unwrap();
        assert!(serde_json::from_slice::<Database>(&file).is_err());
        let loaded = serde_json::from_slice::<SyncEnvelope<Database>>(&file)
            .unwrap()
            .into_inner();
        assert_eq!(loaded.board.tasks["task"].minutes, 0);
    }
}
