//! JSON read and written as jq 1.8 reads and writes it.
//!
//! Battery Life's `json` and `empty --json` were jq's output, and what the
//! shell, Settings and the tests read is those bytes: two spaces an indent,
//! a number given as text kept as written in decNumber's canonical form
//! ("11.19", "0.00", "1E+3"), and a number worked out printed in the fewest
//! digits that read back the same ("19.99998", "1e-05"). What comes in (the
//! journal's list of starts, nova battery limit's state, the bar's layout)
//! is read here too, so no jq is needed.

use crate::awk;

#[derive(Clone, Debug, PartialEq)]
pub enum Value {
    Null,
    Bool(bool),
    /// As read or given: its canonical text.
    Lit(String),
    /// Worked out.
    Num(f64),
    Str(String),
    Arr(Vec<Value>),
    Obj(Vec<(String, Value)>),
}

impl Value {
    /// `.key`: the value of an object's key (the last of a key given twice,
    /// as jq keeps it), null for none.
    pub fn get(&self, key: &str) -> Option<&Value> {
        match self {
            Value::Obj(pairs) => pairs.iter().rev().find(|(k, _)| k == key).map(|(_, v)| v),
            _ => None,
        }
    }

    /// The value as a number, where it is one.
    pub fn number(&self) -> Option<f64> {
        match self {
            Value::Lit(text) => Some(lit_value(text)),
            Value::Num(x) => Some(*x),
            _ => None,
        }
    }

    /// As jq's string interpolation writes it, "\(.x)": a string as itself,
    /// anything else as JSON.
    pub fn interpolated(&self) -> String {
        match self {
            Value::Str(s) => s.clone(),
            other => compact(other),
        }
    }
}

fn lit_value(text: &str) -> f64 {
    match text {
        "Infinity" => f64::INFINITY,
        "-Infinity" => f64::NEG_INFINITY,
        _ => awk::num(text),
    }
}

// ----------------------------------------------------------------- numbers

/// A number given as text, as jq 1.8's `tonumber` keeps it: decNumber's
/// canonical form of what was written. None where the text is no number.
pub fn literal(text: &str) -> Option<Value> {
    let b = text.as_bytes();
    let mut i = 0;
    let negative = match b.first() {
        Some(b'-') => {
            i += 1;
            true
        }
        Some(b'+') => {
            i += 1;
            false
        }
        _ => false,
    };
    let rest = &text[i..];
    if rest.eq_ignore_ascii_case("inf") || rest.eq_ignore_ascii_case("infinity") {
        return Some(Value::Num(if negative {
            f64::NEG_INFINITY
        } else {
            f64::INFINITY
        }));
    }
    if rest.eq_ignore_ascii_case("nan") || rest.eq_ignore_ascii_case("snan") {
        return Some(Value::Num(f64::NAN));
    }
    let int_start = i;
    while b.get(i).is_some_and(u8::is_ascii_digit) {
        i += 1;
    }
    let int_digits = &text[int_start..i];
    let mut frac_digits = "";
    if b.get(i) == Some(&b'.') {
        i += 1;
        let start = i;
        while b.get(i).is_some_and(u8::is_ascii_digit) {
            i += 1;
        }
        frac_digits = &text[start..i];
    }
    if int_digits.is_empty() && frac_digits.is_empty() {
        return None;
    }
    let mut exponent: i64 = 0;
    if matches!(b.get(i), Some(b'e' | b'E')) {
        i += 1;
        let sign = match b.get(i) {
            Some(b'-') => {
                i += 1;
                -1
            }
            Some(b'+') => {
                i += 1;
                1
            }
            _ => 1,
        };
        let start = i;
        while b.get(i).is_some_and(u8::is_ascii_digit) {
            i += 1;
        }
        if i == start {
            return None;
        }
        exponent = sign
            * text[start..i]
                .parse::<i64>()
                .unwrap_or(i64::MAX / 4)
                .min(i64::MAX / 4);
    }
    if i != b.len() {
        return None;
    }
    let all = format!("{int_digits}{frac_digits}");
    let coefficient = all.trim_start_matches('0');
    let coefficient = if coefficient.is_empty() {
        "0"
    } else {
        coefficient
    };
    let exponent = exponent - frac_digits.len() as i64;
    Some(Value::Lit(sci_string(negative, coefficient, exponent)))
}

