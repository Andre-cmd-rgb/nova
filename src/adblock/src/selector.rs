//! Whether Chrome takes a list's hiding selector, read as Chrome's CSS
//! parser reads one.
//!
//! In a stylesheet, one selector Chrome cannot read drops the whole rule it
//! is in, with every other selector of that rule. So each selector a list
//! gives is read here first, part by part, and only what Chrome 121 (the
//! manifest's minimum_chrome_version) is known to take goes into a sheet:
//! type, id, class and attribute selectors, the combinators, the
//! pseudo-classes of Selectors Level 4 that Chrome has had since then
//! (`:has()` among them), and `::before`-like pseudo-elements at the end.
//! What else a list may write is left out, and counted: the extended syntax
//! of ad blockers that run a script in the page (`:has-text()`,
//! `:-abp-contains()`, `:xpath()`, `:style()`, a rule with a style of its
//! own, `+js()`), and anything Chrome would not parse (a namespace, a name
//! with no escape that starts with a digit, a pseudo-class it does not
//! know, a string left open).

/// Why a selector is left out.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub enum Reject {
    /// Extended syntax, which only a script in the page could apply.
    Procedural,
    /// Something Chrome's CSS parser would not take.
    Invalid,
}

/// Pseudo-classes of other ad blockers, which need a script in the page.
const PROCEDURAL: &[&str] = &[
    "-abp-contains",
    "-abp-has",
    "-abp-properties",
    "contains",
    "has-text",
    "if",
    "if-not",
    "matches-attr",
    "matches-css",
    "matches-css-after",
    "matches-css-before",
    "matches-media",
    "matches-path",
    "matches-prop",
    "min-text-length",
    "nth-ancestor",
    "others",
    "remove",
    "remove-attr",
    "remove-class",
    "style",
    "upward",
    "watch-attr",
    "xpath",
];

/// Pseudo-classes without arguments that Chrome 121 takes.
const PSEUDO_CLASSES: &[&str] = &[
    "active",
    "any-link",
    "autofill",
    "checked",
    "default",
    "defined",
    "disabled",
    "empty",
    "enabled",
    "first-child",
    "first-of-type",
    "focus",
    "focus-visible",
    "focus-within",
    "fullscreen",
    "hover",
    "in-range",
    "indeterminate",
    "invalid",
    "last-child",
    "last-of-type",
    "link",
    "modal",
    "only-child",
    "only-of-type",
    "optional",
    "out-of-range",
    "placeholder-shown",
    "popover-open",
    "read-only",
    "read-write",
    "required",
    "root",
    "scope",
    "target",
    "user-invalid",
    "user-valid",
    "valid",
    "visited",
];

/// Pseudo-elements a hiding rule may end with; the first four also with
/// one colon, as CSS 2 wrote them.
const PSEUDO_ELEMENTS: &[&str] = &[
    "before",
    "after",
    "first-line",
    "first-letter",
    "marker",
    "placeholder",
    "selection",
    "backdrop",
];

/// The selectors of a hiding rule (`a, b` is two), each trimmed as Chrome
/// takes it, or why it is left out. One that is left out never takes the
/// others with it.
pub fn split(text: &str) -> Vec<Result<String, Reject>> {
    let Some(parts) = top_level_parts(text) else {
        return vec![Err(reject_whole(text))];
    };
    parts
        .into_iter()
        .map(|part| {
            let part = part.trim_matches(is_space);
            check(part).map(|()| part.to_string())
        })
        .collect()
}

/// Whether one selector (no top-level comma) is one Chrome takes.
pub fn check(selector: &str) -> Result<(), Reject> {
    let mut p = Parser {
        chars: selector.chars().collect(),
        at: 0,
        procedural: false,
    };
    let ok = p.complex(Context::TOP, false).is_some() && p.at == p.chars.len();
    match (
        ok,
        p.procedural || reject_whole(selector) == Reject::Procedural,
    ) {
        (true, _) => Ok(()),
        (false, true) => Err(Reject::Procedural),
        (false, false) => Err(Reject::Invalid),
    }
}

