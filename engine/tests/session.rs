use planner_engine::*;

fn action(board: &mut Board, op: &str, at: i64, target: &str) -> Result<(), &'static str> {
    let command = Command {
        op: op.into(),
        target: target.into(),
        today: "2026-01-31".into(),
        rest: 5,
        version: board
            .tasks
            .get(target)
            .map(|t| t.version.clone())
            .unwrap_or_default(),
        ..Default::default()
    };
    board.apply(&Event {
        command,
        key: id(),
        at,
        seq: 0,
    })
}

fn plan(repeat: &str) -> Board {
    let mut b = Board::default();
    let task = serde_json::from_value(serde_json::json!({
        "title":"Write", "day":"2026-01-31","minutes":25,"repeat":repeat,"minute":540
    }))
    .unwrap();
    b.apply(&Event {
        seq: 1,
        key: "write".into(),
        at: 0,
        command: Command {
            op: "save".into(),
            task: Some(task),
            ..Default::default()
        },
    })
    .unwrap();
    action(&mut b, "start", 1000, "write").unwrap();
    b
}

#[test]
fn countdown_freezes_and_never_consumes_focus_or_break_time() {
    let mut b = Board::default();
    b.apply(&Event {
        seq: 1,
        key: "focus".into(),
        at: 1000,
        command: Command {
            op: "free".into(),
            countdown: true,
            minutes: 1,
            rest: 5,
            ..Default::default()
        },
    })
    .unwrap();
    assert_eq!(b.deadline(), Some(6000));
    let mut cancelled = b.clone();
    action(&mut cancelled, "stop", 3000, "focus").unwrap();
    assert_eq!(cancelled.day_log("d", 0, 400_000, 7000)["total"], 0);
    action(&mut b, "pause", 3000, "focus").unwrap();
    assert_eq!(b.deadline(), None);
    let mut b: Board = serde_json::from_slice(&serde_json::to_vec(&b).unwrap()).unwrap();
    action(&mut b, "resume", 13_000, "focus").unwrap();
    assert_eq!(b.deadline(), Some(16_000));
    let mut asleep = b.clone();
    assert!(b.advance(16_000));
    assert_eq!(b.day_log("d", 0, 400_000, 16_123)["total"], 123);
    assert_eq!(b.deadline(), Some(76_000));
    assert!(b.advance(76_000));
    let rest = b.session.as_ref().unwrap();
    assert!(rest.resting && rest.preparing);
    assert_eq!(b.deadline(), Some(81_000));
    assert!(b.advance(81_000));
    assert_eq!(b.deadline(), Some(381_000));
    assert!(asleep.advance(380_999));
    assert_eq!(asleep.deadline(), b.deadline());
    assert!(asleep.advance(381_000));
    assert!(asleep.session.is_none());
    assert_eq!(asleep.day_log("d", 0, 400_000, 400_000)["total"], 60_000);
}

#[test]
fn sleep_through_both_phases_advances_only_one_occurrence() {
    let mut b = plan("monthly");
    assert!(b.advance(2_000_000));
    assert!(!b.advance(2_000_001));
    assert!(b.session.is_none());
    assert_eq!(b.tasks["write"].day, "2026-02-28");
    assert_eq!(b.tasks["write"].minute, Some(540));
    action(&mut b, "done", 2_000_002, "write").unwrap();
    assert_eq!(b.tasks["write"].day, "2026-03-31");
}

#[test]
fn pause_survives_restart_and_old_stop_cannot_skip_the_break() {
    let mut b = plan("none");
    let sid = b.session.as_ref().unwrap().id.clone();
    action(&mut b, "pause", 2000, &sid).unwrap();
    let mut copy: Board = serde_json::from_slice(&serde_json::to_vec(&b).unwrap()).unwrap();
    assert!(!copy.advance(3_000_000));
    action(&mut copy, "resume", 3_002_000, &sid).unwrap();
    assert_eq!(copy.deadline(), Some(4_501_000));
    assert!(!copy.advance(4_500_999));
    assert!(copy.advance(4_501_000));
    assert!(copy.tasks["write"].done);
    assert!(action(&mut copy, "stop", 4_502_000, &sid).is_err());
    assert!(copy.session.unwrap().resting);
}

