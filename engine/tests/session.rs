use planner_engine::*;
use serde_json::json;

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
fn finish_is_bound_to_the_original_session_even_on_the_same_task_version() {
    let mut b = plan("none");
    let first = b.session.as_ref().unwrap().id.clone();
    let finish: Event = serde_json::from_value(json!({
        "at":2000,"seq":1,"key":"offline",
        "command":{"op":"done","target":"write","version":"write","expectedSession":first}
    }))
    .unwrap();
    let mut unchanged = b.clone();
    unchanged.apply(&finish).unwrap();
    assert!(unchanged.tasks["write"].done && unchanged.session.is_none());

    action(&mut b, "stop", 3000, &first).unwrap();
    assert!(b.apply(&finish).is_err());
    action(&mut b, "start", 4000, "write").unwrap();
    let before = json!(b);
    assert!(b.apply(&finish).is_err());
    assert_eq!(json!(b), before);
    // Old queued checkmarks and task-list completion still use task versions.
    action(&mut b, "done", 5000, "write").unwrap();
    assert!(b.tasks["write"].done && b.session.is_none());
}

fn intervals(keep_open: bool) -> Board {
    let mut b = plan("daily");
    b.session = None;
    b.tasks.get_mut("write").unwrap().minutes = 65;
    b.apply(&Event {
        key: "focus".into(),
        at: 0,
        seq: 1,
        command: Command {
            op: "start".into(),
            today: "2026-01-31".into(),
            target: "write".into(),
            version: "write".into(),
            rest: 5,
            keep_open,
            intervals: true,
            countdown: true,
            ..Default::default()
        },
    })
    .unwrap();
    b
}

#[test]
fn interval_deadlines_and_history_survive_sleep_and_restart() {
    for keep in [true, false] {
        let mut b = intervals(keep);
        let mut asleep = b.clone();
        let end = 80 * 60_000 + 6 * COUNTDOWN_MS;
        while let Some(deadline) = b.deadline() {
            let session = b.session.as_ref().unwrap();
            assert_eq!(session.planned_end(), end);
            if session.remaining_focus > 0 {
                assert_eq!(b.tasks["write"].day, "2026-01-31");
            }
            b.advance(deadline);
            b = serde_json::from_slice(&serde_json::to_vec(&b).unwrap()).unwrap();
        }
        asleep.advance(end);
        let log = b.day_log("2026-01-31", 0, end, end);
        assert_eq!(log["total"], 65 * 60_000);
        assert_eq!(log, asleep.day_log("2026-01-31", 0, end, end));
        assert_eq!(
            log["completed"].as_array().unwrap().len(),
            usize::from(!keep)
        );
        assert_eq!(
            b.tasks["write"].day,
            if keep { "2026-01-31" } else { "2026-02-01" }
        );
    }
}

#[test]
fn optional_estimate_uses_a_default_without_changing_the_task() {
    let mut b = Board::default();
    for (key, minutes, duration) in [("a", 0, 25), ("b", 75, 75)] {
        let command = serde_json::from_value(json!({
            "op":"save","task":{"title":"Review","repeat":"none","minutes":minutes}
        }))
        .unwrap();
        b.apply(&Event {
            key: key.into(),
            seq: 1,
            at: 0,
            command,
        })
        .unwrap();
        action(&mut b, "start", 100, key).unwrap();
        let s = b.session.take().unwrap();
        assert_eq!(s.end - s.start, duration * 60_000);
        assert_eq!(b.tasks[key].minutes, minutes);
        assert!(b.tasks[key].valid());
    }
    let mut copy = b.clone();
    copy.use_legacy_estimates();
    assert_eq!(copy.tasks["a"].minutes, 25);
    assert_eq!(copy.tasks["b"].minutes, 75);
    assert_eq!(b.tasks["a"].minutes, 0);
}