/// Whether a selector Chrome takes (one, no top-level comma) would hide a
/// whole page, or any element at all: its subject, the compound after its
/// last combinator, is `html` or `body`, has `:root`, or names no type, id,
/// class or attribute of its own (`*`, `:not(.a)`, `*:has(+ .b)`). In the
/// generic sheet, one such selector from a list in error would blank every
/// page until the next update.
pub fn page_wide(selector: &str) -> bool {
    let chars: Vec<char> = selector.chars().collect();
    // Where the subject starts: after the last combinator outside brackets,
    // parentheses and strings.
    let mut start = 0;
    scan(&chars, |i, c, depth| {
        if depth == 0 && matches!(c, ' ' | '\t' | '\n' | '\r' | '\x0c' | '>' | '+' | '~') {
            start = i + 1;
        }
    });
    let subject = &chars[start..];
    // Its type, as Chrome reads it (`b\ody` and `\62 ody` are `body`).
    let mut element = String::new();
    let mut n = 0;
    while let Some(&c) = subject.get(n) {
        if c == '\\' {
            let (decoded, used) = escape(&subject[n..]);
            element.push(decoded);
            n += used;
        } else if c == '*' || c == '-' || c == '_' || c.is_alphanumeric() || !c.is_ascii() {
            element.push(c);
            n += 1;
        } else {
            break;
        }
    }
    let element = element.to_ascii_lowercase();
    if element == "html" || element == "body" {
        return true;
    }
    // Whether it names an id, a class or an attribute at its own level, or
    // has `:root`.
    let mut own = !element.is_empty() && element != "*";
    let mut root = false;
    let rest = &subject[n..];
    scan(rest, |i, c, depth| match c {
        '#' | '.' | '[' if depth == 0 => own = true,
        ':' if depth == 0 => {
            let name: String = rest[i + 1..]
                .iter()
                .take_while(|c| c.is_alphanumeric() || **c == '-')
                .collect();
            root |= name.eq_ignore_ascii_case("root");
        }
        _ => {}
    });
    root || !own
}

/// Each char of a selector outside strings and escapes, with its depth in
/// brackets and parentheses (a bracket or parenthesis itself at the outer
/// one).
fn scan(chars: &[char], mut each: impl FnMut(usize, char, usize)) {
    let (mut depth, mut quote, mut i) = (0usize, None, 0);
    while let Some(&c) = chars.get(i) {
        match (quote, c) {
            (_, '\\') => {
                i += escape(&chars[i..]).1;
                continue;
            }
            (Some(q), _) if c == q => quote = None,
            (Some(_), _) => {}
            (None, '"' | '\'') => quote = Some(c),
            (None, '(' | '[') => {
                each(i, c, depth);
                depth += 1;
            }
            (None, ')' | ']') => {
                depth = depth.saturating_sub(1);
                each(i, c, depth);
            }
            (None, _) => each(i, c, depth),
        }
        i += 1;
    }
}

/// An escape at the start of `chars` (a backslash, then up to six hex
/// digits and one space, or one char): the char it stands for, and how
/// many chars it takes.
fn escape(chars: &[char]) -> (char, usize) {
    let hex: String = chars[1..]
        .iter()
        .take(6)
        .take_while(|c| c.is_ascii_hexdigit())
        .collect();
    if hex.is_empty() {
        return (
            chars.get(1).copied().unwrap_or('\u{fffd}'),
            chars.len().min(2),
        );
    }
    let mut used = 1 + hex.len();
    if chars.get(used).is_some_and(|c| c.is_whitespace()) {
        used += 1;
    }
    let decoded = u32::from_str_radix(&hex, 16)
        .ok()
        .and_then(char::from_u32)
        .unwrap_or('\u{fffd}');
    (decoded, used)
}

/// A rule's text cut at its top-level commas, outside strings, brackets and
/// parentheses; None when one of those is left open.
fn top_level_parts(text: &str) -> Option<Vec<&str>> {
    let mut parts = Vec::new();
    let (mut depth, mut quote, mut start) = (0usize, None::<char>, 0);
    let mut chars = text.char_indices();
    while let Some((i, c)) = chars.next() {
        match (quote, c) {
            (_, '\\') => {
                chars.next();
            }
            (Some(q), c) if c == q => quote = None,
            (Some(_), _) => {}
            (None, '"' | '\'') => quote = Some(c),
            (None, '(' | '[') => depth += 1,
            (None, ')' | ']') => depth = depth.checked_sub(1)?,
            (None, ',') if depth == 0 => {
                parts.push(&text[start..i]);
                start = i + 1;
            }
            _ => {}
        }
    }
    (depth == 0 && quote.is_none()).then(|| {
        parts.push(&text[start..]);
        parts
    })
}

/// A style of the rule's own (`div {remove:true;}`) or a script (`+js(`)
/// is an ad blocker's extended syntax; anything else that cannot be read is
/// invalid.
fn reject_whole(text: &str) -> Reject {
    if text.contains('{') || text.starts_with("+js(") || text.starts_with('^') {
        Reject::Procedural
    } else {
        Reject::Invalid
    }
}

fn is_space(c: char) -> bool {
    matches!(c, ' ' | '\t' | '\n' | '\r' | '\x0c')
}