#[test]
fn stopping_does_not_complete_or_replace_an_active_task() {
    let mut b = plan("daily");
    assert!(action(&mut b, "start", 2000, "write").is_err());
    let sid = b.session.as_ref().unwrap().id.clone();
    action(&mut b, "stop", 3000, &sid).unwrap();
    b.advance(4_000_000);
    assert_eq!(b.tasks["write"].day, "2026-01-31");
    assert!(!b.tasks["write"].done);
}

#[test]
fn completed_repeats_stay_on_the_day_without_mutating_the_next_task() {
    let mut b = plan("daily");
    b.advance(2_000_000);
    action(&mut b, "done", 2_002_000, "write").unwrap();
    let first = b.day_log("2026-01-31", 0, 86_400_000, 2_005_000);
    assert_eq!(first["total"], 1_500_000);
    assert_eq!(first["completed"][0]["title"], "Write");
    assert_eq!(first["completed"][0]["done"], true);
    assert_eq!(first["completed"][0]["series"], "write");
    assert_eq!(first["entries"][0]["task"], first["completed"][0]["id"]);
    assert_eq!(first["completed"].as_array().unwrap().len(), 1);
    let second = b.day_log("2026-02-01", 86_400_000, 172_800_000, 2_005_000);
    assert_eq!(second["completed"][0]["day"], "2026-02-01");
    assert_eq!(second["total"], 0);
    assert_eq!(b.tasks["write"].day, "2026-02-02");
    assert_eq!(b.tasks.len(), 1);
}

#[test]
fn adding_a_repeat_to_a_completed_task_preserves_undo_and_work() {
    let mut b = plan("none");
    action(&mut b, "done", 61_000, "write").unwrap();
    let mut task = b.tasks["write"].clone();
    task.title = "Write notes".into();
    task.repeat = "daily".into();
    b.apply(&Event {
        seq: 2,
        key: id(),
        at: 62_000,
        command: Command {
            op: "save".into(),
            task: Some(task),
            ..Default::default()
        },
    })
    .unwrap();
    action(&mut b, "done", 63_000, "write").unwrap();
    assert!(!b.tasks["write"].done);
    assert_eq!(b.tasks["write"].day, "2026-01-31");
    let log = b.day_log("2026-01-31", 0, 86_400_000, 64_000);
    assert_eq!(log["entries"][0]["title"], "Write notes");
    assert_eq!(log["entries"][0]["ms"], 60_000);
    action(&mut b, "done", 65_000, "write").unwrap();
    assert_eq!(b.tasks["write"].day, "2026-02-01");
}

#[test]
fn timed_repeat_can_be_reopened_without_losing_work() {
    let mut board = plan("daily");
    board.advance(2_000_000);
    action(&mut board, "undoRepeat", 2_001_000, "write").unwrap();
    let day = board.day_log("2026-01-31", 0, 86_400_000, 2_005_000);
    assert_eq!(day["completed"], serde_json::json!([]));
    assert_eq!(day["entries"][0]["task"], "write");
    assert_eq!(day["entries"][0]["ms"], 1_500_000);
    assert_eq!(board.tasks["write"].day, "2026-01-31");
}

