//! The Calendar's files as JSON: nova-sd reads it; here are an object's
//! fields by name, and the writing.

pub use nova_sd::json::{parse, Json};

pub fn string(text: impl Into<String>) -> Json {
    Json::Str(text.into())
}

pub fn object<const N: usize>(fields: [(&str, Json); N]) -> Json {
    Json::Object(
        fields
            .into_iter()
            .map(|(k, v)| (k.to_string(), v))
            .collect(),
    )
}

/// The object in <text>; none for anything else.
pub fn parse_object(text: &str) -> Option<Json> {
    parse(text).filter(|v| v.as_object().is_some())
}

/// <value> on one line.
pub fn write(value: &Json) -> String {
    let joined = |parts: Vec<String>| parts.join(", ");
    match value {
        Json::Null => "null".into(),
        Json::Bool(b) => b.to_string(),
        Json::Number(n) => n.to_string(),
        Json::Str(s) => nova_sd::json::quote(s),
        Json::Array(items) => format!("[{}]", joined(items.iter().map(write).collect())),
        Json::Object(fields) => format!(
            "{{{}}}",
            joined(
                fields
                    .iter()
                    .map(|(k, v)| format!("{}: {}", nova_sd::json::quote(k), write(v)))
                    .collect()
            )
        ),
    }
}

/// An object's fields, by name.
pub trait Fields {
    /// The words at <key>, or "".
    fn text(&self, key: &str) -> &str;
    /// Whether <key> holds true, or words.
    fn is(&self, key: &str) -> bool;
    fn list(&self, key: &str) -> &[Json];
    fn list_mut(&mut self, key: &str) -> &mut Vec<Json>;
    fn set(&mut self, key: &str, value: Json);
    fn remove(&mut self, key: &str) -> Option<Json>;
}

impl Fields for Json {
    fn text(&self, key: &str) -> &str {
        self.get(key).and_then(Json::as_str).unwrap_or("")
    }

    fn is(&self, key: &str) -> bool {
        self.get(key) == Some(&Json::Bool(true)) || !self.text(key).is_empty()
    }

    fn list(&self, key: &str) -> &[Json] {
        self.get(key).and_then(Json::as_array).unwrap_or_default()
    }

    fn list_mut(&mut self, key: &str) -> &mut Vec<Json> {
        if self.get(key).and_then(Json::as_array).is_none() {
            self.set(key, Json::Array(Vec::new()));
        }
        match self {
            Json::Object(fields) => match fields.get_mut(key) {
                Some(Json::Array(items)) => items,
                _ => unreachable!("a list was put there"),
            },
            _ => panic!("only an object has lists"),
        }
    }

    fn set(&mut self, key: &str, value: Json) {
        if let Json::Object(fields) = self {
            fields.insert(key.to_string(), value);
        }
    }

    fn remove(&mut self, key: &str) -> Option<Json> {
        match self {
            Json::Object(fields) => fields.remove(key),
            _ => None,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn written_it_reads_back_the_same() {
        let text = r#"{"a": {}, "b": [true, null, 2.5, 1795123987, "xé😀\n\""], "e": []}"#;
        let value = parse_object(text).unwrap();
        assert_eq!(write(&value), text);
        assert!(parse_object("[1]").is_none());
    }

    #[test]
    fn fields_by_name() {
        let mut v = object([("name", string("Home")), ("shown", Json::Bool(false))]);
        assert_eq!((v.text("name"), v.text("color")), ("Home", ""));
        assert!(v.is("name") && !v.is("shown") && !v.is("color"));
        v.list_mut("calendars").push(string("x"));
        assert_eq!(v.list("calendars").len(), 1);
        assert_eq!(v.remove("name"), Some(string("Home")));
    }
}
