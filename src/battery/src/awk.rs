//! Numbers as awk reads and writes them.
//!
//! Battery Life was a Bash script whose arithmetic was gawk's, and what it
//! wrote is read by the shell, Settings and the root half: a figure has to
//! come out as the same bytes. So a string is read as a number the way gawk
//! reads one (the longest decimal prefix, after blanks; a word or a hex
//! prefix is none), compared as a number only where all of it is one, and
//! a number is printed as gawk's `printf` and `print` print it. Rust's
//! `{:.2}` rounds exactly as glibc's `%.2f` (both from the exact binary
//! value, ties to even), which the crate's tests hold against gawk.

/// C's isspace in the C locale.
fn is_space(c: u8) -> bool {
    matches!(c, b' ' | b'\t' | b'\n' | 0x0b | 0x0c | b'\r')
}

/// The number at the start of <s>, and where it ends (0: none).
fn prefix(s: &[u8]) -> (f64, usize) {
    let mut i = 0;
    while i < s.len() && is_space(s[i]) {
        i += 1;
    }
    let start = i;
    // gawk's own words for infinity and NaN, signed and alone: "+inf",
    // "-nan". Any other word is no number.
    let rest = &s[start..];
    if rest.len() >= 4 && matches!(rest[0], b'+' | b'-') && rest[4..].iter().all(|&c| is_space(c)) {
        let negative = rest[0] == b'-';
        let value = if rest[1..4].eq_ignore_ascii_case(b"inf") {
            Some(f64::INFINITY)
        } else if rest[1..4].eq_ignore_ascii_case(b"nan") {
            Some(f64::NAN)
        } else {
            None
        };
        if let Some(v) = value {
            return (if negative { -v } else { v }, start + 4);
        }
    }
    if matches!(s.get(i), Some(b'+' | b'-')) {
        i += 1;
    }
    // A hex number is none to gawk.
    if s.get(i) == Some(&b'0') && matches!(s.get(i + 1), Some(b'x' | b'X')) {
        return (0.0, 0);
    }
    let mut digits = 0;
    while s.get(i).is_some_and(u8::is_ascii_digit) {
        i += 1;
        digits += 1;
    }
    if s.get(i) == Some(&b'.') {
        i += 1;
        while s.get(i).is_some_and(u8::is_ascii_digit) {
            i += 1;
            digits += 1;
        }
    }
    if digits == 0 {
        return (0.0, 0);
    }
    if matches!(s.get(i), Some(b'e' | b'E')) {
        let mut k = i + 1;
        if matches!(s.get(k), Some(b'+' | b'-')) {
            k += 1;
        }
        let exp = k;
        while s.get(k).is_some_and(u8::is_ascii_digit) {
            k += 1;
        }
        if k > exp {
            i = k;
        }
    }
    // Only ASCII digits, signs, '.' and 'e' are in it: valid UTF-8, and a
    // form Rust parses, correctly rounded as strtod does.
    let text = std::str::from_utf8(&s[start..i]).unwrap_or("0");
    (text.parse().unwrap_or(0.0), i)
}

/// A string as awk takes it in arithmetic: `"12abc" + 0` is 12, `"abc"` 0.
pub fn num(s: impl AsRef<[u8]>) -> f64 {
    prefix(s.as_ref()).0
}

/// The number <s> is, where all of it is one (blanks around it allowed):
/// only then does awk compare a field or a `-v` value as a number.
pub fn strnum(s: impl AsRef<[u8]>) -> Option<f64> {
    let s = s.as_ref();
    let (value, end) = prefix(s);
    (end > 0 && s[end..].iter().all(|&c| is_space(c))).then_some(value)
}

/// Whether <field> > 0, as awk compares a field with a constant: as numbers
/// where the field is one, and otherwise as strings, "abc" > "0".
pub fn above_zero(field: &[u8]) -> bool {
    match strnum(field) {
        Some(v) => v > 0.0,
        None => field > &b"0"[..],
    }
}

