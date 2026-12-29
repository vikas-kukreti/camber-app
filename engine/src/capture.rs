//! Parse trailing planning phrases locally. Never reinterpret the middle of a
//! title, or discard a title made entirely of scheduling words.
use serde_json::{json, Value};
use time::{macros::format_description, Date, Duration};

fn date(text: &str) -> Option<Date> {
    let d = Date::parse(text, format_description!("[year]-[month]-[day]")).ok()?;
    (1..=9999).contains(&d.year()).then_some(d)
}

fn clock(text: &str, at: bool) -> Option<u16> {
    let meridian = text.ends_with("am") || text.ends_with("pm");
    let digits = if meridian {
        &text[..text.len() - 2]
    } else {
        text
    };
    let (hour, mins) = match digits.split_once(':') {
        Some((h, m)) if m.len() == 2 => (h, m.parse::<u16>().ok()?),
        None if at || meridian => (digits, 0),
        _ => return None,
    };
    if hour.len() > 2 || mins >= 60 || !hour.bytes().all(|c| c.is_ascii_digit()) {
        return None;
    }
    let h = hour.parse::<u16>().ok()?;
    if meridian {
        return (1..=12)
            .contains(&h)
            .then(|| (h % 12 + 12 * u16::from(text.ends_with("pm"))) * 60 + mins);
    }
    (h < 24).then(|| h * 60 + mins)
}

fn duration(text: &str) -> Option<u16> {
    let (n, scale) = [
        "minutes", "minute", "mins", "min", "m", "hours", "hour", "hrs", "hr", "h",
    ]
    .iter()
    .find_map(|unit| {
        text.strip_suffix(unit)
            .map(|n| (n, if unit.starts_with('h') { 60 } else { 1 }))
    })?;
    let mins = n.parse::<u16>().ok()?.checked_mul(scale)?;
    (1..=1440).contains(&mins).then_some(mins)
}

