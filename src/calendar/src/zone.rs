//! Time zones from the system's zone database (TZif files): a local time in
//! a TZID as UTC, to match a RECURRENCE-ID whatever zone each side wrote it
//! in, and a VTIMEZONE for a zone a file names without one.

use crate::ical::Component;

const DATABASE: &str = "/usr/share/zoneinfo";
const DAY: i64 = 86400;

// ---- the calendar

fn is_leap(y: i64) -> bool {
    (y % 4 == 0 && y % 100 != 0) || y % 400 == 0
}

fn month_days(y: i64, m: i64) -> i64 {
    match m {
        1 | 3 | 5 | 7 | 8 | 10 | 12 => 31,
        4 | 6 | 9 | 11 => 30,
        _ if is_leap(y) => 29,
        _ => 28,
    }
}

/// Days from 1970-01-01 to <y>-<m>-<d>.
fn days_from_civil(y: i64, m: i64, d: i64) -> i64 {
    let y = if m <= 2 { y - 1 } else { y };
    let era = y.div_euclid(400);
    let yoe = y - era * 400;
    let mp = (m + 9) % 12;
    let doy = (153 * mp + 2) / 5 + d - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    era * 146097 + doe - 719468
}

fn civil_from_days(z: i64) -> (i64, i64, i64) {
    let z = z + 719468;
    let era = z.div_euclid(146097);
    let doe = z - era * 146097;
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    let y = yoe + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    (if m <= 2 { y + 1 } else { y }, m, d)
}

/// Sunday 0 to Saturday 6.
fn weekday(days: i64) -> i64 {
    (days + 4).rem_euclid(7)
}

/// Seconds since 1970 as YYYYMMDDTHHMMSS.
pub fn format_stamp(seconds: i64) -> String {
    let (y, m, d) = civil_from_days(seconds.div_euclid(86400));
    let s = seconds.rem_euclid(86400);
    format!(
        "{y:04}{m:02}{d:02}T{:02}{:02}{:02}",
        s / 3600,
        s / 60 % 60,
        s % 60
    )
}

// ---- the rule a zone goes by after the last change its file lists: a POSIX
//      TZ string, "CET-1CEST,M3.5.0,M10.5.0/3"

/// Mm.w.d/time: the <week>-th <weekday> of <month>, 5 the last, and the
/// seconds after its midnight, which can be negative or past a day.
#[derive(Debug, Clone, PartialEq)]
struct Rule {
    month: i64,
    week: i64,
    weekday: i64,
    at: i64,
}

impl Rule {
    fn parse(text: &str) -> Option<Rule> {
        let (day, at) = text.split_once('/').unwrap_or((text, "2"));
        let mut parts = day.strip_prefix('M')?.split('.').map(|n| n.parse().ok());
        let rule = Rule {
            month: parts.next()??,
            week: parts.next()??,
            weekday: parts.next()??,
            at: hms(at)?,
        };
        ((1..=12).contains(&rule.month)
            && (1..=5).contains(&rule.week)
            && (0..=6).contains(&rule.weekday))
        .then_some(rule)
    }

    /// The local time of the change in <year>, in seconds since 1970.
    fn local(&self, year: i64) -> i64 {
        let first = days_from_civil(year, self.month, 1);
        let mut day = first + (self.weekday - weekday(first)).rem_euclid(7) + 7 * (self.week - 1);
        if day >= first + month_days(year, self.month) {
            day -= 7;
        }
        day * DAY + self.at
    }
}

/// "[+-]h[:mm[:ss]]" in seconds.
fn hms(text: &str) -> Option<i64> {
    let (sign, rest) = match text.strip_prefix('-') {
        Some(rest) => (-1, rest),
        None => (1, text.strip_prefix('+').unwrap_or(text)),
    };
    let mut seconds = 0;
    for (part, unit) in rest.split(':').zip([3600, 60, 1]) {
        seconds += i64::from(part.parse::<u16>().ok()?) * unit;
    }
    Some(sign * seconds)
}

#[derive(Debug, Clone, PartialEq)]
struct Summer {
    offset: i64,
    name: String,
    start: Rule,
    end: Rule,
}

#[derive(Debug, Clone, PartialEq)]
struct Rules {
    offset: i64,
    name: String,
    summer: Option<Summer>,
}