#[test]
fn stopwatch_excludes_pauses_and_keeps_history_across_days_and_restart() {
    const DAY: i64 = 86_400_000;
    let mut b = plan("daily");
    b.session = None;
    // A stopwatch takes priority even when the device uses breaks and intervals.
    b.apply(&Event {
        seq: 1,
        at: DAY - 500,
        key: "clock".into(),
        command: Command {
            op: "start".into(),
            target: "write".into(),
            version: "write".into(),
            count_up: true,
            minutes: 90,
            countdown: true,
            intervals: true,
            rest: 10,
            ..Default::default()
        },
    })
    .unwrap();
    assert_eq!(b.deadline(), None);
    let s = b.session.as_ref().unwrap();
    assert!(s.count_up && s.keep_open && !s.preparing && !s.countdown && !s.resting);
    assert_eq!((s.end, s.rest, s.remaining_focus), (0, 0, 0));
    let live = b.day_log("d", DAY, DAY * 2, DAY + 350);
    assert_eq!(live["total"], 350);
    assert_eq!(live["entries"][0]["running"], true);
    assert_eq!(live["until"], DAY * 2);
    action(&mut b, "pause", DAY + 500, "clock").unwrap();
    let paused = b.day_log("d", DAY, DAY * 2, DAY + 3000);
    assert_eq!(paused["total"], 500);
    assert_eq!(paused["entries"][0]["running"], false);
    let mut b: Board = serde_json::from_slice(&serde_json::to_vec(&b).unwrap()).unwrap();
    action(&mut b, "resume", DAY + 8000, "clock").unwrap();
    let s = b.session.as_ref().unwrap();
    assert_eq!(s.end, 0);
    assert_eq!(s.start, DAY + 7000);
    assert!(!b.advance(DAY * 3));
    action(&mut b, "stop", DAY * 3 + 200, "clock").unwrap();
    assert!(b.session.is_none());
    assert_eq!(b.day_log("d", 0, DAY, DAY * 4)["total"], 500);
    assert_eq!(b.day_log("d", DAY, DAY * 2, DAY * 4)["total"], DAY - 7500);
    assert_eq!(b.day_log("d", DAY * 2, DAY * 3, DAY * 4)["total"], DAY);
    assert_eq!(b.day_log("d", DAY * 3, DAY * 4, DAY * 4)["total"], 200);
    assert_eq!(b.tasks["write"].day, "2026-01-31");
    assert!(!b.tasks["write"].done);
}

#[test]
fn paused_free_stopwatch_saves_only_the_work_before_pause() {
    let mut b = Board::default();
    b.apply(&Event {
        seq: 1,
        at: 100,
        key: "watch".into(),
        command: serde_json::from_value(json!({"op":"free","countUp":true})).unwrap(),
    })
    .unwrap();
    action(&mut b, "pause", 150, "watch").unwrap();
    action(&mut b, "stop", 10000, "watch").unwrap();
    let log = b.day_log("d", 0, 20_000, 15_000);
    assert_eq!(log["total"], 50);
    assert_eq!(log["entries"][0]["free"], true);
    assert!(b.session.is_none());
}

#[test]
fn skipping_an_intermediate_break_preserves_work_and_rejects_stale_actions() {
    let mut b = intervals(true);
    let start_break = 30 * 60_000 + COUNTDOWN_MS;
    b.advance(start_break);
    let rest = b.session.as_ref().unwrap().id.clone();
    action(&mut b, "pause", start_break + 7000, &rest).unwrap();
    action(&mut b, "stop", start_break + 15000, &rest).unwrap();
    let next = b.session.as_ref().unwrap();
    assert!(!next.resting && next.pause.is_none() && next.preparing);
    assert_eq!(next.remaining_focus, 5);
    assert_eq!(next.start, start_break + 20000);
    let id = next.id.clone();
    assert!(action(&mut b, "stop", start_break + 21000, &rest).is_err());
    action(&mut b, "stop", start_break + 22000, &id).unwrap();
    assert!(b.session.is_none());
    assert_eq!(b.day_log("d", 0, 86400000, 86400000)["total"], 1802000);
    assert_eq!(b.tasks["write"].day, "2026-01-31");
}

#[test]
fn legacy_board_and_queued_edits_distinguish_omissions_from_clears() {
    let mut board: Board = serde_json::from_value(json!({
        "session":null, "tasks":{"a":{"id":"a","title":"Old","version":"v1","minutes":5,"repeat":"none"}}
    })).unwrap();
    let loaded = serde_json::to_value(&board.tasks["a"]).unwrap();
    assert_eq!(loaded["notes"], "");
    assert_eq!(loaded["resumeNote"], "");
    assert_eq!(loaded["subtasks"], json!([]));

    let rows = json!([{"title":"First","done":true},{"title":"Second","done":false}]);
    for (fields, notes, subtasks) in [
        (
            json!({"notes":" \nα\n β\t","subtasks":[
                {"title":" First ","done":true},{"title":"\t "},{"title":"Second"}
            ]}),
            "α\n β",
            rows.clone(),
        ),
        (json!({}), "α\n β", rows.clone()),
        (json!({"notes":""}), "", rows),
        (json!({"notes":"text","subtasks":[]}), "text", json!([])),
        (json!({"notes":"","subtasks":[]}), "", json!([])),
    ] {
        let mut task = json!({"id":"a","version":board.tasks["a"].version,
                              "title":" Scheduled ","day":"2026-01-31","minutes":10,"repeat":"none"});
        if task["version"] == "v1" {
            task["resumeNote"] = json!("   pick up here\n");
        }
        task.as_object_mut()
            .unwrap()
            .extend(fields.as_object().unwrap().clone());
        let command: Command = serde_json::from_value(json!({"op":"save","task":task})).unwrap();
        let queued = serde_json::to_vec(&command).unwrap();
        board
            .apply(&Event {
                seq: 1,
                key: id(),
                at: 1,
                command: serde_json::from_slice(&queued).unwrap(),
            })
            .unwrap();
        board = serde_json::from_slice(&serde_json::to_vec(&board).unwrap()).unwrap();
        let item = serde_json::to_value(&board.tasks["a"]).unwrap();
        assert_eq!(item["title"], "Scheduled");
        assert_eq!(item["notes"], notes);
        assert_eq!(item["resumeNote"], "pick up here");
        assert_eq!(item["subtasks"], subtasks);
    }
}

