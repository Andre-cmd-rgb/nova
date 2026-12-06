//! A list's regular expressions (`/^https?:\/\/ads\./$script`) as Chrome's
//! regexFilter takes them: RE2's syntax, and small enough for the memory
//! Chrome gives each one.
//!
//! Chrome turns a rule away when RE2 would not read its expression
//! (lookarounds, backreferences) or when RE2's program for it outgrows
//! Chrome's limit; an expression such as `\w{30,}` or a long list of
//! alternatives does. check() reads the expression in a part of RE2's
//! syntax, and turning one away it is not sure of, and estimates the
//! program's size: each part counted as RE2 compiles it, a repeat as as many
//! copies, a set of characters by its ranges (letters of either case as
//! one, as Chrome matches them). The estimate is fitted to what Chrome 158's
//! isRegexSupported() says of the lists' 34 expressions and of the samples
//! in the tests below: the largest it takes comes to 122, the smallest it
//! refuses to 137.

/// The largest estimate taken.
pub const MAX_COST: u32 = 128;

/// Why an expression is not taken.
#[derive(Debug, PartialEq, Eq)]
pub enum Reject {
    /// Not RE2's syntax, or not the part of it check() reads.
    Syntax,
    /// Over Chrome's memory limit, by the estimate.
    TooBig(u32),
}

/// Whether Chrome's regexFilter takes <expression>.
pub fn check(expression: &str) -> Result<(), Reject> {
    if !expression.bytes().all(|b| (0x20..0x7f).contains(&b)) {
        return Err(Reject::Syntax);
    }
    let mut parser = Parser {
        text: expression.as_bytes(),
        at: 0,
    };
    let cost = parser.alternatives()?;
    if parser.at != parser.text.len() {
        return Err(Reject::Syntax);
    }
    let cost = cost.saturating_add(4);
    if cost > MAX_COST {
        return Err(Reject::TooBig(cost));
    }
    Ok(())
}

struct Parser<'a> {
    text: &'a [u8],
    at: usize,
}

/// A set of characters: one bit for each Latin-1 one.
type Set = [bool; 256];

/// What a set costs: one instruction for each range, and one for each
/// choice between them. Upper case letters match as lower case ones do.
fn set_cost(set: &Set) -> u32 {
    let mut folded = *set;
    for b in b'A'..=b'Z' {
        if set[b as usize] {
            folded[b.to_ascii_lowercase() as usize] = true;
        }
    }
    let mut ranges = 0u32;
    let mut inside = false;
    for (b, &on) in folded.iter().enumerate() {
        if (b as u8).is_ascii_uppercase() {
            continue;
        }
        if on && !inside {
            ranges += 1;
        }
        inside = on;
    }
    (2 * ranges).saturating_sub(1).max(1)
}

fn add(set: &mut Set, from: u8, to: u8) {
    for b in from..=to {
        set[b as usize] = true;
    }
}

/// The set of `\d`, `\w`, `\s` and their opposites.
fn perl_class(letter: u8) -> Option<Set> {
    let mut set = [false; 256];
    match letter.to_ascii_lowercase() {
        b'd' => add(&mut set, b'0', b'9'),
        b'w' => {
            add(&mut set, b'0', b'9');
            add(&mut set, b'A', b'Z');
            add(&mut set, b'a', b'z');
            add(&mut set, b'_', b'_');
        }
        b's' => {
            for b in [b'\t', b'\n', 0x0c, b'\r', b' '] {
                set[b as usize] = true;
            }
        }
        _ => return None,
    }
    if letter.is_ascii_uppercase() {
        for on in &mut set {
            *on = !*on;
        }
    }
    Some(set)
}