/// decNumber's to-scientific-string.
fn sci_string(negative: bool, c: &str, e: i64) -> String {
    let mut out = String::new();
    if negative {
        out.push('-');
    }
    let adjusted = e + c.len() as i64 - 1;
    if e <= 0 && adjusted >= -6 {
        if e == 0 {
            out.push_str(c);
        } else {
            let point = c.len() as i64 + e;
            if point > 0 {
                out.push_str(&c[..point as usize]);
                out.push('.');
                out.push_str(&c[point as usize..]);
            } else {
                out.push_str("0.");
                out.extend(std::iter::repeat_n('0', (-point) as usize));
                out.push_str(c);
            }
        }
    } else {
        out.push_str(&c[..1]);
        if c.len() > 1 {
            out.push('.');
            out.push_str(&c[1..]);
        }
        out.push('E');
        out.push(if adjusted >= 0 { '+' } else { '-' });
        out.push_str(&adjusted.abs().to_string());
    }
    out
}

/// A number worked out, as jq prints one: the fewest digits that read back
/// the same, in an exponent below 0.0001 and past 17 digits.
pub fn number(x: f64) -> String {
    if x.is_nan() {
        return "null".into();
    }
    let x = if x.is_infinite() {
        f64::MAX.copysign(x)
    } else {
        x
    };
    let sci = format!("{x:e}");
    let (mantissa, exp) = sci.split_once('e').unwrap_or((&sci, "0"));
    let (negative, mantissa) = match mantissa.strip_prefix('-') {
        Some(m) => (true, m),
        None => (false, mantissa),
    };
    let digits: String = mantissa.chars().filter(|c| *c != '.').collect();
    let decpt = exp.parse::<i64>().unwrap_or(0) + 1;
    let n = digits.len() as i64;
    let mut out = String::new();
    if negative {
        out.push('-');
    }
    if decpt <= -4 || decpt > n + 15 {
        out.push_str(&digits[..1]);
        if n > 1 {
            out.push('.');
            out.push_str(&digits[1..]);
        }
        let e = decpt - 1;
        out.push('e');
        out.push(if e < 0 { '-' } else { '+' });
        out.push_str(&format!("{:02}", e.abs()));
    } else if decpt <= 0 {
        out.push_str("0.");
        out.extend(std::iter::repeat_n('0', (-decpt) as usize));
        out.push_str(&digits);
    } else if decpt >= n {
        out.push_str(&digits);
        out.extend(std::iter::repeat_n('0', (decpt - n) as usize));
    } else {
        out.push_str(&digits[..decpt as usize]);
        out.push('.');
        out.push_str(&digits[decpt as usize..]);
    }
    out
}

// ----------------------------------------------------------------- writing

fn string(out: &mut String, s: &str) {
    out.push('"');
    for c in s.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\t' => out.push_str("\\t"),
            '\r' => out.push_str("\\r"),
            '\u{8}' => out.push_str("\\b"),
            '\u{c}' => out.push_str("\\f"),
            c if (c as u32) < 0x20 || c as u32 == 0x7f => {
                out.push_str(&format!("\\u{:04x}", c as u32))
            }
            c => out.push(c),
        }
    }
    out.push('"');
}

fn write(out: &mut String, v: &Value, indent: Option<usize>) {
    let newline = |out: &mut String, level: usize| {
        out.push('\n');
        out.extend(std::iter::repeat_n(' ', level * 2));
    };
    match v {
        Value::Null => out.push_str("null"),
        Value::Bool(b) => out.push_str(if *b { "true" } else { "false" }),
        Value::Lit(text) => out.push_str(text),
        Value::Num(x) => out.push_str(&number(*x)),
        Value::Str(s) => string(out, s),
        Value::Arr(items) if items.is_empty() => out.push_str("[]"),
        Value::Obj(pairs) if pairs.is_empty() => out.push_str("{}"),
        Value::Arr(items) => {
            out.push('[');
            for (i, item) in items.iter().enumerate() {
                if i > 0 {
                    out.push(',');
                }
                if let Some(level) = indent {
                    newline(out, level + 1);
                }
                write(out, item, indent.map(|l| l + 1));
            }
            if let Some(level) = indent {
                newline(out, level);
            }
            out.push(']');
        }
        Value::Obj(pairs) => {
            out.push('{');
            for (i, (key, value)) in pairs.iter().enumerate() {
                if i > 0 {
                    out.push(',');
                }
                if let Some(level) = indent {
                    newline(out, level + 1);
                }
                string(out, key);
                out.push(':');
                if indent.is_some() {
                    out.push(' ');
                }
                write(out, value, indent.map(|l| l + 1));
            }
            if let Some(level) = indent {
                newline(out, level);
            }
            out.push('}');
        }
    }
}

