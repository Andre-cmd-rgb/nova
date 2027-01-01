//! One calendar synced: what the server changed, merged into the file; what
//! this computer changed, sent. Three versions of each item are compared:
//! the server's, the file's, and the one both had at the last sync, its base.

use std::collections::{BTreeMap, BTreeSet};
use std::io;
use std::path::PathBuf;

use crate::dav::{check, href_key, multistatus, propfind, NS};
use crate::digest::{hex, sha256, unique};
use crate::http::{Http, Response};
use crate::ical::{
    self, calendar_of, canon, groups, is_item, parse, parse_group, prop_name, same_group,
    serialize, set_line, split_line, timezones, value, zone_ids, Component, Group, STAMPS,
};
use crate::json::{string, Fields, Json};
use crate::store::{load_state, read_file, save_state, swap_in, Entry, State};
use crate::xml::escape;
use crate::zone::{self, vtimezone};
use crate::{settings, url, Kind, SyncError};

/// The items of a calendar, by their UID.
type Groups = BTreeMap<String, Group>;

/// Why an item was not written: it changed on the server meanwhile.
enum Failure {
    Changed,
    Sync(SyncError),
}

impl From<SyncError> for Failure {
    fn from(e: SyncError) -> Failure {
        Failure::Sync(e)
    }
}

/// What the server changed: the address of each item to fetch, by its key,
/// and the keys of those gone.
type Changes = (BTreeMap<String, String>, BTreeSet<String>);

/// An item fetched.
struct Fetched {
    href: String,
    etag: String,
    text: String,
}

/// The line of a calendar's file that names the sync's write it was last
/// edited from: the shell keeps it, and it tells a file written from before
/// the sync's last write, which that write's changes are not in, from one
/// they were taken out of.
const MARK: &str = "X-NOVA-SYNC";

/// A calendar of more items than this losing more than half of them in one
/// sync is taken to be a broken file, not deletions.
const FEW: usize = 5;

// ---- merging

/// What tells one time of an item from another: its RECURRENCE-ID in UTC,
/// whatever zone each side wrote it in.
fn recurrence_key(c: &Component) -> String {
    let at = ical::get(c, "RECURRENCE-ID").map(|p| zone::instant(p.value, p.param("TZID")));
    format!("{}|{}", c.name, at.unwrap_or_default())
}

/// Whether <line> is the times left out of a series, or added to it.
fn is_times(line: &str) -> bool {
    ["EXDATE", "RDATE"].contains(&prop_name(line).as_str())
}

/// A component's lines to merge, without its stamps: each time left out of a
/// series, or added to it, on a line of its own.
fn lines_of(c: &Component) -> Vec<String> {
    let mut out = Vec::with_capacity(c.lines.len());
    for line in &c.lines {
        match split_line(line) {
            Some(p) if is_times(line) => {
                let name = &line[..line.len() - p.value.len()];
                out.extend(p.value.split(',').map(|time| format!("{name}{time}")));
            }
            _ if STAMPS.contains(&prop_name(line).as_str()) => {}
            _ => out.push(line.clone()),
        }
    }
    out
}

/// What a line is merged as: two of one name cannot be changed apart, as the
/// start and the end, or an event could end before it starts. Each time left
/// out or added is a name of its own, in whatever zone each side wrote it.
fn merge_name(line: &str) -> String {
    match split_line(line) {
        Some(p) if is_times(line) => {
            format!("{} {}", p.name, zone::instant(p.value, p.param("TZID")))
        }
        _ => match prop_name(line).as_str() {
            "DTSTART" | "DTEND" | "DUE" | "DURATION" => "WHEN".to_string(),
            name => name.to_string(),
        },
    }
}

/// Both sides changed the same thing differently.
struct Conflict;

/// Three versions of a list (the base, this computer's, the server's), merged
/// name by name: what only one side changed is as that side has it.
fn merge_lists<T: Clone>(
    [base, local, remote]: [&[T]; 3],
    name: impl Fn(&T) -> String,
    text: impl Fn(&T) -> String,
) -> Result<Vec<T>, Conflict> {
    let by_name = |list: &[T]| {
        let mut out: BTreeMap<String, Vec<T>> = BTreeMap::new();
        for item in list {
            out.entry(name(item)).or_default().push(item.clone());
        }
        out
    };
    let same = |a: &[T], b: &[T]| {
        let [mut a, mut b] = [a, b].map(|list| list.iter().map(&text).collect::<Vec<_>>());
        a.sort();
        b.sort();
        a == b
    };
    let mut versions = [base, local, remote].map(by_name);
    let mut out = Vec::new();
    for name in remote.iter().chain(local).map(&name) {
        // Nothing is left of a name met before.
        let [b, l, r] = versions
            .each_mut()
            .map(|version| version.remove(&name).unwrap_or_default());
        if same(&l, &r) || same(&l, &b) {
            out.extend(r);
        } else if same(&r, &b) {
            out.extend(l);
        } else {
            return Err(Conflict);
        }
    }
    Ok(out)
}