#[test]
fn task_limits_count_utf8_bytes_and_nonempty_rows_after_trimming() {
    let notes = "🪶".repeat(4096);
    let title = "é".repeat(512);
    let mut rows = vec![json!({"title":format!(" {title} "),"done":false}); 64];
    rows.push(json!({"title":"\n "}));
    let item: Item =
        serde_json::from_value(json!({"notes":format!("\n{notes} "),"subtasks":rows})).unwrap();
    assert_eq!(item.notes.len(), 16384);
    assert_eq!(item.subtasks.len(), 64);
    assert_eq!(item.subtasks[0].title.len(), 1024);
    rows.push(json!({"title":"one more"}));
    for (fields, message) in [
        (json!({"notes":format!("{notes}x")}), "16384"),
        (json!({"resumeNote":format!("{notes}x")}), "16384"),
        (json!({"subtasks":[{"title":format!("{title}x")}]}), "1024"),
        (json!({"subtasks":rows}), "64"),
        (json!({"notes":null}), "Notes"),
        (json!({"subtasks":[{"title":"x","done":"yes"}]}), "Subtasks"),
    ] {
        let err =
            serde_json::from_value::<Command>(json!({"op":"save","task":fields})).unwrap_err();
        assert!(err.to_string().contains(message), "{err}");
    }
}

#[test]
fn timed_repeat_preserves_details_in_history_and_undo_restores_checks() {
    let mut board = plan("daily");
    let mut task = board.tasks["write"].clone();
    task.notes = "Draft\nthen review".into();
    task.resume_note = "Check paragraph 2".into();
    task.subtasks = vec![
        Subtask {
            title: "Draft".into(),
            done: true,
        },
        Subtask {
            title: "Review".into(),
            done: false,
        },
    ];
    board
        .apply(&Event {
            seq: 2,
            key: id(),
            at: 2000,
            command: Command {
                op: "save".into(),
                task: Some(task.clone()),
                ..Default::default()
            },
        })
        .unwrap();
    assert!(board.advance(2_000_000));
    let seed: Board = serde_json::from_slice(&serde_json::to_vec(&board).unwrap()).unwrap();
    let mut board = Board::default();
    assert!(!board.history.import(&seed.history, &Default::default()));
    assert!(!board.import_task(&seed.tasks["write"], &seed.history));
    let snapshot = &board.day_log(&task.day, 0, 86_400_000, 2_001_000)["completed"][0];
    assert_eq!(snapshot["notes"], task.notes);
    assert_eq!(snapshot["resumeNote"], task.resume_note);
    assert_eq!(snapshot["subtasks"], json!(task.subtasks));
    let next = &board.tasks["write"];
    assert_eq!(next.notes, task.notes);
    assert!(next.resume_note.is_empty());
    assert_eq!(
        json!(next.subtasks),
        json!([
            {"title":"Draft","done":false},{"title":"Review","done":false}
        ])
    );
    action(&mut board, "undoRepeat", 2_001_000, "write").unwrap();
    assert_eq!(board.tasks["write"].subtasks, task.subtasks);
    assert_eq!(board.tasks["write"].notes, task.notes);
    assert_eq!(board.tasks["write"].resume_note, task.resume_note);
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
fn undo_overdue_move_keeps_short_month_anchor_and_rejects_stale_snapshot() {
    let mut b = plan("monthly");
    action(&mut b, "done", 61_000, "write").unwrap();
    let mut original = b.tasks["write"].clone();
    assert_eq!(original.day, "2026-02-28");
    let mut moved = original.clone();
    moved.day = "2026-03-04".into();
    let save = |task, at, restore_anchor| Event {
        command: Command {
            op: "save".into(),
            task: Some(task),
            restore_anchor,
            ..Default::default()
        },
        at,
        seq: 0,
        key: id(),
    };
    b.apply(&save(moved, 62_000, false)).unwrap();
    original.version.clone_from(&b.tasks["write"].version);
    let mut edited = b.clone();
    edited
        .apply(&save(original.clone(), 63_000, false))
        .unwrap();
    action(&mut edited, "done", 64_000, "write").unwrap();
    assert_eq!(edited.tasks["write"].day, "2026-03-28");
    let undo = save(original.clone(), 63_000, true);
    let wire = serde_json::to_vec(&undo).unwrap();
    b.apply(&serde_json::from_slice(&wire).unwrap()).unwrap();
    assert_eq!(b.tasks["write"].day, "2026-02-28");
    action(&mut b, "done", 64_000, "write").unwrap();
    assert_eq!(b.tasks["write"].day, "2026-03-31");
    assert!(b.apply(&save(original, 65_000, true)).is_err());
    assert_eq!(b.tasks["write"].day, "2026-03-31");
    assert_eq!(
        b.day_log("2026-01-31", 0, 86_400_000, 66_000)["total"],
        60_000
    );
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