/// As `jq` prints a value, two spaces an indent.
pub fn pretty(v: &Value) -> String {
    let mut out = String::new();
    write(&mut out, v, Some(0));
    out
}

/// As `jq -c` prints a value.
pub fn compact(v: &Value) -> String {
    let mut out = String::new();
    write(&mut out, v, None);
    out
}

// ----------------------------------------------------------------- reading

struct Parser<'a> {
    b: &'a [u8],
    i: usize,
}

impl Parser<'_> {
    fn blank(&mut self) {
        while matches!(self.b.get(self.i), Some(b' ' | b'\t' | b'\n' | b'\r')) {
            self.i += 1;
        }
    }

    fn word(&mut self, word: &[u8], v: Value) -> Option<Value> {
        self.b[self.i..].starts_with(word).then(|| {
            self.i += word.len();
            v
        })
    }

    fn value(&mut self, depth: usize) -> Option<Value> {
        if depth > 256 {
            return None;
        }
        self.blank();
        match *self.b.get(self.i)? {
            b'n' => self.word(b"null", Value::Null),
            b't' => self.word(b"true", Value::Bool(true)),
            b'f' => self.word(b"false", Value::Bool(false)),
            b'"' => self.string().map(Value::Str),
            b'[' => {
                self.i += 1;
                let mut items = Vec::new();
                self.blank();
                if self.b.get(self.i) == Some(&b']') {
                    self.i += 1;
                    return Some(Value::Arr(items));
                }
                loop {
                    items.push(self.value(depth + 1)?);
                    self.blank();
                    match self.b.get(self.i)? {
                        b',' => self.i += 1,
                        b']' => {
                            self.i += 1;
                            return Some(Value::Arr(items));
                        }
                        _ => return None,
                    }
                }
            }
            b'{' => {
                self.i += 1;
                let mut pairs: Vec<(String, Value)> = Vec::new();
                self.blank();
                if self.b.get(self.i) == Some(&b'}') {
                    self.i += 1;
                    return Some(Value::Obj(pairs));
                }
                loop {
                    self.blank();
                    if self.b.get(self.i) != Some(&b'"') {
                        return None;
                    }
                    let key = self.string()?;
                    self.blank();
                    if self.b.get(self.i) != Some(&b':') {
                        return None;
                    }
                    self.i += 1;
                    let value = self.value(depth + 1)?;
                    // A key given twice keeps its place and takes the later value.
                    match pairs.iter_mut().find(|(k, _)| *k == key) {
                        Some(pair) => pair.1 = value,
                        None => pairs.push((key, value)),
                    }
                    self.blank();
                    match self.b.get(self.i)? {
                        b',' => self.i += 1,
                        b'}' => {
                            self.i += 1;
                            return Some(Value::Obj(pairs));
                        }
                        _ => return None,
                    }
                }
            }
            _ => {
                let start = self.i;
                while matches!(
                    self.b.get(self.i),
                    Some(b'0'..=b'9' | b'-' | b'+' | b'.' | b'e' | b'E')
                ) {
                    self.i += 1;
                }
                let text = std::str::from_utf8(&self.b[start..self.i]).ok()?;
                literal(text)
            }
        }
    }

    fn hex4(&mut self) -> Option<u32> {
        let text = std::str::from_utf8(self.b.get(self.i..self.i + 4)?).ok()?;
        self.i += 4;
        u32::from_str_radix(text, 16).ok()
    }

    fn string(&mut self) -> Option<String> {
        self.i += 1;
        let mut out: Vec<u8> = Vec::new();
        loop {
            match *self.b.get(self.i)? {
                b'"' => {
                    self.i += 1;
                    return Some(String::from_utf8_lossy(&out).into_owned());
                }
                b'\\' => {
                    self.i += 1;
                    let c = *self.b.get(self.i)?;
                    self.i += 1;
                    let ch = match c {
                        b'"' => '"',
                        b'\\' => '\\',
                        b'/' => '/',
                        b'b' => '\u{8}',
                        b'f' => '\u{c}',
                        b'n' => '\n',
                        b'r' => '\r',
                        b't' => '\t',
                        b'u' => {
                            let hi = self.hex4()?;
                            let code = if (0xd800..0xdc00).contains(&hi)
                                && self.b[self.i..].starts_with(b"\\u")
                            {
                                self.i += 2;
                                let lo = self.hex4()?;
                                0x10000 + ((hi - 0xd800) << 10) + (lo.wrapping_sub(0xdc00) & 0x3ff)
                            } else {
                                hi
                            };
                            char::from_u32(code).unwrap_or('\u{fffd}')
                        }
                        _ => return None,
                    };
                    let mut buf = [0u8; 4];
                    out.extend_from_slice(ch.encode_utf8(&mut buf).as_bytes());
                }
                c => {
                    out.push(c);
                    self.i += 1;
                }
            }
        }
    }
}

