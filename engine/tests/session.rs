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