impl Parser<'_> {
    fn peek(&self) -> Option<u8> {
        self.text.get(self.at).copied()
    }

    fn eat(&mut self, b: u8) -> bool {
        if self.peek() == Some(b) {
            self.at += 1;
            true
        } else {
            false
        }
    }

    /// `a|b|c`: each, and a choice between each two.
    fn alternatives(&mut self) -> Result<u32, Reject> {
        let mut cost = self.sequence()?;
        while self.eat(b'|') {
            cost = cost.saturating_add(self.sequence()?).saturating_add(1);
        }
        Ok(cost)
    }

    fn sequence(&mut self) -> Result<u32, Reject> {
        let mut cost = 0u32;
        while let Some(b) = self.peek() {
            if b == b'|' || b == b')' {
                break;
            }
            let atom = self.atom()?;
            cost = cost.saturating_add(self.repeat(atom)?);
        }
        Ok(cost)
    }

    fn number(&mut self) -> Option<u32> {
        let start = self.at;
        while self.peek().is_some_and(|b| b.is_ascii_digit()) {
            self.at += 1;
        }
        std::str::from_utf8(&self.text[start..self.at])
            .ok()?
            .parse()
            .ok()
    }

    /// A repeat after an atom: as many copies of it as it asks for, and a
    /// choice for each one that may be left out.
    fn repeat(&mut self, atom: u32) -> Result<u32, Reject> {
        let cost = match self.peek() {
            Some(b'*' | b'+' | b'?') => {
                self.at += 1;
                atom.saturating_add(1)
            }
            Some(b'{') => {
                self.at += 1;
                let least = self.number().ok_or(Reject::Syntax)?;
                let most = if self.eat(b',') {
                    if self.peek() == Some(b'}') {
                        None
                    } else {
                        Some(self.number().ok_or(Reject::Syntax)?)
                    }
                } else {
                    Some(least)
                };
                if !self.eat(b'}') || least > 1000 || most.is_some_and(|m| m < least || m > 1000) {
                    return Err(Reject::Syntax);
                }
                match most {
                    None => least
                        .saturating_add(1)
                        .saturating_mul(atom)
                        .saturating_add(1),
                    Some(most) => least
                        .saturating_mul(atom)
                        .saturating_add((most - least).saturating_mul(atom.saturating_add(1))),
                }
            }
            _ => return Ok(atom),
        };
        // Lazy is the same program; possessive and a repeat of a repeat RE2
        // refuses.
        self.eat(b'?');
        if matches!(self.peek(), Some(b'*' | b'+' | b'{')) {
            return Err(Reject::Syntax);
        }
        Ok(cost)
    }

    fn atom(&mut self) -> Result<u32, Reject> {
        let b = self.peek().ok_or(Reject::Syntax)?;
        self.at += 1;
        match b {
            b'(' => {
                if self.eat(b'?') {
                    // A group that captures nothing; no lookaround, no name.
                    if !self.eat(b':') {
                        return Err(Reject::Syntax);
                    }
                }
                let cost = self.alternatives()?;
                if !self.eat(b')') {
                    return Err(Reject::Syntax);
                }
                Ok(cost)
            }
            b'[' => self.class(),
            b'\\' => self.escape(),
            b'.' => Ok(3),
            b'^' | b'$' => Ok(1),
            b'*' | b'+' | b'?' | b'{' | b'}' | b']' | b')' => Err(Reject::Syntax),
            _ => Ok(1),
        }
    }

    /// After a `\`: a class, an assertion or a character.
    fn escape(&mut self) -> Result<u32, Reject> {
        let b = self.peek().ok_or(Reject::Syntax)?;
        self.at += 1;
        if let Some(set) = perl_class(b) {
            return Ok(set_cost(&set));
        }
        match b {
            b'b' | b'B' | b'A' | b'z' => Ok(1),
            b'n' | b'r' | b't' | b'f' | b'v' => Ok(1),
            b if b.is_ascii_punctuation() => Ok(1),
            // Backreferences, \u, \Z, \G, \p and the rest.
            _ => Err(Reject::Syntax),
        }
    }

    /// One character of a class, after a `\` or as it is.
    fn class_char(&mut self) -> Result<Result<u8, Set>, Reject> {
        let b = self.peek().ok_or(Reject::Syntax)?;
        self.at += 1;
        if b != b'\\' {
            return Ok(Ok(b));
        }
        let e = self.peek().ok_or(Reject::Syntax)?;
        self.at += 1;
        if let Some(set) = perl_class(e) {
            return Ok(Err(set));
        }
        Ok(Ok(match e {
            b'n' => b'\n',
            b'r' => b'\r',
            b't' => b'\t',
            b'f' => 0x0c,
            b'v' => 0x0b,
            e if e.is_ascii_punctuation() => e,
            _ => return Err(Reject::Syntax),
        }))
    }

    /// `[...]` after its `[`.
    fn class(&mut self) -> Result<u32, Reject> {
        let negated = self.eat(b'^');
        let mut set = [false; 256];
        let mut first = true;
        loop {
            match self.peek() {
                None => return Err(Reject::Syntax),
                Some(b']') if !first => {
                    self.at += 1;
                    break;
                }
                // POSIX classes RE2 reads and check() does not.
                Some(b'[') if self.text.get(self.at + 1) == Some(&b':') => {
                    return Err(Reject::Syntax)
                }
                _ => {}
            }
            first = false;
            match self.class_char()? {
                Err(perl) => {
                    for (b, on) in perl.iter().enumerate() {
                        set[b] |= on;
                    }
                }
                Ok(from) => {
                    if self.peek() == Some(b'-') && self.text.get(self.at + 1) != Some(&b']') {
                        self.at += 1;
                        let Ok(to) = self.class_char()? else {
                            return Err(Reject::Syntax);
                        };
                        if to < from {
                            return Err(Reject::Syntax);
                        }
                        add(&mut set, from, to);
                    } else {
                        set[from as usize] = true;
                    }
                }
            }
        }
        if negated {
            for on in &mut set {
                *on = !*on;
            }
        }
        Ok(set_cost(&set))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    // What Chrome 158's isRegexSupported() said of each: the lists' 34
    // expressions, and samples around its limit.

    #[test]
    fn what_chrome_takes() {
        for expression in [
            r#"^https?:\/\/[a-z]{10,}\.(cfd|click|cyou|online|pro|qpon|rest|shop|site|space|store|top|website|xyz)\/\d{6,}\/\d{6,}\/[a-z]$"#,
            r#"^https?:\/\/(35|104)\.(\d){1,3}\.(\d){1,3}\.(\d){1,3}\/"#,
            r#"^https?:\/\/146\.59\.211\.(\d){1,3}.*"#,
            r#"\/[0-9a-f]{32}\/invoke\.js"#,
            r#"^https?:\/\/www\.[0-9a-z]{8,}\.com\/[0-9a-z]{1,4}\.js$"#,
            r#"\.gsmarena\.com\/[0-9]+\.[a-z]+\?s?Search="#,
            r#"^https?:\/\/.*\.(club|xyz|top|casa)\/"#,
            r#"^https?:\/\/.*\/.*sw[0-9._].*"#,
            r#"about:blank.*"#,
            r#"^https?:\/\/fdts\.ebay-kleinanzeigen\.de\/[a-z0-9]{13,18}\.js\?"#,
            r#"^https?:\/\/pov\.spectrum\.net\/[a-zA-Z0-9]{14,}\.js"#,
            r#"^https?:\/\/tjmaxx\.tjx\.com\/libraries\/[a-z0-9]{20,}"#,
            r#"^https?:\/\/tmx\.(td|tdbank)\.com\/[a-z0-9]{14,18}\.js.*"#,
            r#"^https?:\/\/www\.ebay-kleinanzeigen\.de\/[a-z0-9]{8}\-[0-9a-f]{4}\-"#,
            r#"^https?:\/\/www\.kroger\.com\/content\/{20,}"#,
            r#"^https?:\/\/[0-9a-z]{8,}\.com\/.*"#,
            r#"^https?:\/\/.*\/.*sw[0-9._].*"#,
            r#"^https?:\/\/.*\.(jpg|gif|png|php|html|svg|ico|js|txt)"#,
            r#"^https?://ads\.example\.com/.*"#,
            r#"(https?:\/\/)104\.154\..{10,}"#,
            r#"(https?:\/\/)104\.154\..{30,}"#,
        ] {
            assert_eq!(check(expression), Ok(()), "{expression}");
        }
    }

    #[test]
    fn what_outgrows_chromes_memory_limit() {
        for expression in [
            r#"(https?:\/\/)\w{30,}\.me\/\w{30,}\."#,
            r#"(https?:\/\/)104\.154\..{100,}"#,
            r#"(https?:\/\/)104\.197\..{100,}"#,
            r#"(https?:\/\/)104\.198\..{100,}"#,
            r#"(https?:\/\/)130\.211\..{100,}"#,
            r#"(https?:\/\/)142\.91\.159\..{100,}"#,
            r#"(https?:\/\/)213\.32\.115\..{100,}"#,
            r#"(https?:\/\/)216\.21\..{100,}"#,
            r#"(https?:\/\/)217\.182\.11\..{100,}"#,
            r#"(https?:\/\/)51\.195\.31\..{100,}"#,
            r#"^https?:\/\/s3\.*\.amazonaws\.com\/[a-f0-9]{45,}\/[a-f,0-9]{8,10}$"#,
            r#"^https?:\/\/.*\.(club|bid|biz|xyz|site|pro|info|online|icu|monster|buzz|website|biz|re|casa|top|one|space|network|live|systems|ml|world|life|co)\/.*"#,
            r#"^https?:\/\/.*\.(club|news|live|online|store|tech|guru|cloud|bid|xyz|site|pro|info|online|icu|monster|buzz|fun|website|photos|re|casa|top|today|space|network|live|work|systems|ml|world|life)\/.*"#,
            r#"^https?:\/\/.*\/[a-z0-9A-Z_]{2,15}\.(php|jx|jsx|1ph|jsf|jz|jsm|j$)"#,
            r#"^https:\/\/cdn\.jsdelivr\.net\/npm\/[-a-z_]{4,22}@latest\/dist\/script\.min\.js$"#,
            r#"^https?:\/\/.*\/[a-z0-9A-Z_]{2,15}\.(php|jx|jsx|1ph|jsf|jz|jsm|j$)"#,
            r#"(https?:\/\/)104\.154\..{50,}"#,
            r#"(https?:\/\/)104\.154\..{60,}"#,
            r#"(https?:\/\/)104\.154\..{80,}"#,
        ] {
            assert!(
                matches!(check(expression), Err(Reject::TooBig(_))),
                "{expression}: {:?}",
                check(expression)
            );
        }
    }

    #[test]
    fn what_re2_would_not_read() {
        for expression in [
            r#"a(?=b)"#,
            r#"(a)\1"#,
            r#"(?<=a)b"#,
            r#"(?!a)b"#,
            r#"(?P<name>a)"#,
            r#"a++"#,
            r#"a**"#,
            r#"\u0041"#,
            r#"[a-"#,
            r#"(ab"#,
            r#"ab)"#,
            r#"a{2,1}"#,
            r#"a{1001}"#,
            "caf\u{e9}",
        ] {
            assert_eq!(check(expression), Err(Reject::Syntax), "{expression}");
        }
    }
}