fn name_start(c: char) -> bool {
    c.is_ascii_alphabetic() || c == '_' || !c.is_ascii()
}

fn name_char(c: char) -> bool {
    name_start(c) || c.is_ascii_digit() || c == '-'
}

#[derive(Clone, Copy)]
struct Context {
    /// At the selector's top level, where a pseudo-element may end it.
    top: bool,
    /// Inside `:has()`, which takes no `:has()` of its own.
    in_has: bool,
}

impl Context {
    const TOP: Context = Context {
        top: true,
        in_has: false,
    };
}

struct Parser {
    chars: Vec<char>,
    at: usize,
    /// Met an ad blocker's pseudo-class on the way.
    procedural: bool,
}

impl Parser {
    fn peek(&self, ahead: usize) -> Option<char> {
        self.chars.get(self.at + ahead).copied()
    }

    fn eat(&mut self, c: char) -> bool {
        let found = self.peek(0) == Some(c);
        if found {
            self.at += 1;
        }
        found
    }

    fn skip_space(&mut self) -> bool {
        let start = self.at;
        while self.peek(0).is_some_and(is_space) {
            self.at += 1;
        }
        self.at > start
    }

    /// A backslash that starts an escape: not before a line's end or the
    /// text's.
    fn escape_at(&self, ahead: usize) -> bool {
        self.peek(ahead) == Some('\\')
            && self
                .peek(ahead + 1)
                .is_some_and(|c| c != '\n' && c != '\r' && c != '\x0c')
    }

    fn escape(&mut self) {
        self.at += 1;
        let mut hex = 0;
        while hex < 6 && self.peek(0).is_some_and(|c| c.is_ascii_hexdigit()) {
            self.at += 1;
            hex += 1;
        }
        // An escaped character, or the one space that may end a hex escape.
        if hex == 0 || self.peek(0).is_some_and(is_space) {
            self.at += 1;
        }
    }

    /// Whether an identifier starts here (CSS Syntax 4.3.9).
    fn ident_starts(&self) -> bool {
        match self.peek(0) {
            Some('-') => {
                self.peek(1) == Some('-')
                    || self.peek(1).is_some_and(name_start)
                    || self.escape_at(1)
            }
            Some(c) if name_start(c) => true,
            _ => self.escape_at(0),
        }
    }

    /// An identifier, lower-cased for the names of pseudo-classes.
    fn ident(&mut self) -> Option<String> {
        if !self.ident_starts() {
            return None;
        }
        let start = self.at;
        loop {
            match self.peek(0) {
                Some(c) if name_char(c) => self.at += 1,
                Some('\\') if self.escape_at(0) => self.escape(),
                _ => break,
            }
        }
        Some(
            self.chars[start..self.at]
                .iter()
                .collect::<String>()
                .to_ascii_lowercase(),
        )
    }

    fn string(&mut self) -> Option<()> {
        let quote = self.peek(0)?;
        self.at += 1;
        loop {
            match self.peek(0)? {
                c if c == quote => {
                    self.at += 1;
                    return Some(());
                }
                '\n' | '\r' | '\x0c' => return None,
                '\\' => self.at += 2,
                _ => self.at += 1,
            }
        }
    }

    /// Selectors joined by combinators; in `:has()`, a relative one, which
    /// may start with a combinator.
    fn complex(&mut self, ctx: Context, relative: bool) -> Option<()> {
        self.skip_space();
        if relative && matches!(self.peek(0), Some('>' | '+' | '~')) {
            self.at += 1;
            self.skip_space();
        }
        loop {
            let ended = self.compound(ctx)?;
            let spaced = self.skip_space();
            match self.peek(0) {
                None | Some(',' | ')') => return Some(()),
                // Nothing follows a pseudo-element.
                _ if ended => return None,
                Some('>' | '+' | '~') => {
                    self.at += 1;
                    self.skip_space();
                }
                _ if spaced => {}
                _ => return None,
            }
        }
    }

    /// Complex selectors joined by commas, as `:is()`, `:not()` and
    /// `:where()` take them.
    fn list(&mut self, ctx: Context, relative: bool) -> Option<()> {
        loop {
            self.complex(ctx, relative)?;
            if !self.eat(',') {
                return Some(());
            }
        }
    }