/// The name and the offset <text> begins with, and the rest. West is
/// positive there, and here negative.
fn named_offset(text: &str) -> Option<(String, Option<i64>, &str)> {
    let (name, rest) = match text.strip_prefix('<') {
        Some(quoted) => quoted.split_once('>')?,
        None => text.split_at(
            text.find(|c: char| !c.is_ascii_alphabetic())
                .unwrap_or(text.len()),
        ),
    };
    let (offset, rest) = rest.split_at(
        rest.find(|c: char| !(c.is_ascii_digit() || matches!(c, ':' | '+' | '-')))
            .unwrap_or(rest.len()),
    );
    let offset = match offset {
        "" => None,
        said => Some(-hms(said)?),
    };
    (!name.is_empty()).then(|| (name.to_string(), offset, rest))
}

impl Rules {
    fn parse(text: &str) -> Option<Rules> {
        let (name, offset, rest) = named_offset(text)?;
        let offset = offset?;
        let summer = match rest {
            "" => None,
            rest => {
                let (name, its, rest) = named_offset(rest)?;
                let (start, end) = rest.strip_prefix(',')?.split_once(',')?;
                Some(Summer {
                    offset: its.unwrap_or(offset + 3600),
                    name,
                    start: Rule::parse(start)?,
                    end: Rule::parse(end)?,
                })
            }
        };
        Some(Rules {
            offset,
            name,
            summer,
        })
    }

    /// The changes of <year>: to summer time, and back.
    fn changes(&self, year: i64) -> Option<(i64, i64)> {
        let summer = self.summer.as_ref()?;
        Some((
            summer.start.local(year) - self.offset,
            summer.end.local(year) - summer.offset,
        ))
    }

    fn at(&self, utc: i64) -> (i64, bool) {
        let year = civil_from_days(utc.div_euclid(DAY)).0;
        let (Some(summer), Some((start, end))) = (&self.summer, self.changes(year)) else {
            return (self.offset, false);
        };
        let on = if start < end {
            (start..end).contains(&utc)
        } else {
            !(end..start).contains(&utc)
        };
        if on {
            (summer.offset, true)
        } else {
            (self.offset, false)
        }
    }
}

// ---- TZif

#[derive(Debug, Clone)]
struct Zone {
    /// What the clock is before the first change: its offset from UTC, and
    /// whether it is summer time.
    before: (i64, bool),
    /// The UTC instants of the changes, and what each changes to.
    changes: Vec<(i64, (i64, bool))>,
    rules: Option<Rules>,
}

impl Zone {
    /// A zone by its name in the database, or none for what is no name.
    fn load(name: &str) -> Option<Zone> {
        let named = name.split('/').all(|part| {
            !part.is_empty()
                && part
                    .bytes()
                    .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'_' | b'+' | b'-'))
        });
        Zone::parse(&std::fs::read(named.then(|| format!("{DATABASE}/{name}"))?).ok()?)
    }

    /// The second part of a file, with 64-bit times, after the one for
    /// programs that read no more than 32.
    fn parse(data: &[u8]) -> Option<Zone> {
        let counts = |at: usize| -> Option<[usize; 6]> {
            let mut counts = [0; 6];
            for (i, count) in counts.iter_mut().enumerate() {
                let at = at + 20 + 4 * i;
                *count = u32::from_be_bytes(data.get(at..at + 4)?.try_into().ok()?) as usize;
            }
            Some(counts)
        };
        if !data.starts_with(b"TZif") || *data.get(4)? < b'2' {
            return None;
        }
        let [isutc, isstd, leap, time, kind, chars] = counts(0)?;
        let second = 44 + time * 5 + kind * 6 + chars + leap * 8 + isstd + isutc;
        let [isutc, isstd, leap, time, kind, chars] = counts(second)?;
        let times = second + 44;
        let kinds = times + time * 9;
        let footer = kinds + kind * 6 + chars + leap * 12 + isstd + isutc;
        let kind_of = |n: usize| -> Option<(i64, bool)> {
            let at = kinds + n * 6;
            let offset = i32::from_be_bytes(data.get(at..at + 4)?.try_into().ok()?);
            (n < kind).then_some((i64::from(offset), *data.get(at + 4)? != 0))
        };
        let mut changes = Vec::new();
        for i in 0..time {
            let at = times + i * 8;
            let utc = i64::from_be_bytes(data.get(at..at + 8)?.try_into().ok()?);
            changes.push((utc, kind_of(usize::from(*data.get(times + time * 8 + i)?))?));
        }
        let rule = std::str::from_utf8(data.get(footer..)?).ok()?.trim();
        Some(Zone {
            before: kind_of(0)?,
            changes,
            rules: match rule {
                "" => None,
                rule => Some(Rules::parse(rule)?),
            },
        })
    }

    /// The offset at a UTC instant, and whether it is summer time.
    fn at(&self, utc: i64) -> (i64, bool) {
        let past = self.changes.partition_point(|(at, _)| *at <= utc);
        match &self.rules {
            Some(rules) if past == self.changes.len() => rules.at(utc),
            _ if past == 0 => self.before,
            _ => self.changes[past - 1].1,
        }
    }

    /// The offset of a local time: of one the clock shows twice, the first;
    /// of one it skips, the offset before.
    fn of_local(&self, local: i64) -> i64 {
        let (before, after) = (self.at(local - DAY).0, self.at(local + DAY).0);
        let holds = |offset: i64| self.at(local - offset).0 == offset;
        if !holds(before) && holds(after) {
            after
        } else {
            before
        }
    }
}