/// One component (an event, or one time of it) merged; none where it is gone.
fn merge_component(versions: [Option<&Component>; 3]) -> Result<Option<Component>, Conflict> {
    let [b, l, r] = versions.map(|c| c.map(canon));
    if l == r || l == b {
        return Ok(versions[2].cloned());
    }
    if r == b {
        return Ok(versions[1].cloned());
    }
    let [Some(base), Some(local), Some(remote)] = versions else {
        return Err(Conflict);
    };
    let lines = [base, local, remote].map(lines_of);
    let mut lines = merge_lists(
        [&lines[0], &lines[1], &lines[2]],
        |l| merge_name(l),
        |l| match is_times(l) {
            true => merge_name(l),
            false => l.clone(),
        },
    )?;
    let children = merge_lists(
        [&base.children, &local.children, &remote.children],
        |c| c.name.clone(),
        canon,
    )?;
    let now = zone::format_stamp(crate::now() as i64) + "Z";
    lines.insert(0, format!("DTSTAMP:{now}"));
    lines.push(format!("LAST-MODIFIED:{now}"));
    let sequence = |c| value(c, "SEQUENCE").trim().parse::<u32>().unwrap_or(0);
    let newest = sequence(local).max(sequence(remote));
    if newest > 0 {
        lines.push(format!("SEQUENCE:{newest}"));
    }
    Ok(Some(Component::new(&remote.name, lines, children)))
}

/// An item changed here and on the server, merged.
fn merge_item(
    base: &[Component],
    local: &[Component],
    remote: &[Component],
) -> Result<Group, Conflict> {
    let mut keys: Vec<String> = Vec::new();
    for key in remote.iter().chain(local).map(recurrence_key) {
        if !keys.contains(&key) {
            keys.push(key);
        }
    }
    let mut out = Vec::new();
    for key in keys {
        let of = |group| <[Component]>::iter(group).find(|c| recurrence_key(c) == key);
        out.extend(merge_component([of(base), of(local), of(remote)])?);
    }
    Ok(out)
}

/// This computer's version of an item, to be kept beside the server's: the
/// same, under a UID of its own.
fn copy_of(group: &[Component]) -> (String, Group) {
    let uid = unique() + "@nova";
    let mut copy = group.to_vec();
    for c in &mut copy {
        set_line(c, "UID", &uid);
    }
    (uid, copy)
}

fn unreadable() -> SyncError {
    SyncError::error("An item on the server could not be read.")
}

/// Whether an answer may be a sign-in page's, in place of the server's own.
fn is_page(resp: &Response) -> bool {
    let kind = resp.header("content-type").to_ascii_lowercase();
    resp.status == 200 && kind.starts_with("text/html")
}

/// The name an item is given on the server.
fn resource_name(uid: &str) -> String {
    let plain = uid.len() <= 120
        && uid
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b"._@-".contains(&b));
    if plain {
        format!("{uid}.ics")
    } else {
        hex(&sha256(uid.as_bytes())) + ".ics"
    }
}

// ---- a calendar

pub struct CalendarSync<'a> {
    http: Option<&'a mut Http>,
    cal: Json,
    path: PathBuf,
    state: State,
    /// The time zones the items met so far define.
    zones: BTreeMap<String, Component>,
    /// The changes made here the server has not had.
    pub pending: usize,
    error: Option<SyncError>,
}