#[test]
fn repeat_undo_retracts_only_the_last_completion_and_keeps_time_and_anchor() {
    let mut b = plan("monthly");
    action(&mut b, "done", 61_000, "write").unwrap();
    let mut b: Board = serde_json::from_slice(&serde_json::to_vec(&b).unwrap()).unwrap();
    let feb = b.tasks["write"].version.clone();
    action(&mut b, "done", 62_000, "write").unwrap();
    let stale = Event {
        command: Command {
            op: "undoRepeat".into(),
            target: "write".into(),
            version: feb,
            ..Default::default()
        },
        at: 63_000,
        seq: 3,
        key: id(),
    };
    assert!(b.apply(&stale).is_err());
    action(&mut b, "undoRepeat", 64_000, "write").unwrap();
    assert_eq!(b.tasks["write"].day, "2026-02-28");
    let jan = b.day_log("2026-01-31", 0, 86_400_000, 65_000);
    assert_eq!(jan["total"], 60_000);
    assert_eq!(jan["completed"].as_array().unwrap().len(), 1);
    assert_eq!(
        b.day_log("2026-02-28", 0, 86_400_000, 65_000)["completed"],
        serde_json::json!([])
    );
    assert!(action(&mut b, "undoRepeat", 65_000, "write").is_err());
    action(&mut b, "done", 66_000, "write").unwrap();
    assert_eq!(b.tasks["write"].day, "2026-03-31");
    action(&mut b, "start", 67_000, "write").unwrap();
    let session = b.session.as_ref().unwrap().id.clone();
    assert!(action(&mut b, "undoRepeat", 68_000, "write").is_err());
    action(&mut b, "stop", 69_000, &session).unwrap();
    assert!(action(&mut b, "undoRepeat", 70_000, "write").is_err());
}

#[test]
fn focus_labels_add_up_across_live_ticks_and_pause_without_rounding_the_ledger() {
    let mut b = plan("none");
    let sid = b.session.as_ref().unwrap().id.clone();
    action(&mut b, "stop", 4_600, &sid).unwrap();
    b.apply(&Event {
        command: Command {
            op: "free".into(),
            minutes: 25,
            ..Default::default()
        },
        key: "free".into(),
        at: 5_000,
        seq: 0,
    })
    .unwrap();
    let log = b.day_log("d", 0, 86_400_000, 7_399);
    let rows = &log["entries"];
    assert_eq!(rows[0]["ms"], 3_600);
    assert_eq!(rows[1]["ms"], 2_399);
    assert_eq!(log["total"], 5_999);
    let fixed = rows[0]["displayMs"].as_i64().unwrap() / 1000;
    let live = rows[1]["displayMs"].as_i64().unwrap();
    for delta in [0, 1, 2350] {
        assert_eq!(fixed + (live + delta) / 1000, (5_999 + delta) / 1000);
    }
    action(&mut b, "pause", 9_749, "free").unwrap();
    let paused = b.day_log("d", 0, 86_400_000, 12_000);
    assert_eq!(paused["total"], 8_349);
    // The untitled Pomodoro now has the most elapsed time.
    assert_eq!(paused["entries"][0]["ms"], 4_749);
    assert_eq!(paused["entries"][0]["displayMs"], live + 2350);
    assert_eq!(paused["entries"][1]["displayMs"], rows[0]["displayMs"]);
}

#[test]
fn focus_splits_at_midnight_and_survives_pause_resume_delete_and_restart() {
    let mut b = plan("daily");
    let sid = b.session.as_ref().unwrap().id.clone();
    action(&mut b, "pause", 61_000, &sid).unwrap();
    action(&mut b, "resume", 161_000, &sid).unwrap();
    let mut b: Board = serde_json::from_slice(&serde_json::to_vec(&b).unwrap()).unwrap();
    assert_eq!(b.day_log("d", 0, 180_000, 170_000)["total"], 69_000);
    action(&mut b, "delete", 200_000, "write").unwrap();
    assert_eq!(b.day_log("d", 0, 180_000, 201_000)["total"], 79_000);
    let after = b.day_log("d", 180_000, 230_000, 201_000);
    assert_eq!(after["total"], 20_000);
    assert_eq!(after["entries"][0]["title"], "Write");
}