/// The zone a TZID names: itself, or its last two parts where it has more
/// (/mozilla.org/20050126_1/Europe/Rome, as some programs write them).
fn zone(tzid: &str) -> Option<Zone> {
    Zone::load(tzid).or_else(|| {
        let parts: Vec<&str> = tzid.trim_matches('/').split('/').collect();
        Zone::load(&parts.get(parts.len().checked_sub(2)?..)?.join("/"))
    })
}

/// A DATE-TIME as UTC where its zone is known; else as written.
pub fn instant(text: &str, tzid: Option<&str>) -> String {
    let text = text.trim();
    let utc = || {
        let (date, time) = text.split_once('T')?;
        if date.len() != 8
            || time.len() != 6
            || !date.bytes().chain(time.bytes()).all(|b| b.is_ascii_digit())
        {
            return None;
        }
        let n = |digits: &str| digits.parse::<i64>().ok();
        let (y, m, d) = (n(&date[..4])?, n(&date[4..6])?, n(&date[6..])?);
        let (h, mi, s) = (n(&time[..2])?, n(&time[2..4])?, n(&time[4..])?);
        if !(1..=12).contains(&m)
            || !(1..=month_days(y, m)).contains(&d)
            || h > 23
            || mi > 59
            || s > 59
        {
            return None;
        }
        let local = days_from_civil(y, m, d) * DAY + h * 3600 + mi * 60 + s;
        Some(format_stamp(local - zone(tzid?)?.of_local(local)) + "Z")
    };
    utc().unwrap_or_else(|| text.to_string())
}

// ---- VTIMEZONE

/// "+0100", "-0330", "+053028": an offset as iCalendar writes it.
fn utc_offset(seconds: i64) -> String {
    let sign = if seconds < 0 { '-' } else { '+' };
    let s = seconds.abs();
    let mut text = format!("{sign}{:02}{:02}", s / 3600, s / 60 % 60);
    if s % 60 != 0 {
        text.push_str(&format!("{:02}", s % 60));
    }
    text
}

fn observance(kind: &str, from: i64, to: i64, rest: Vec<String>) -> Component {
    let mut lines = vec![
        format!("TZOFFSETFROM:{}", utc_offset(from)),
        format!("TZOFFSETTO:{}", utc_offset(to)),
    ];
    lines.extend(rest);
    Component::new(kind, lines, Vec::new())
}

const DAYS: [&str; 7] = ["SU", "MO", "TU", "WE", "TH", "FR", "SA"];

/// A VTIMEZONE for a zone of the database: its present rule, as other
/// calendar programs write them; or, for a rule a yearly RRULE cannot say,
/// each change from 1970 to 2050.
pub fn vtimezone(tzid: &str) -> Option<Component> {
    let zone = Zone::load(tzid)?;
    Some(Component::new(
        "VTIMEZONE",
        vec![format!("TZID:{tzid}")],
        zone.rules
            .as_ref()
            .and_then(yearly)
            .unwrap_or_else(|| listed(&zone)),
    ))
}