impl<'a> CalendarSync<'a> {
    pub fn new(http: Option<&'a mut Http>, cal: &Json) -> CalendarSync<'a> {
        CalendarSync {
            http,
            cal: cal.clone(),
            path: settings().data.join(cal.text("file")),
            state: load_state(cal.text("id")),
            zones: BTreeMap::new(),
            pending: 0,
            error: None,
        }
    }

    fn http(&mut self) -> &mut Http {
        self.http
            .as_deref_mut()
            .expect("a sync that talks to the server has its connection")
    }

    fn href(&self) -> String {
        self.cal.text("href").to_string()
    }

    fn file_error(&self) -> SyncError {
        SyncError::error(format!(
            "The file of {} could not be read or written.",
            self.cal.text("name")
        ))
    }

    fn refused(&self) -> SyncError {
        let name = self.cal.text("name");
        SyncError::error(format!("The server refused a change to {name}."))
    }

    /// One change that could not be sent: it stays as it is here, and is
    /// tried again at the next sync.
    fn not_sent(&mut self, e: SyncError) {
        self.pending += 1;
        if e.kind != Kind::Offline {
            self.error = Some(e);
        }
    }

    pub fn run(&mut self) -> Result<(), SyncError> {
        let before = self.state.fields.clone();
        let (changed, mut deleted) = self.remote_changes()?;
        let (mut fetched, gone) = self.fetch(&changed)?;
        if changed
            .keys()
            .any(|k| !fetched.contains_key(k) && !gone.contains(k))
        {
            // An item the server left out of its answer stays as it is here,
            // and is asked for again at the next sync.
            self.state.fields = before;
        }
        deleted.extend(gone);
        let failed = |_: io::Error| self.file_error();
        let mut text = read_file(&self.path).map_err(failed)?;
        // Once more for each time the shell writes the file meanwhile; what
        // is not in it after that is put in by the next sync (catch_up).
        for _ in 0..6 {
            let merged = self.merge(text.as_deref(), &fetched, &deleted)?;
            fetched.clear();
            deleted.clear();
            // The state first, which says what the file is about to have: a
            // file left as it was is then one from before this write
            // (catch_up).
            save_state(self.cal.text("id"), &self.state).map_err(|_| self.file_error())?;
            if text.as_deref() == Some(merged.as_str()) {
                break;
            }
            let swapped = swap_in(&self.path, &merged, text.as_deref());
            match swapped.map_err(|_| self.file_error())? {
                Some(newer) => text = Some(newer),
                None => break,
            }
        }
        self.error.take().map_or(Ok(()), Err)
    }

    /// The changes made here that the server has not had.
    pub fn count_pending(&self) -> Result<usize, SyncError> {
        let text = read_file(&self.path).map_err(|_| self.file_error())?;
        let mut root = parse(&text.unwrap_or_default())?;
        Ok(self.unsent(&groups(calendar_of(&mut root))))
    }

    /// How many of <items> are not as the server has them, and how many it
    /// has that are not among them.
    fn unsent(&self, items: &Groups) -> usize {
        let known: BTreeMap<&str, &Entry> = self
            .state
            .items
            .values()
            .map(|e| (e.uid.as_str(), e))
            .collect();
        let sent = |uid: &str, g: &Group| {
            known
                .get(uid)
                .is_some_and(|e| same_group(g, &parse_group(&e.base)))
        };
        items.iter().filter(|(uid, g)| !sent(uid, g)).count()
            + known
                .keys()
                .filter(|uid| !items.contains_key(**uid))
                .count()
    }

    // ---- what the server changed

    fn is_news(&self, key: &str, etag: &str) -> bool {
        etag.is_empty() || self.state.items.get(key).is_none_or(|e| e.etag != etag)
    }

    /// Asked for by the sync token of the last sync where the server has
    /// them (RFC 6578), else by listing every item's ETag, which an
    /// unchanged ctag spares.
    fn remote_changes(&mut self) -> Result<Changes, SyncError> {
        if self.state.fields.is("token") {
            if let Some(found) = self.changes_since_token()? {
                return Ok(found);
            }
            self.state.fields.remove("token");
        }
        let href = self.href();
        let found = propfind(self.http(), &href, "<d:sync-token/><cs:getctag/>", "0")?;
        let (token, ctag) = found.first().map_or(("", ""), |f| {
            (f.props.text("sync-token"), f.props.text("getctag"))
        });
        let unchanged = !ctag.is_empty() && self.state.fields.text("ctag") == ctag;
        if token.is_empty() && unchanged && !self.state.items.is_empty() {
            return Ok(Changes::default());
        }
        let mut changed = BTreeMap::new();
        let mut gone: BTreeSet<String> = self.state.items.keys().cloned().collect();
        let listed = propfind(self.http(), &href, "<d:getetag/><d:resourcetype/>", "1")?;
        if listed.is_empty() {
            // Not even the calendar itself: it says nothing of its items.
            return Err(SyncError::error("The server's answer could not be read."));
        }
        for f in listed {
            let folder = f.props.find("resourcetype");
            if folder.is_some_and(|t| !t.children.is_empty()) {
                continue;
            }
            let key = href_key(&f.href);
            gone.remove(&key);
            if self.is_news(&key, f.props.text("getetag")) {
                changed.insert(key, f.href);
            }
        }
        self.state.fields.set("token", string(token));
        self.state.fields.set("ctag", string(ctag));
        Ok((changed, gone))
    }

    /// None where the server no longer takes the token, or fails at this.
    fn changes_since_token(&mut self) -> Result<Option<Changes>, SyncError> {
        let href = self.href();
        let mut token = self.state.fields.text("token").to_string();
        let (mut changed, mut gone) = Changes::default();
        let own = href_key(&href);
        // A server with much to say says it in parts.
        for _ in 0..50 {
            let body = format!(
                "<d:sync-collection {NS}><d:sync-token>{}</d:sync-token><d:sync-level>1</d:sync-level><d:prop><d:getetag/></d:prop></d:sync-collection>",
                escape(&token)
            );
            let resp = self.http().xml("REPORT", &href, &body, "1")?;
            if resp.status != 207 && resp.status != 401 {
                return Ok(None);
            }
            check(&resp)?;
            let (found, root) = multistatus(&resp)?;
            let mut more = false;
            for f in found {
                let key = href_key(&f.href);
                if key.trim_end_matches('/') == own.trim_end_matches('/') {
                    more = more || f.status.contains(" 507");
                } else if f.status.contains(" 404") {
                    changed.remove(&key);
                    gone.insert(key);
                } else {
                    gone.remove(&key);
                    if self.is_news(&key, f.props.text("getetag")) {
                        changed.insert(key, f.href);
                    }
                }
            }
            if !root.text("sync-token").is_empty() {
                token = root.text("sync-token").to_string();
            }
            if !more {
                break;
            }
        }
        self.state.fields.set("token", string(token));
        Ok(Some((changed, gone)))
    }

    /// The items <changed> names, and the keys the server says are gone.
    fn fetch(
        &mut self,
        changed: &BTreeMap<String, String>,
    ) -> Result<(BTreeMap<String, Fetched>, BTreeSet<String>), SyncError> {
        let (mut out, mut gone) = (BTreeMap::new(), BTreeSet::new());
        let hrefs: Vec<&String> = changed.values().collect();
        for some in hrefs.chunks(100) {
            let refs: String = some
                .iter()
                .filter_map(|href| url::parse(href))
                .map(|at| format!("<d:href>{}</d:href>", escape(&at.path)))
                .collect();
            let body = format!("<c:calendar-multiget {NS}><d:prop><d:getetag/><c:calendar-data/></d:prop>{refs}</c:calendar-multiget>");
            let href = self.href();
            let resp = self.http().xml("REPORT", &href, &body, "1")?;
            check(&resp)?;
            for f in multistatus(&resp)?.0 {
                let text = f.props.text("calendar-data").to_string();
                if !text.is_empty() {
                    let etag = f.props.text("getetag").to_string();
                    let (key, href) = (href_key(&f.href), f.href);
                    out.insert(key, Fetched { href, etag, text });
                } else if f.status.contains(" 404") {
                    gone.insert(href_key(&f.href));
                }
            }
        }
        Ok((out, gone))
    }

    // ---- one item on the server

    /// An item's ETag and text; none when it is not there.
    fn get(&mut self, href: &str) -> Result<Option<(String, String)>, SyncError> {
        let resp = self.http().request("GET", href, None, &[])?;
        if resp.status == 404 {
            return Ok(None);
        }
        check(&resp)?;
        Ok(Some((resp.header("etag").to_string(), resp.text())))
    }

    /// Writes an item on the <condition> that what it replaces is what was
    /// seen of it: its new ETag, and what the server kept of it.
    fn put(
        &mut self,
        href: &str,
        uid: &str,
        group: &[Component],
        condition: Option<(&str, &str)>,
    ) -> Result<(String, Group), Failure> {
        let mut cal = ical::new_calendar();
        cal.children = self.zones_of(group);
        cal.children.extend_from_slice(group);
        let mut headers = vec![("Content-Type", "text/calendar; charset=utf-8")];
        headers.extend(condition);
        let resp = self
            .http()
            .request("PUT", href, Some(&serialize(&[cal])), &headers)?;
        match resp.status {
            412 => return Err(Failure::Changed),
            401 | 403 => return Err(self.refused().into()),
            _ => check(&resp)?,
        }
        let new = resp.header("etag");
        if !new.is_empty() && !new.starts_with("W/") && !is_page(&resp) {
            return Ok((new.to_string(), group.to_vec()));
        }
        // It may keep the item in words of its own (RFC 4791, 5.3.4), or be
        // no calendar at all: an item recorded as sent that is not there
        // would be taken for one deleted there.
        let (etag, text) = self.get(href)?.unwrap_or_default();
        match self.read_item(&text) {
            Some((kept, group)) if kept == uid => Ok((etag, group)),
            _ => Err(unreadable().into()),
        }
    }

    fn delete(&mut self, href: &str, etag: &str) -> Result<(), Failure> {
        let condition = [("If-Match", etag)];
        let headers = &condition[usize::from(etag.is_empty())..];
        let resp = self.http().request("DELETE", href, None, headers)?;
        match resp.status {
            412 => Err(Failure::Changed),
            404 => Ok(()),
            401 | 403 => Err(self.refused().into()),
            _ => {
                check(&resp)?;
                if is_page(&resp) && self.get(href)?.is_some() {
                    return Err(unreadable().into());
                }
                Ok(())
            }
        }
    }

    // ---- time zones

    /// The item in a resource's text, its UID and its components; none for
    /// one that cannot be read. The zones it defines are kept.
    fn read_item(&mut self, text: &str) -> Option<(String, Group)> {
        let mut root = parse(text).ok()?;
        let cal = calendar_of(&mut root);
        self.learn_zones(cal);
        groups(cal).pop_first()
    }

    fn learn_zones(&mut self, cal: &Component) {
        for (id, zone) in timezones(cal) {
            self.zones.entry(id).or_insert(zone);
        }
    }

    /// The VTIMEZONEs <items> name.
    fn zones_of(&mut self, items: &[Component]) -> Vec<Component> {
        let mut out = Vec::new();
        for id in zone_ids(items) {
            if !self.zones.contains_key(&id) {
                if let Some(zone) = vtimezone(&id) {
                    self.zones.insert(id.clone(), zone);
                }
            }
            out.extend(self.zones.get(&id).cloned());
        }
        out
    }

    // ---- the file

    /// The file's <text> (none: no file) with what the server changed in it,
    /// and what changed in it sent to the server.
    fn merge(
        &mut self,
        text: Option<&str>,
        fetched: &BTreeMap<String, Fetched>,
        deleted: &BTreeSet<String>,
    ) -> Result<String, SyncError> {
        let mut root = parse(text.unwrap_or(""))?;
        let damaged = !root.children.iter().any(|c| c.name == "VCALENDAR");
        let cal = calendar_of(&mut root);
        for c in cal.children.iter_mut() {
            if is_item(c) && ical::uid(c).is_empty() {
                set_line(c, "UID", &(unique() + "@nova"));
            }
        }
        self.learn_zones(cal);
        let file = groups(cal);
        let mark = value(cal, MARK).to_string();
        let stale = mark != self.state.fields.text("mark");
        let unknown = stale && mark != self.state.fields.text("before");
        let mut local = file.clone();
        if stale {
            self.catch_up(&mut local);
        }
        let mut result = local.clone();
        let writable = !self.cal.is("readOnly");
        if !writable {
            self.keep_here(&local)?;
        }

        for (key, item) in fetched {
            self.take(key, item, writable, &local, &mut result);
        }
        for key in deleted {
            let Some(entry) = self.state.items.remove(key) else {
                continue;
            };
            let mine = result.get(&entry.uid);
            // Changed here, it stays, and is sent again as a new item.
            if !writable || mine.is_some_and(|g| same_group(g, &parse_group(&entry.base))) {
                result.remove(&entry.uid);
            }
        }

        // A file gone, emptied, with most of its items gone at once, or that
        // comes from none of the sync's last writes is more likely broken
        // than edited: nothing is sent, and what it lost comes back as the
        // server has it.
        let known = self.state.items.values();
        let lost: Vec<&Entry> = known.filter(|e| !result.contains_key(&e.uid)).collect();
        let all = self.state.items.len();
        let most = all > FEW && 2 * lost.len() > all;
        if writable && !lost.is_empty() && (damaged || unknown || most) {
            for e in lost {
                result.insert(e.uid.clone(), parse_group(&e.base));
            }
            self.pending = self.unsent(&result);
            self.error = Some(SyncError::error(format!(
                "What was missing from {} on this computer was not deleted on the server, and is back.",
                self.cal.text("name")
            )));
        } else {
            self.send_all(writable, &mut result)?;
        }

        let mut written = BTreeMap::new();
        for uid in file.keys().chain(result.keys()) {
            let of = |side: &Groups| side.get(uid).cloned().unwrap_or_default();
            let (had, wrote) = (of(&file), of(&result));
            if !same_group(&had, &wrote) {
                written.insert(uid.clone(), [serialize(&had), serialize(&wrote)]);
            }
        }
        if stale || !written.is_empty() {
            let new = unique();
            set_line(cal, MARK, &new);
            self.state.fields.set("before", string(mark));
            self.state.fields.set("mark", string(new));
            self.state.written = written;
        }
        Ok(self.write(cal, result))
    }

    /// What was changed here in a calendar that has become read-only since, in
    /// <local>, put in this computer's own before the server's takes its
    /// place.
    fn keep_here(&mut self, local: &Groups) -> Result<(), SyncError> {
        let known = self.state.items.values();
        let bases: Groups = known
            .map(|e| (e.uid.clone(), parse_group(&e.base)))
            .collect();
        let as_sent = |(uid, mine): &(&String, &Group)| {
            bases.get(*uid).is_some_and(|base| same_group(mine, base))
        };
        let mine: Vec<(&String, &Group)> = local.iter().filter(|item| !as_sent(item)).collect();
        // With nothing known, it is the state that is gone.
        if bases.is_empty() || mine.is_empty() {
            return Ok(());
        }
        let failed = || SyncError::error("This computer's calendar could not be read or written.");
        let path = settings().data.join("calendar.ics");
        for _ in 0..6 {
            let text = read_file(&path).map_err(|_| failed())?;
            let had = text.as_deref().unwrap_or("");
            let mut root = parse(had)?;
            if !had.trim().is_empty() && !root.children.iter().any(|c| c.name == "VCALENDAR") {
                return Err(failed());
            }
            let cal = calendar_of(&mut root);
            self.learn_zones(cal);
            let mut items = groups(cal);
            for (uid, group) in &mine {
                match items.get(*uid) {
                    Some(there) if same_group(there, group) => {}
                    Some(_) => items.extend([copy_of(group)]),
                    None => items.extend([((*uid).clone(), (*group).clone())]),
                }
            }
            let new = self.write(cal, items);
            let swapped = swap_in(&path, &new, text.as_deref());
            if swapped.map_err(|_| failed())?.is_none() {
                self.error = Some(SyncError::error(format!(
                    "{} takes no changes any more. Those not sent are in this computer's calendar.",
                    self.cal.text("name")
                )));
                return Ok(());
            }
        }
        Err(failed())
    }

    /// <local>, a file written from before the sync's last write, with that
    /// write's changes in it, and what was edited meanwhile kept.
    fn catch_up(&self, local: &mut Groups) {
        for (uid, versions) in &self.state.written {
            let mine = local.remove(uid).unwrap_or_default();
            let [had, wrote] = versions.each_ref().map(|text| parse_group(text));
            let both = match merge_item(&had, &mine, &wrote) {
                Ok(both) => both,
                Err(Conflict) if wrote.is_empty() => mine,
                Err(Conflict) => {
                    if !mine.is_empty() {
                        local.extend([copy_of(&mine)]);
                    }
                    wrote
                }
            };
            if !both.is_empty() {
                local.insert(uid.clone(), both);
            }
        }
    }

    /// An item the server changed, merged into <result>.
    fn take(
        &mut self,
        key: &str,
        item: &Fetched,
        writable: bool,
        local: &Groups,
        result: &mut Groups,
    ) {
        let Some((uid, remote)) = self.read_item(&item.text) else {
            return;
        };
        let items = &mut self.state.items;
        let known = items.remove(key).or_else(|| {
            // The same item at another address: the old one is gone.
            let old = items.iter().find(|(_, e)| e.uid == uid)?.0.clone();
            items.remove(&old)
        });
        // Sent as a new item, it is no other one: what the server made of it
        // is a change to what was sent.
        let sent = self.state.sending.remove(&uid);
        let base = known.as_ref().map(|e| &e.base).or(sent.as_ref());
        let base = parse_group(base.map_or("", String::as_str));
        let entry = Entry {
            href: item.href.clone(),
            uid: uid.clone(),
            etag: item.etag.clone(),
            base: serialize(&remote),
        };
        self.state.items.insert(key.to_string(), entry);
        let mine = local.get(&uid);
        if mine.is_none() && (sent.is_some() || known.is_some() && same_group(&remote, &base)) {
            // Deleted here, and unchanged there but for its ETag.
            return;
        }
        let edited =
            mine.filter(|mine| writable && !same_group(mine, &base) && !same_group(mine, &remote));
        let Some(mine) = edited else {
            result.insert(uid, remote);
            return;
        };
        match merge_item(&base, mine, &remote) {
            Ok(both) => {
                result.insert(uid, both);
            }
            Err(Conflict) => {
                result.insert(uid, remote);
                let (uid, copy) = copy_of(mine);
                result.insert(uid, copy);
            }
        }
    }

    /// This computer's changes, sent; a read-only calendar's are undone.
    fn send_all(&mut self, writable: bool, result: &mut Groups) -> Result<(), SyncError> {
        self.pending = 0;
        let keys: BTreeMap<String, String> = self
            .state
            .items
            .iter()
            .map(|(k, e)| (e.uid.clone(), k.clone()))
            .collect();
        if writable {
            let new = result.iter().filter(|(uid, _)| !keys.contains_key(*uid));
            self.announce(new.map(|(uid, g)| (uid.clone(), serialize(g))).collect())?;
        }
        for (uid, group) in result.clone() {
            let key = keys.get(&uid);
            if let Some(entry) = key.and_then(|k| self.state.items.get(k)) {
                let base = parse_group(&entry.base);
                if same_group(&group, &base) {
                    continue;
                }
                if !writable {
                    result.insert(uid, base);
                    continue;
                }
            } else if !writable {
                result.remove(&uid);
                continue;
            }
            self.send(&uid, group, key.cloned(), result);
        }
        for (uid, key) in keys {
            if result.contains_key(&uid) {
                continue;
            }
            let Some(entry) = self.state.items.get(&key).cloned() else {
                continue;
            };
            if !writable {
                result.insert(uid, parse_group(&entry.base));
                continue;
            }
            self.send_deletion(&uid, &key, entry, result);
        }
        Ok(())
    }

    /// An item deleted here, deleted there, unless it changed there
    /// meanwhile: the change wins.
    fn send_deletion(&mut self, uid: &str, key: &str, mut entry: Entry, result: &mut Groups) {
        loop {
            match self.delete(&entry.href, &entry.etag) {
                Ok(()) => break,
                Err(Failure::Changed) => {}
                Err(Failure::Sync(e)) => return self.not_sent(e),
            }
            let (etag, text) = match self.get(&entry.href) {
                Ok(Some(found)) => found,
                Ok(None) => break,
                Err(e) => return self.not_sent(e),
            };
            if etag == entry.etag && !etag.is_empty() {
                // It did not change: the server will not take its own ETag
                // as a condition, as with a weak one.
                entry.etag.clear();
                continue;
            }
            let Some((_, remote)) = self.read_item(&text) else {
                return self.not_sent(unreadable());
            };
            self.record(&entry.href, uid, etag, &remote);
            result.insert(uid.to_string(), remote);
            return;
        }
        self.state.items.remove(key);
    }

    /// The new items about to be sent, put in the state on the disk as the
    /// last sync left it: whatever becomes of this one, the next knows them
    /// when the server has them.
    fn announce(&mut self, new: BTreeMap<String, String>) -> Result<(), SyncError> {
        if !new.is_empty() {
            let mut state = load_state(self.cal.text("id"));
            state.sending.extend(new.clone());
            save_state(self.cal.text("id"), &state).map_err(|_| self.file_error())?;
        }
        self.state.sending = new;
        Ok(())
    }

    /// What the server has of an item now; the item's key.
    fn record(&mut self, href: &str, uid: &str, etag: String, group: &[Component]) -> String {
        self.state.sending.remove(uid);
        let key = href_key(href);
        let entry = Entry {
            href: href.to_string(),
            uid: uid.to_string(),
            etag,
            base: serialize(group),
        };
        self.state.items.insert(key.clone(), entry);
        key
    }

    /// An item new here (with no <key>) or changed, sent; where it changed on
    /// the server meanwhile, that is merged, and it is sent again.
    fn send(
        &mut self,
        uid: &str,
        mut group: Group,
        mut key: Option<String>,
        result: &mut Groups,
    ) {
        let mut href = url::join(&self.href(), &url::quote(&resource_name(uid), "@"));
        // Whether the server will not take its own ETag as a condition, as
        // with a weak one.
        let mut refused = false;
        for _ in 0..4 {
            let entry = key.as_ref().and_then(|k| self.state.items.get(k)).cloned();
            let entry = entry.unwrap_or_default();
            if key.is_some() {
                href = entry.href;
            } else {
                let sending = &mut self.state.sending;
                sending.insert(uid.to_string(), serialize(&group));
            }
            let condition = match entry.etag.as_str() {
                _ if key.is_none() => Some(("If-None-Match", "*")),
                "" => None,
                _ if refused => None,
                etag => Some(("If-Match", etag)),
            };
            match self.put(&href, uid, &group, condition) {
                Ok((etag, kept)) => {
                    self.record(&href, uid, etag, &kept);
                    result.insert(uid.to_string(), kept);
                    return;
                }
                Err(Failure::Sync(e)) => return self.not_sent(e),
                Err(Failure::Changed) => {}
            }
            let (etag, text) = match self.get(&href) {
                Ok(Some(found)) => found,
                Ok(None) => {
                    // Deleted there meanwhile: the change made here wins, as
                    // a new item.
                    if let Some(key) = key.take() {
                        self.state.items.remove(&key);
                    }
                    continue;
                }
                Err(e) => return self.not_sent(e),
            };
            let Some((theirs, remote)) = self.read_item(&text) else {
                return self.not_sent(unreadable());
            };
            if key.is_none() && theirs != uid {
                // Another item has the address: this one takes another.
                href = url::join(&self.href(), &(unique() + ".ics"));
                continue;
            }
            refused = key.is_some() && etag == entry.etag;
            key = Some(self.record(&href, uid, etag, &remote));
            match merge_item(&parse_group(&entry.base), &group, &remote) {
                Ok(both) => {
                    result.insert(uid.to_string(), both.clone());
                    if same_group(&both, &remote) {
                        return;
                    }
                    group = both;
                }
                Err(Conflict) => {
                    result.insert(uid.to_string(), remote);
                    let (uid, copy) = copy_of(&group);
                    result.insert(uid.clone(), copy.clone());
                    return self.send(&uid, copy, None, result);
                }
            }
        }
        self.pending += 1;
    }

    /// The file with <items> in it: its own lines, the zones they name, and
    /// the items in the order they were, the new ones last.
    fn write(&mut self, cal: &Component, mut items: Groups) -> String {
        let mut order: Vec<Component> = Vec::new();
        for uid in cal.children.iter().filter(|c| is_item(c)).map(ical::uid) {
            order.extend(items.remove(&uid).unwrap_or_default());
        }
        order.extend(items.into_values().flatten());
        let mut out = Component::new("VCALENDAR", cal.lines.clone(), self.zones_of(&order));
        let others = cal.children.iter();
        out.children.extend(
            others
                .filter(|c| !is_item(c) && c.name != "VTIMEZONE")
                .cloned(),
        );
        out.children.extend(order);
        serialize(&[out])
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn event(lines: &str) -> Group {
        parse_group(&format!("BEGIN:VEVENT\nUID:a\n{lines}\nEND:VEVENT\n"))
    }

    #[test]
    fn what_each_side_changed_is_merged_unless_it_is_the_same_thing() {
        let base = event("SUMMARY:Lunch\nLOCATION:Here\nSEQUENCE:1");
        let here = event("SUMMARY:Lunch\nLOCATION:There\nSEQUENCE:2");
        let phone = event("SUMMARY:Dinner\nLOCATION:Here\nSEQUENCE:5");
        let both = merge_item(&base, &here, &phone).ok().unwrap();
        let said = |name| value(&both[0], name);
        assert_eq!(said("SUMMARY"), "Dinner");
        assert_eq!((said("LOCATION"), said("SEQUENCE")), ("There", "5"));
        let other = event("SUMMARY:Supper\nLOCATION:Here");
        assert!(merge_item(&base, &other, &phone).is_err());
        // Deleted on one side and changed on the other is a conflict too.
        assert!(merge_item(&base, &[], &phone).is_err());
        assert!(merge_item(&base, &[], &base).is_ok_and(|g| g.is_empty()));
    }

    #[test]
    fn two_times_left_out_of_a_series_at_once_are_both_left_out() {
        let of = |left_out: &str| event(&format!("RRULE:FREQ=DAILY\n{left_out}"));
        let base = of("EXDATE:20261103T090000Z");
        let here = of("EXDATE:20261103T090000Z\nEXDATE;TZID=Europe/Rome:20261105T100000\nEXDATE:20261107T090000Z");
        let phone = of("EXDATE:20261103T090000Z,20261104T090000Z,20261105T090000Z");
        let both = merge_item(&base, &here, &phone).ok().expect("no conflict");
        let left_out = |day: &str| both[0].lines.iter().filter(|l| l.contains(day)).count();
        assert_eq!(
            ["20261103", "20261104", "20261105", "20261107"].map(left_out),
            [1, 1, 1, 1],
            "{:?}",
            both[0].lines
        );
        // One put back on one side stays so.
        let put_back = merge_item(&base, &of("SUMMARY:x"), &phone).ok().unwrap();
        assert!(!put_back[0].lines.iter().any(|l| l.contains("20261103")));
    }

    #[test]
    fn a_start_and_an_end_changed_apart_are_a_conflict_not_an_event_ending_first() {
        let of = |start, end| event(&format!("DTSTART:20261103T{start}Z\nDTEND:20261103T{end}Z"));
        let base = of("090000", "100000");
        let (later, shorter) = (of("113000", "123000"), of("090000", "093000"));
        assert!(merge_item(&base, &later, &shorter).is_err());
        let here = of("093000", "100000");
        assert!(merge_item(&base, &here, &of("090000", "091500")).is_err());
        let both = merge_item(&base, &later, &base).ok().unwrap();
        assert_eq!(value(&both[0], "DTEND"), "20261103T123000Z");
    }

    #[test]
    fn a_name_on_the_server() {
        assert_eq!(resource_name("a-1@nova"), "a-1@nova.ics");
        assert_eq!(resource_name("a/../b").len(), 68);
        assert_eq!(resource_name(&"x".repeat(200)).len(), 68);
    }
}
