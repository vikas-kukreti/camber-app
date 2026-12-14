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
    fn exchange(&self, req: &Request, clock: i64) -> Result<Option<Reply>, StatusCode> {
        let mut data = self.data.lock().unwrap();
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
                next.board.history.import(&seed.history, &next.undone);
                for (key, task) in &seed.tasks {
                    if !task.valid() || task.id != *key || key.is_empty() || key.len() > 64 {
                        return Err(StatusCode::BAD_REQUEST);
                    }
                    next.board
                        .tasks
                        .entry(key.clone())
                        .or_insert_with(|| task.clone());
                }
                if let Some(session) = &seed.session {
                    if session.start < 0
                        || session.end < session.start
                        || session.end - session.start > 86_400_000
                        || !matches!(session.rest, 0 | 5 | 10)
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
            persist(&self.path, &next).map_err(|err| {
                eprintln!("Save: {err}");
                StatusCode::INTERNAL_SERVER_ERROR
            })?;
            *data = next;
            self.changes.send_replace(());
        }
        Ok(Some(Reply {
            history_sync: true,
            repeat_undo: true,
            revision: data.revision.clone(),
            board: data.board.clone(),
            ack,
            now: clock,
            conflict,
        }))
    }
}

async fn sync(
    State(relay): State<Arc<Relay>>,
    headers: HeaderMap,
    Json(req): Json<Request>,
) -> Result<Json<Reply>, StatusCode> {
    if headers.get("Authorization").map(|h| h.as_bytes()) != Some(relay.authorization.as_bytes()) {
        return Err(StatusCode::UNAUTHORIZED);
    }
    if req.device.is_empty() || req.device.len() > 64 {
        return Err(StatusCode::BAD_REQUEST);
    }
    // Subscribe before the read so updates between the read and wait cannot get lost.
    let mut changes = relay.changes.subscribe();
    if let Some(reply) = relay.exchange(&req, now())? {
        return Ok(Json(reply));
    }
    let deadline = relay.data.lock().unwrap().board.deadline();
    let wait = deadline
        .map(|end| (end - now()).clamp(0, 240_000))
        .unwrap_or(240_000);
    let _ = tokio::time::timeout(Duration::from_millis(wait as u64), changes.changed()).await;
    relay
        .exchange(&req, now())?
        .map(Json)
        .ok_or(StatusCode::NO_CONTENT)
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
        serde_json::from_slice(&fs::read(&path)?)?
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
        .layer(DefaultBodyLimit::max(8 << 20))
        .with_state(relay);
    let listener =
        tokio::net::TcpListener::bind(env::var("DAY_BIND").unwrap_or("127.0.0.1:5123".into()))
            .await?;
    println!("Listening on {}", listener.local_addr()?);
    axum::serve(listener, app).await?;
    Ok(())
}