fn yearly(rules: &Rules) -> Option<Vec<Component>> {
    let standard = rules.offset;
    let Some(summer) = &rules.summer else {
        let rest = vec![
            format!("TZNAME:{}", rules.name),
            "DTSTART:19700101T000000".to_string(),
        ];
        return Some(vec![observance("STANDARD", standard, standard, rest)]);
    };
    let change = |kind: &str, from: i64, to: i64, name: &str, rule: &Rule| {
        (0..DAY).contains(&rule.at).then(|| {
            let week = if rule.week == 5 { -1 } else { rule.week };
            let rest = vec![
                format!("TZNAME:{name}"),
                format!("DTSTART:{}", format_stamp(rule.local(1970))),
                format!(
                    "RRULE:FREQ=YEARLY;BYMONTH={};BYDAY={week}{}",
                    rule.month, DAYS[rule.weekday as usize]
                ),
            ];
            observance(kind, from, to, rest)
        })
    };
    Some(vec![
        change(
            "DAYLIGHT",
            standard,
            summer.offset,
            &summer.name,
            &summer.start,
        )?,
        change(
            "STANDARD",
            summer.offset,
            standard,
            &rules.name,
            &summer.end,
        )?,
    ])
}

/// Each change, those from and to the same clock together.
fn listed(zone: &Zone) -> Vec<Component> {
    let end = days_from_civil(2050, 1, 1) * DAY;
    let last = zone.changes.last().map_or(0, |(at, _)| *at).max(0);
    let mut changes: Vec<i64> = zone.changes.iter().map(|(at, _)| *at).collect();
    for year in 1970..2050 {
        if let Some((start, end)) = zone.rules.as_ref().and_then(|r| r.changes(year)) {
            changes.extend([start, end].iter().filter(|at| **at > last));
        }
    }
    changes.retain(|at| (1..end).contains(at));
    changes.sort_unstable();

    let (first, summer) = zone.at(0);
    let mut kinds = vec![((first, first, summer), vec![format_stamp(0)])];
    let mut from = first;
    for at in changes {
        let (to, summer) = zone.at(at);
        if to == from {
            continue;
        }
        let local = format_stamp(at + from);
        match kinds
            .iter_mut()
            .find(|(kind, _)| *kind == (from, to, summer))
        {
            Some((_, times)) => times.push(local),
            None => kinds.push(((from, to, summer), vec![local])),
        }
        from = to;
    }
    kinds
        .into_iter()
        .map(|((from, to, summer), times)| {
            let mut rest = vec![format!("DTSTART:{}", times[0])];
            rest.extend(times[1..].iter().map(|at| format!("RDATE:{at}")));
            observance(if summer { "DAYLIGHT" } else { "STANDARD" }, from, to, rest)
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn days_and_back() {
        for (y, m, d) in [
            (1970, 1, 1),
            (2000, 2, 29),
            (2026, 11, 20),
            (1900, 3, 1),
            (2100, 12, 31),
        ] {
            assert_eq!(civil_from_days(days_from_civil(y, m, d)), (y, m, d));
        }
        assert_eq!(days_from_civil(1970, 1, 1), 0);
        assert_eq!(weekday(0), 4); // a Thursday
        assert_eq!(format_stamp(1795123987), "20261119T213307");
    }

    #[test]
    fn rome_in_and_out_of_summer_time() {
        let Some(rome) = zone("Europe/Rome") else {
            return nova_sd::testing::needs("tzdata, the zone database");
        };
        for (local, tzid, utc) in [
            ("20260115T100000", "Europe/Rome", "20260115T090000Z"),
            ("20260715T100000", "Europe/Rome", "20260715T080000Z"),
            // In the gap of 29 March: the offset before it.
            ("20260329T023000", "Europe/Rome", "20260329T013000Z"),
            // In the fold of 25 October: the first of the two, summer time.
            ("20261025T023000", "Europe/Rome", "20261025T003000Z"),
            // Either side of them.
            ("20260329T015900", "Europe/Rome", "20260329T005900Z"),
            ("20260329T030000", "Europe/Rome", "20260329T010000Z"),
            ("20261025T015900", "Europe/Rome", "20261024T235900Z"),
            ("20261025T030000", "Europe/Rome", "20261025T020000Z"),
            // Long ago, from the file's list, and far ahead, from its rule.
            ("19800715T100000", "Europe/Rome", "19800715T080000Z"),
            ("20990715T100000", "Europe/Rome", "20990715T080000Z"),
            // Summer time over the new year, and one of half an hour.
            ("20260115T100000", "Australia/Sydney", "20260114T230000Z"),
            ("20260115T100000", "Australia/Lord_Howe", "20260114T230000Z"),
            ("20260715T100000", "Australia/Lord_Howe", "20260714T233000Z"),
            (
                "20260715T100000",
                "/mozilla.org/x/Europe/Rome",
                "20260715T080000Z",
            ),
            // What is no local time of a known zone stays as it is.
            ("20260715T100000Z", "Europe/Rome", "20260715T100000Z"),
            ("20260715", "Europe/Rome", "20260715"),
            ("20260231T100000", "Europe/Rome", "20260231T100000"),
            ("20260715T100000", "Nowhere/Here", "20260715T100000"),
            ("20260715T100000", "../etc/passwd", "20260715T100000"),
        ] {
            assert_eq!(instant(local, Some(tzid)), utc, "{local} in {tzid}");
        }
        assert_eq!(instant("20260715T100000", None), "20260715T100000");
        assert_eq!(rome.at(days_from_civil(2026, 7, 1) * DAY), (7200, true));
        assert_eq!(rome.at(days_from_civil(2090, 1, 1) * DAY), (3600, false));
    }

    #[test]
    fn a_rule_as_rrules() {
        if zone("Europe/Rome").is_none() {
            return nova_sd::testing::needs("tzdata, the zone database");
        }
        let text = |tzid: &str| crate::ical::serialize(&[vtimezone(tzid).unwrap()]);
        assert_eq!(
            text("Europe/Rome"),
            "BEGIN:VTIMEZONE\r\nTZID:Europe/Rome\r\nBEGIN:DAYLIGHT\r\nTZOFFSETFROM:+0100\r\nTZOFFSETTO:+0200\r\nTZNAME:CEST\r\n\
             DTSTART:19700329T020000\r\nRRULE:FREQ=YEARLY;BYMONTH=3;BYDAY=-1SU\r\nEND:DAYLIGHT\r\nBEGIN:STANDARD\r\n\
             TZOFFSETFROM:+0200\r\nTZOFFSETTO:+0100\r\nTZNAME:CET\r\nDTSTART:19701025T030000\r\n\
             RRULE:FREQ=YEARLY;BYMONTH=10;BYDAY=-1SU\r\nEND:STANDARD\r\nEND:VTIMEZONE\r\n"
        );
        assert!(text("Asia/Tokyo").contains("BEGIN:STANDARD\r\nTZOFFSETFROM:+0900\r\nTZOFFSETTO:+0900\r\nTZNAME:JST\r\nDTSTART:19700101T000000\r\n"));
        // A change on the day before the one its rule names: each is listed.
        let nuuk = text("America/Nuuk");
        assert!(
            !nuuk.contains("RRULE") && nuuk.contains("RDATE:20270327T230000"),
            "{nuuk}"
        );
        assert!(vtimezone("Nowhere/Here").is_none());
        assert!(vtimezone("../etc/passwd").is_none());
    }

    #[test]
    fn rules() {
        let rome = Rules::parse("CET-1CEST,M3.5.0,M10.5.0/3").unwrap();
        let summer = rome.summer.unwrap();
        assert_eq!((rome.offset, summer.offset), (3600, 7200));
        assert_eq!((summer.start.at, summer.end.at), (7200, 3 * 3600));
        let tehran = Rules::parse("<+0330>-3:30").unwrap();
        assert_eq!((tehran.offset, tehran.name.as_str()), (12600, "+0330"));
        assert!(Rules::parse("<-02>2<-01>,M3.5.0/-1,M10.5.0/0").is_some());
        assert!(Rules::parse("EST5EDT").is_none());
        assert_eq!(utc_offset(-12600), "-0330");
        assert_eq!(utc_offset(19800 + 28), "+053028");
    }
}