    /// One compound selector; true when it ends with a pseudo-element.
    fn compound(&mut self, ctx: Context) -> Option<bool> {
        let start = self.at;
        if !self.eat('*') && self.ident_starts() {
            self.ident()?;
        }
        // A namespace (`svg|a`, `*|a`) is Chrome's only with @namespace.
        if self.peek(0) == Some('|') {
            return None;
        }
        loop {
            match self.peek(0) {
                Some('#') => {
                    self.at += 1;
                    // `#1a` is a hash, but no id selector.
                    self.ident()?;
                }
                Some('.') => {
                    self.at += 1;
                    self.ident()?;
                }
                Some('[') => self.attribute()?,
                Some(':') => {
                    if self.pseudo(ctx)? {
                        return Some(true);
                    }
                }
                _ => break,
            }
        }
        (self.at > start).then_some(false)
    }

    fn attribute(&mut self) -> Option<()> {
        self.at += 1;
        self.skip_space();
        self.ident()?;
        self.skip_space();
        if self.eat(']') {
            return Some(());
        }
        match (self.peek(0)?, self.peek(1)) {
            ('=', _) => self.at += 1,
            ('~' | '|' | '^' | '$' | '*', Some('=')) => self.at += 2,
            _ => return None,
        }
        self.skip_space();
        match self.peek(0)? {
            '"' | '\'' => self.string()?,
            _ => {
                self.ident()?;
            }
        }
        let spaced = self.skip_space();
        if spaced
            && self
                .peek(0)
                .is_some_and(|c| matches!(c, 'i' | 'I' | 's' | 'S'))
        {
            self.at += 1;
            self.skip_space();
        }
        self.eat(']').then_some(())
    }

    /// A pseudo-class or pseudo-element; true for a pseudo-element.
    fn pseudo(&mut self, ctx: Context) -> Option<bool> {
        self.at += 1;
        let element = self.eat(':');
        let name = self.ident()?;
        if self.eat('(') {
            if element {
                return None;
            }
            self.function(&name, ctx)?;
            self.skip_space();
            return self.eat(')').then_some(false);
        }
        if PROCEDURAL.contains(&name.as_str()) {
            self.procedural = true;
            return None;
        }
        let legacy = matches!(
            name.as_str(),
            "before" | "after" | "first-line" | "first-letter"
        );
        if element || legacy {
            return (ctx.top && PSEUDO_ELEMENTS.contains(&name.as_str())).then_some(true);
        }
        PSEUDO_CLASSES.contains(&name.as_str()).then_some(false)
    }

    fn function(&mut self, name: &str, ctx: Context) -> Option<()> {
        let inner = Context { top: false, ..ctx };
        match name {
            "not" | "is" | "where" => self.list(inner, false),
            "has" if !ctx.in_has => self.list(
                Context {
                    top: false,
                    in_has: true,
                },
                true,
            ),
            "nth-child" | "nth-last-child" => {
                self.an_plus_b()?;
                if self.skip_space() && self.peek(0).is_some_and(|c| c != ')') {
                    if self.ident()? != "of" || !self.skip_space() {
                        return None;
                    }
                    self.list(inner, false)?;
                }
                Some(())
            }
            "nth-of-type" | "nth-last-of-type" => self.an_plus_b(),
            "dir" => {
                self.skip_space();
                matches!(self.ident()?.as_str(), "ltr" | "rtl").then_some(())
            }
            "lang" => {
                self.skip_space();
                self.ident().map(|_| ())
            }
            _ => {
                if PROCEDURAL.contains(&name) {
                    self.procedural = true;
                }
                None
            }
        }
    }

