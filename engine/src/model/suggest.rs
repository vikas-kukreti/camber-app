use super::{date, Board, Item};
use serde_json::{json, Value};
use std::{
    cmp::Reverse,
    collections::{BTreeMap, BTreeSet},
};

const MINUTE: i64 = 60_000;
const DAY: i64 = 1440 * MINUTE;

fn period(minute: u16) -> &'static str {
    match minute {
        300..720 => "in the morning",
        720..1020 => "in the afternoon",
        1020..1320 => "in the evening",
        _ => "at night",
    }
}

#[derive(Default)]
struct Work {
    recent: Option<i64>,
    matching_days: BTreeSet<i64>,
    blocks: Vec<u16>,
}

impl Work {
    fn duration(&mut self, task: &Item) -> u16 {
        // Use the median to keep an unusually long stopwatch session from
        // dominating. Respect explicit estimates within the 5–60 minute range.
        let mut minutes = task.focus_minutes();
        if self.blocks.len() >= 2 {
            self.blocks.sort_unstable();
            let mid = self.blocks.len() / 2;
            let typical = (self.blocks[(self.blocks.len() - 1) / 2] + self.blocks[mid]) / 2;
            minutes = if task.minutes == 0 {
                typical
            } else {
                minutes.min(typical)
            };
        }
        minutes.clamp(5, 60)
    }
}