/// Every value in <text>, one after another, as jq reads its input; the
/// values before the first that is not JSON, and whether all of it was.
pub fn parse_all(text: &[u8]) -> (Vec<Value>, bool) {
    let mut p = Parser { b: text, i: 0 };
    let mut values = Vec::new();
    loop {
        p.blank();
        if p.i >= text.len() {
            return (values, true);
        }
        match p.value(0) {
            Some(v) => values.push(v),
            None => return (values, false),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn lit(s: &str) -> String {
        match literal(s) {
            Some(Value::Lit(t)) => t,
            other => format!("{other:?}"),
        }
    }

    #[test]
    fn a_number_given_as_text_keeps_it() {
        let cases = [
            ("0.00", "0.00"),
            ("012.50", "12.50"),
            ("1e3", "1E+3"),
            ("1.23457e+06", "1.23457E+6"),
            ("0.0000001", "1E-7"),
            ("-0", "-0"),
            ("+12", "12"),
            (".5", "0.5"),
            ("5.", "5"),
            ("1e-3", "0.001"),
            ("123e-2", "1.23"),
            ("1.0e1", "10"),
            ("11.19", "11.19"),
        ];
        for (text, want) in cases {
            assert_eq!(lit(text), want, "{text}");
        }
        assert!(literal("banana").is_none());
        assert!(literal("").is_none());
        assert!(literal("1e").is_none());
        assert!(literal(" 1").is_none());
    }

    #[test]
    fn a_number_worked_out_in_the_fewest_digits() {
        let cases = [
            (1e17, "1e+17"),
            (1e16, "1e+16"),
            (1e15, "1000000000000000"),
            (123456789012345678.0, "123456789012345680"),
            (0.0001, "0.0001"),
            (0.00001, "1e-05"),
            (1.0 / 3.0, "0.3333333333333333"),
            (-0.0, "-0"),
            (f64::INFINITY, "1.7976931348623157e+308"),
            (1.5e-7, "1.5e-07"),
            (0.1 + 0.2, "0.30000000000000004"),
            (5e-324, "5e-324"),
            (19.99998, "19.99998"),
            (100.0, "100"),
            (f64::NAN, "null"),
        ];
        for (x, want) in cases {
            assert_eq!(number(x), want, "{x}");
        }
    }

    #[test]
    fn written_as_jq_writes_it() {
        let v = Value::Obj(vec![
            ("a".into(), Value::Arr(vec![])),
            ("b".into(), Value::Obj(vec![])),
            (
                "c".into(),
                Value::Arr(vec![
                    Value::Lit("1".into()),
                    Value::Str("x\u{1}\u{7f}\"\\/é\t".into()),
                ]),
            ),
            ("e".into(), Value::Null),
        ]);
        assert_eq!(
            pretty(&v),
            "{\n  \"a\": [],\n  \"b\": {},\n  \"c\": [\n    1,\n    \"x\\u0001\\u007f\\\"\\\\/é\\t\"\n  ],\n  \"e\": null\n}"
        );
        assert_eq!(
            compact(&v),
            "{\"a\":[],\"b\":{},\"c\":[1,\"x\\u0001\\u007f\\\"\\\\/é\\t\"],\"e\":null}"
        );
    }

    #[test]
    fn reads_a_stream_and_stops_at_what_is_not_json() {
        let (values, whole) =
            parse_all(b"{\"on\":true,\"limit\":80,\"x\":\"a\\u00e9\\n\"} [1, 2.50]\n");
        assert!(whole);
        assert_eq!(values.len(), 2);
        assert_eq!(values[0].get("on"), Some(&Value::Bool(true)));
        assert_eq!(values[0].get("limit").and_then(Value::number), Some(80.0));
        assert_eq!(values[0].get("x"), Some(&Value::Str("aé\n".into())));
        assert_eq!(
            values[1],
            Value::Arr(vec![Value::Lit("1".into()), Value::Lit("2.50".into())])
        );
        let (values, whole) = parse_all(b"{\"a\":1} {oops");
        assert!(!whole);
        assert_eq!(values.len(), 1);
    }
}