    /// `odd`, `even`, `3`, `-n+2`, `2n + 1` (CSS Syntax 6).
    fn an_plus_b(&mut self) -> Option<()> {
        self.skip_space();
        let digits = |p: &mut Parser| {
            let start = p.at;
            while p.peek(0).is_some_and(|c| c.is_ascii_digit()) {
                p.at += 1;
            }
            p.at > start
        };
        let sign = |p: &mut Parser| p.eat('+') || p.eat('-');
        if self.peek(0).is_some_and(|c| c.is_ascii_alphabetic())
            && !matches!(self.peek(0), Some('n' | 'N'))
        {
            return matches!(self.ident()?.as_str(), "odd" | "even").then_some(());
        }
        sign(self);
        let a = digits(self);
        if !self.eat('n') && !self.eat('N') {
            return a.then_some(());
        }
        // B, after the n: a sign, then digits, spaced or not.
        let save = self.at;
        self.skip_space();
        if sign(self) {
            self.skip_space();
            if !digits(self) {
                return None;
            }
        } else {
            self.at = save;
        }
        Some(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_subject_that_is_the_page_or_any_element_is_page_wide() {
        for s in [
            "body",
            "HTML",
            ":root",
            "*",
            ":not(.a)",
            "*:has(~ *)",
            "html > body",
            "div > :has(.a)",
            "b\\ody",
            "\\62 ody",
            ".page :not(.keep)",
            "body.ad-page",
            "html[lang]",
            "*:not(div)",
            ":root > body",
            "div ~ *",
            ":is(.a, .b)",
            "*::before",
            ":nth-child(2)",
        ] {
            assert!(page_wide(s), "{s}");
            assert_eq!(check(s), Ok(()), "{s} is one Chrome takes");
        }
        for s in [
            ".ad",
            "#ad",
            "div",
            "*.ad",
            "[id^=\"ad-\"]",
            "div:has(.a)",
            "body > .ad",
            "html .ad:not(.keep)",
            ".\\31 23",
            "a[href*=\"x y\"]",
            "div:not(.a)",
            "td:nth-child(2n+1)",
            ".a:has(+ *)",
            "ins.adsbygoogle[data-ad-client]",
        ] {
            assert!(!page_wide(s), "{s}");
        }
    }

    #[test]
    fn what_chrome_takes() {
        for selector in [
            ".ad-banner",
            "#ad_300",
            "div.ad[data-slot]",
            "a[href^=\"https://ads.example/\"]",
            "a[href*='track' i]",
            "[class|=sponsor]",
            "ins.adsbygoogle[data-ad-slot]",
            "div > .ad + span ~ p",
            ".a .b",
            "*",
            "div:not(.content)",
            ".ad:not(#ad-banner):not(:empty)",
            "div:not([class], [id])",
            "#main > div:has(> div[class] > .ad)",
            "li:has(+ .sponsored)",
            ":is(button, a):has(> svg)",
            "div:where(.a, .b)",
            "li:nth-child(2n+1)",
            "li:nth-child( -n + 3 )",
            "li:nth-child(odd)",
            "li:nth-of-type(3)",
            "li:nth-child(2 of .ad)",
            ".ads-box-300x250::before",
            ".box:after",
            ".\\[\\&_\\.gdpr\\]\\:\\!pjra-z-\\[5\\]",
            ".lg\\:min-h-\\[200px\\]",
            "#\\31 23",
            "div[\\:class*=\"AdClass\"]",
            "div[wire\\:name=\"ad-banner\"]",
            ".reklám",
            "#--x",
            "#-a",
            "DIV:FIRST-CHILD",
            "p:lang(it)",
        ] {
            assert_eq!(check(selector), Ok(()), "{selector}");
        }
    }

    #[test]
    fn what_chrome_would_drop_with_the_whole_rule() {
        for selector in [
            "#123",
            "#-1a",
            ".1a",
            "div:hover2",
            "div:unknown",
            "div::unknown",
            "svg|a",
            "*|a",
            "[ns|attr]",
            "a[href=\"open",
            "a[href=x y]",
            "div >",
            "> div",
            "div:has(:has(.a))",
            "div:has(:is(:has(.a)))",
            "div:not(::before)",
            "div::before .a",
            "div::before:hover",
            "div:nth-child(2 n)",
            "div:nth-child(+ 2)",
            "div:nth-child(n +)",
            "div:nth-of-type(2 of .a)",
            "div:not()",
            "a/*comment*/b",
            "a < b",
            "a\\",
            "",
            "div:dir(up)",
        ] {
            assert_eq!(check(selector), Err(Reject::Invalid), "{selector:?}");
        }
    }

    #[test]
    fn ad_blockers_extended_syntax_is_procedural() {
        for selector in [
            ".wrapper:has-text(Get Reward)",
            "head > style:-abp-contains(page-shell)",
            ":-abp-properties(base64)",
            "a:has(p:has-text(Sponsored))",
            "html[class^=\"loading\"]:style(visibility: visible !important;)",
            "div:xpath(//a)",
            "body {overflow:auto;}",
            "div:remove()",
            "div:upward(2)",
        ] {
            assert_eq!(check(selector), Err(Reject::Procedural), "{selector:?}");
        }
    }

    #[test]
    fn a_rule_of_several_selectors_keeps_the_good_ones() {
        assert_eq!(
            split(".a, #1bad ,  .b:has(> .c) "),
            [
                Ok(".a".to_string()),
                Err(Reject::Invalid),
                Ok(".b:has(> .c)".to_string())
            ]
        );
        // A comma inside a string, brackets or parentheses splits nothing.
        assert_eq!(
            split("a[title=\"x, y\"]:not(.b, .c)"),
            [Ok("a[title=\"x, y\"]:not(.b, .c)".to_string())]
        );
        assert_eq!(split("a[title=\"x, y]"), [Err(Reject::Invalid)]);
        assert_eq!(split("div {remove:true;}"), [Err(Reject::Procedural)]);
    }
}