pub(crate) fn parse(input: &Value) -> Result<Value, String> {
    let raw = input["title"].as_str().unwrap_or_default().trim();
    let today = date(input["today"].as_str().unwrap_or_default()).ok_or("Check today's date.")?;
    let default_day = input["day"]
        .as_str()
        .unwrap_or_else(|| input["today"].as_str().unwrap_or_default());
    let literal = |title: &str| {
        json!({"title":title,"day":default_day,"minute":null,
        "minutes":0,"estimated":false,"repeat":"none","parsed":false})
    };
    if let Some(escaped) = raw.strip_prefix('\\').filter(|v| !v.trim().is_empty()) {
        return Ok(literal(escaped.trim()));
    }
    let mut words: Vec<_> = raw.split_whitespace().collect();
    let mut day = None;
    let mut minute = None;
    let mut ambiguous_hour = false;
    let mut minutes = None;
    let mut rule = "none";
    let mut default_time = None;
    while !words.is_empty() {
        let len = words.len();
        let tail = words[len - 1].to_ascii_lowercase();
        let prev = words
            .iter()
            .rev()
            .nth(1)
            .unwrap_or(&"")
            .to_ascii_lowercase();
        let pair = format!("{prev}{tail}");
        if minute.is_none() {
            let separate = matches!(tail.as_str(), "am" | "pm");
            let n = if separate { 2 } else { 1 };
            let at = len > n && words[len - n - 1].eq_ignore_ascii_case("at");
            if let Some(m) = clock(if separate { &pair } else { &tail }, at) {
                minute = Some(m);
                ambiguous_hour = at && !separate && !tail.ends_with("am") && !tail.ends_with("pm");
                words.truncate(len - n - usize::from(at));
                continue;
            }
        }
        if minutes.is_none() {
            if let Some((m, n)) = duration(&tail)
                .map(|m| (m, 1))
                .or_else(|| duration(&pair).map(|m| (m, 2)))
            {
                minutes = Some(m);
                words.truncate(len - n);
                if words.last().is_some_and(|v| v.eq_ignore_ascii_case("for")) {
                    words.pop();
                }
                continue;
            }
        }
        if rule == "none" {
            let every = prev == "every";
            let repeat = match tail.as_str() {
                "daily" => Some("daily"),
                "day" | "night" | "morning" | "evening" if every => Some("daily"),
                "weekdays" => Some("weekdays"),
                "weekday" if every => Some("weekdays"),
                "weekly" => Some("weekly"),
                "week" if every => Some("weekly"),
                "monthly" => Some("monthly"),
                "month" if every => Some("monthly"),
                "yearly" => Some("yearly"),
                "year" if every => Some("yearly"),
                _ => None,
            };
            if let Some(r) = repeat {
                rule = r;
                default_time = match tail.as_str() {
                    "morning" => Some(9 * 60),
                    "night" => Some(20 * 60),
                    "evening" => Some(18 * 60),
                    _ => None,
                };
                words.truncate(len - 1 - usize::from(every));
                continue;
            }
        }
        if day.is_none() {
            let weekday = [
                "monday",
                "tuesday",
                "wednesday",
                "thursday",
                "friday",
                "saturday",
                "sunday",
            ]
            .iter()
            .position(|&d| d == tail);
            let value = match tail.as_str() {
                "today" => Some(today),
                "tomorrow" => today.next_day(),
                "tonight" => {
                    default_time = Some(20 * 60);
                    Some(today)
                }
                _ => {
                    if let Some(index) = weekday {
                        let mut offset = (index as i64
                            - i64::from(today.weekday().number_days_from_monday()))
                        .rem_euclid(7);
                        if prev == "next" && offset == 0 {
                            offset = 7;
                        }
                        today.checked_add(Duration::days(offset))
                    } else {
                        date(&tail)
                    }
                }
            };
            if let Some(d) = value {
                day = Some(d);
                words.pop();
                if weekday.is_some() && prev == "every" && rule == "none" {
                    words.pop();
                    rule = "weekly";
                } else if prev == "on" || (weekday.is_some() && prev == "next") {
                    words.pop();
                }
                continue;
            }
        }
        break;
    }
    if words.is_empty() || words.len() == raw.split_whitespace().count() {
        return Ok(literal(raw));
    }
    let last = *words.last().unwrap();
    let end = last.as_ptr() as usize - raw.as_ptr() as usize + last.len();
    let minute = match (minute, default_time) {
        (Some(m), Some(t)) if ambiguous_hour && t >= 720 && (60..720).contains(&m) => Some(m + 720),
        _ => minute.or(default_time),
    };
    let mut day = day.or_else(|| date(default_day));
    if day.is_none() && (minute.is_some() || rule != "none") {
        day = Some(today);
    }
    if rule == "weekdays" {
        if let Some(d) = day {
            let n = d.weekday().number_days_from_monday();
            if n >= 5 {
                day = d.checked_add(Duration::days(i64::from(7 - n)));
            }
        }
    }
    Ok(
        json!({"title":&raw[..end],"day":day.map(|d| d.to_string()).unwrap_or_default(),
        "minute":minute,"repeat":rule,"minutes":minutes.unwrap_or(0),"estimated":minutes.is_some(),"parsed":true}),
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    fn capture(s: &str) -> Value {
        parse(&json!({"title":s,"today":"2026-12-29","day":""})).unwrap()
    }
    #[test]
    fn planning_phrases() {
        for (raw, title, day, minute, minutes, repeat) in [
            (
                "Buy groceries tomorrow at 6pm",
                "Buy groceries",
                "2026-12-30",
                Some(1080),
                0,
                "none",
            ),
            ("DSA 45m", "DSA", "", None, 45, "none"),
            (
                "Read every night at 9pm",
                "Read",
                "2026-12-29",
                Some(1260),
                0,
                "daily",
            ),
            (
                "Read every night at 9",
                "Read",
                "2026-12-29",
                Some(1260),
                0,
                "daily",
            ),
            (
                "Submit assignment Friday",
                "Submit assignment",
                "2027-01-01",
                None,
                0,
                "none",
            ),
            (
                "Call Mom tomorrow",
                "Call Mom",
                "2026-12-30",
                None,
                0,
                "none",
            ),
            (
                "Yoga every Monday at 7:30 am for 1 hour",
                "Yoga",
                "2027-01-04",
                Some(450),
                60,
                "weekly",
            ),
            (
                "旅行 2027-01-04 12:01am",
                "旅行",
                "2027-01-04",
                Some(1),
                0,
                "none",
            ),
        ] {
            let v = capture(raw);
            assert_eq!(v["title"], title);
            assert_eq!(v["day"], day);
            assert_eq!(v["minute"], json!(minute));
            assert_eq!(v["minutes"], minutes);
            assert_eq!(v["repeat"], repeat);
        }
    }
    #[test]
    fn preserve_titles() {
        for title in [
            "Friday",
            "Tomorrow at 6pm",
            "A  project",
            "DSA 1500m",
            "Stay at 25:00",
            "Plan Friday meeting",
            "Book 2026-02-29",
            "A 0min",
        ] {
            assert_eq!(capture(title)["title"], title);
        }
        assert_eq!(capture("\\Meet Friday")["title"], "Meet Friday");
    }
}