impl Board {
    pub(crate) fn suggest_focus(&self, input: &Value) -> Result<Value, String> {
        let today = input["today"]
            .as_str()
            .filter(|d| date(d).is_some())
            .ok_or("Invalid day")?;
        let from = input["from"].as_i64().ok_or("Missing day start")?;
        let minute = input["minute"]
            .as_u64()
            .filter(|&m| m < 1440)
            .ok_or("Invalid minute")? as u16;
        let end = from
            .checked_add((i64::from(minute) + 1) * MINUTE)
            .ok_or("Invalid day start")?;
        let first = from.checked_sub(14 * DAY).ok_or("Invalid day start")?;

        let open: Vec<_> = self
            .tasks
            .values()
            .filter(|t| !t.done && t.day == today)
            .collect();
        if open.is_empty() {
            return Ok(json!({"task":"","minutes":25,"reason":""}));
        }
        // If nothing is available yet, or a five-minute block won't fit,
        // recommend the next scheduled task instead of overlapping its start.
        let next = |after| {
            open.iter()
                .filter_map(|t| t.minute)
                .filter(|&m| m > after)
                .min()
        };
        let start = next(minute)
            .filter(|&m| {
                m - minute < 5 || open.iter().all(|t| t.minute.is_some_and(|n| n > minute))
            })
            .unwrap_or(minute);
        let gap = next(start).map_or(60, |m| (m - start).clamp(5, 60));
        let mut candidates: BTreeMap<_, _> = open
            .into_iter()
            .filter(|t| t.minute.is_none_or(|m| m <= start))
            .map(|t| (t.id.as_str(), (t, Work::default())))
            .collect();

        // Match by series ID, never by title. The native bridge supplies one
        // local midnight, so historical clock times are approximate across DST.
        for span in self.history.spans.values() {
            if span.from < first || span.to >= end || span.to <= span.from {
                continue;
            }
            let Some((task, work)) = candidates.get_mut(span.task.as_str()) else {
                continue;
            };
            if span.to > from || (task.repeat == "none" && span.to >= end - DAY) {
                work.recent = work.recent.max(Some(span.to));
            }
            let minutes = (span.to - span.from) / MINUTE;
            if span.from >= from || minutes < 5 {
                continue;
            }
            work.blocks.push(minutes.min(60) as u16);
            let offset = span.from - from;
            if task.repeat != "none"
                && period((offset.rem_euclid(DAY) / MINUTE) as u16) == period(minute)
            {
                work.matching_days.insert(offset.div_euclid(DAY));
            }
        }

        let (_, task, block, resume, habitual) = candidates
            .into_values()
            .map(|(task, mut work)| {
                let block = work.duration(task);
                let resume = work.recent.is_some() || !task.resume_note.is_empty();
                let habitual = work.matching_days.len() >= 2;
                let priority = (
                    task.minute,
                    resume,
                    habitual,
                    block <= gap,
                    work.recent,
                    Reverse(block),
                    // Preserve the original BTreeMap tie-break independent
                    // of insertion order, title collation or UI sorting.
                    task.id.as_str(),
                );
                (priority, task, block, resume, habitual)
            })
            .max_by_key(|row| row.0)
            .unwrap();
        let minutes = block.min(gap);
        let reason = if start > minute {
            "Next on your schedule".into()
        } else if minutes < block {
            format!("{minutes} min before your next task")
        } else if resume {
            "Continue where you left off".into()
        } else if habitual {
            format!("You often work on this {}", period(minute))
        } else if task.minute.is_some() {
            "On today’s schedule".into()
        } else if minutes <= 15 {
            "A short task to get started".into()
        } else {
            "A focus block for today".into()
        };
        Ok(json!({"task":task.id, "minutes":minutes, "reason":reason}))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::Span;

    const TODAY: &str = "2026-12-29";
    const MIDNIGHT: i64 = 20 * DAY;

    fn task(id: &str, minutes: u16) -> Item {
        Item {
            id: id.into(),
            title: "Shared title".into(),
            day: TODAY.into(),
            minutes,
            repeat: "none".into(),
            ..Default::default()
        }
    }

    fn plan(tasks: Vec<Item>) -> Board {
        Board {
            tasks: tasks
                .into_iter()
                .map(|task| (task.id.clone(), task))
                .collect(),
            ..Default::default()
        }
    }

    fn suggest(board: &Board, minute: u16) -> Value {
        board
            .suggest_focus(&json!({"today":TODAY, "from":MIDNIGHT, "minute":minute}))
            .unwrap()
    }

    fn worked(b: &mut Board, task: &str, days_ago: i64, minute: i64, length: i64) {
        let from = MIDNIGHT - days_ago * DAY + minute * MINUTE;
        b.history.spans.insert(
            b.history.spans.len().to_string(),
            Span {
                task: task.into(),
                title: "Shared title".into(),
                from,
                to: from + length * MINUTE,
            },
        );
    }

    #[test]
    fn only_real_open_today_tasks_qualify() {
        let mut b = plan(vec![
            Item {
                day: String::new(),
                ..task("inbox", 5)
            },
            Item {
                day: "2026-12-28".into(),
                repeat: "daily".into(),
                ..task("old", 5)
            },
            Item {
                day: "2026-12-30".into(),
                ..task("future", 5)
            },
            Item {
                done: true,
                minute: Some(602),
                ..task("done", 5)
            },
        ]);
        assert_eq!(
            suggest(&b, 600),
            json!({"task":"","minutes":25,"reason":""})
        );
        b.tasks.insert("open".into(), task("open", 0));
        assert_eq!(suggest(&b, 600)["minutes"], 25);
        b.tasks.get_mut("open").unwrap().minutes = 1440;
        assert_eq!(suggest(&b, 600)["minutes"], 60);
        b.tasks.get_mut("open").unwrap().minutes = 1;
        assert_eq!(suggest(&b, 600)["minutes"], 5);
        assert!(b
            .suggest_focus(&json!({"today":TODAY,"from":MIDNIGHT,"minute":1440}))
            .is_err());
    }

    #[test]
    fn prioritize_due_work_and_respect_upcoming_start_times() {
        let mut b = plan(vec![
            task("short", 10),
            Item {
                minute: Some(595),
                ..task("due", 45)
            },
            Item {
                minute: Some(620),
                ..task("next", 25)
            },
        ]);
        assert_eq!(
            suggest(&b, 600),
            json!({"task":"due","minutes":20,"reason":"20 min before your next task"})
        );
        assert_eq!(suggest(&b, 616)["task"], "next");
        assert_eq!(suggest(&b, 620)["task"], "next");
        b.tasks.remove("due");
        assert_eq!(suggest(&b, 600)["task"], "short");
        b.tasks.remove("short");
        assert_eq!(suggest(&b, 600)["task"], "next");
    }

    #[test]
    fn either_a_note_or_recent_focus_can_resume_work() {
        let mut b = plan(vec![task("short", 10), task("draft", 45)]);
        worked(&mut b, "draft", 2, 540, 20);
        assert_eq!(suggest(&b, 600)["task"], "short");
        b.tasks.get_mut("draft").unwrap().resume_note = "Continue at chapter two".into();
        assert_eq!(suggest(&b, 600)["task"], "draft");
        b.tasks.get_mut("draft").unwrap().resume_note.clear();
        worked(&mut b, "draft", 0, 570, 7);
        let before = json!(b);
        assert_eq!(
            suggest(&b, 600),
            json!({"task":"draft","minutes":45,"reason":"Continue where you left off"})
        );
        assert_eq!(json!(b), before);
    }

    #[test]
    fn tied_scores_use_the_same_id_across_devices() {
        let a = task("a", 10);
        let z = task("z", 10);
        let mut left = plan(vec![a.clone(), z.clone()]);
        let right = plan(vec![z, a]);
        left.tasks.get_mut("a").unwrap().title = "Zebra".into();
        assert_eq!(suggest(&left, 600)["task"], "z");
        assert_eq!(suggest(&left, 600), suggest(&right, 600));

        // A real priority difference must win before the final tie-break.
        worked(&mut left, "a", 0, 570, 10);
        assert_eq!(suggest(&left, 600)["task"], "a");
        left.tasks.get_mut("z").unwrap().minute = Some(600);
        assert_eq!(suggest(&left, 600)["task"], "z");
    }

    #[test]
    fn learn_a_recurring_time_and_typical_duration_by_id_over_distinct_days() {
        let mut b = plan(vec![
            task("short", 10),
            Item {
                repeat: "daily".into(),
                ..task("series", 0)
            },
        ]);
        worked(&mut b, "series", 15, 540, 5);
        worked(&mut b, "series", 14, 540, 20);
        worked(&mut b, "series", 14, 580, 120);
        worked(&mut b, "series", 3, 535, 1);
        worked(&mut b, "different", 4, 540, 20);
        assert_eq!(suggest(&b, 550)["task"], "short");
        worked(&mut b, "series", 2, 540, 15);
        assert_eq!(
            suggest(&b, 550),
            json!({"task":"series","minutes":20,"reason":"You often work on this in the morning"})
        );
        assert_eq!(suggest(&b, 830)["task"], "short");
    }
}