/// How gawk writes infinity and NaN, in every format: "+inf", "-nan".
fn special(x: f64) -> Option<String> {
    let sign = if x.is_sign_negative() { '-' } else { '+' };
    if x.is_nan() {
        Some(format!("{sign}nan"))
    } else if x.is_infinite() {
        Some(format!("{sign}inf"))
    } else {
        None
    }
}

/// `printf "%d"`: truncated toward zero.
pub fn d(x: f64) -> String {
    if let Some(s) = special(x) {
        return s;
    }
    let t = x.trunc();
    if t.abs() < 9.0e18 {
        (t as i64).to_string()
    } else {
        format!("{t:.0}")
    }
}

/// `printf "%.<prec>f"`.
pub fn f(x: f64, prec: usize) -> String {
    if let Some(s) = special(x) {
        return s;
    }
    format!("{x:.prec$}")
}

/// A number as `print` and concatenation write it: an integer as one,
/// anything else as `%.6g` (CONVFMT).
pub fn print(x: f64) -> String {
    if x.is_finite() && x.fract() == 0.0 {
        d(x)
    } else {
        g(x, 6)
    }
}

/// `printf "%.<p>g"`.
pub fn g(x: f64, p: usize) -> String {
    if let Some(s) = special(x) {
        return s;
    }
    if x == 0.0 {
        return if x.is_sign_negative() { "-0" } else { "0" }.into();
    }
    let p = p.max(1);
    let sci = format!("{:.*e}", p - 1, x);
    let (mantissa, exp) = sci.split_once('e').unwrap_or((&sci, "0"));
    let exp: i32 = exp.parse().unwrap_or(0);
    if exp < -4 || exp >= p as i32 {
        let sign = if exp < 0 { '-' } else { '+' };
        format!("{}e{sign}{:02}", strip_zeros(mantissa), exp.abs())
    } else {
        strip_zeros(&format!("{:.*}", (p as i32 - 1 - exp) as usize, x)).to_string()
    }
}

fn strip_zeros(s: &str) -> &str {
    if s.contains('.') {
        s.trim_end_matches('0').trim_end_matches('.')
    } else {
        s
    }
}

/// Whether <s> is digits alone, `^[0-9]+$`.
pub fn digits(s: impl AsRef<[u8]>) -> bool {
    let s = s.as_ref();
    !s.is_empty() && s.iter().all(u8::is_ascii_digit)
}

/// Whether <s> is a plain decimal, `^[0-9]+([.][0-9]+)?$`.
pub fn decimal(s: impl AsRef<[u8]>) -> bool {
    let s = s.as_ref();
    match s.iter().position(|&c| c == b'.') {
        Some(dot) => digits(&s[..dot]) && digits(&s[dot + 1..]),
        None => digits(s),
    }
}

/// A text's records, as awk reads them: its lines, a last one unended
/// counting as one.
pub fn records(text: &[u8]) -> Vec<&[u8]> {
    if text.is_empty() {
        return Vec::new();
    }
    text.strip_suffix(b"\n")
        .unwrap_or(text)
        .split(|&c| c == b'\n')
        .collect()
}

/// Fields split as awk's default FS splits them: on runs of blanks and
/// newlines, none at either end.
pub fn words(s: &[u8]) -> impl Iterator<Item = &[u8]> {
    s.split(|&c| c == b' ' || c == b'\t' || c == b'\n')
        .filter(|w| !w.is_empty())
}

/// Two strings of digits compared as the numbers they are, as `sort -n`
/// compares them: leading zeros aside, the longer is the larger.
pub fn cmp_digits(a: &[u8], b: &[u8]) -> std::cmp::Ordering {
    let strip = |s: &[u8]| -> usize { s.iter().take_while(|&&c| c == b'0').count() };
    let (a, b) = (&a[strip(a)..], &b[strip(b)..]);
    a.len().cmp(&b.len()).then_with(|| a.cmp(b))
}

/// The leading number of a line as `sort -n` reads it.
fn sort_key(line: &[u8]) -> f64 {
    let start = line
        .iter()
        .position(|&c| c != b' ' && c != b'\t')
        .unwrap_or(line.len());
    let mut end = start;
    if line.get(end) == Some(&b'-') {
        end += 1;
    }
    while line.get(end).is_some_and(u8::is_ascii_digit) {
        end += 1;
    }
    if line.get(end) == Some(&b'.') {
        end += 1;
        while line.get(end).is_some_and(u8::is_ascii_digit) {
            end += 1;
        }
    }
    std::str::from_utf8(&line[start..end])
        .ok()
        .and_then(|s| s.parse().ok())
        .unwrap_or(0.0)
}

/// Lines in the order `sort -n` gives them, a tie by the whole line.
pub fn sort_n(lines: &mut [Vec<u8>]) {
    lines.sort_by(|a, b| {
        let by_number = sort_key(a)
            .partial_cmp(&sort_key(b))
            .unwrap_or(std::cmp::Ordering::Equal);
        by_number.then_with(|| a.cmp(b))
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_a_string_as_gawk_does() {
        assert_eq!(num("12abc"), 12.0);
        assert_eq!(num("  3.5\t"), 3.5);
        assert_eq!(num("abc"), 0.0);
        assert_eq!(num("0x1A"), 0.0);
        assert_eq!(num("1e3"), 1000.0);
        assert_eq!(num("1e"), 1.0);
        assert_eq!(num("-7"), -7.0);
        assert_eq!(num(".5"), 0.5);
        assert_eq!(num("5."), 5.0);
        assert_eq!(num(""), 0.0);
        assert_eq!(num("-inf"), f64::NEG_INFINITY);
        assert_eq!(num("+infinity"), 0.0);
        assert!(num("-Nan").is_nan());
        assert_eq!(d(f64::INFINITY), "+inf");
        assert_eq!(f(-f64::NAN, 2), "-nan");
        assert_eq!(strnum(" 12 "), Some(12.0));
        assert_eq!(strnum("12a"), None);
        assert_eq!(strnum(""), None);
        assert!(above_zero(b"abc"));
        assert!(!above_zero(b"0"));
        assert!(!above_zero(b""));
    }

    #[test]
    fn prints_as_gawk_does() {
        assert_eq!(d(-0.3), "0");
        assert_eq!(d(2.7), "2");
        assert_eq!(d(-2.7), "-2");
        assert_eq!(d(1e20), "100000000000000000000");
        assert_eq!(f(0.125, 2), "0.12");
        assert_eq!(f(0.375, 2), "0.38");
        assert_eq!(f(-0.001, 2), "-0.00");
        assert_eq!(f(52.5, 0), "52");
        assert_eq!(print(3600.0), "3600");
        assert_eq!(print(1.5), "1.5");
        assert_eq!(print(1234567.0), "1234567");
        assert_eq!(print(1234567.5), "1.23457e+06");
        assert_eq!(print(0.0001), "0.0001");
        assert_eq!(print(0.00001), "1e-05");
        assert_eq!(print(-0.0), "0");
        assert_eq!(g(100000.0, 6), "100000");
        assert_eq!(g(999999.5, 6), "1e+06");
    }

    #[test]
    fn sorts_numbers_of_digits() {
        use std::cmp::Ordering::*;
        assert_eq!(cmp_digits(b"9", b"10"), Less);
        assert_eq!(cmp_digits(b"007", b"7"), Equal);
        assert_eq!(cmp_digits(b"20", b"19"), Greater);
        assert!(
            decimal("11.19") && decimal("3") && !decimal("1.") && !decimal(".5") && !decimal("")
        );
        assert!(digits("0012") && !digits("1a") && !digits(""));
    }
}
