///|
/// Groups contain decoded values. The parser also keeps source positions and
/// list boundaries, which cannot be reconstructed after decoding an escaped ';'.
/// Treat the maps as read-only. Use edit_metadata to change a document.
pub struct Entry {
  groups : Map[String, Map[String, String]]
  priv lines : Map[(String, String), Int32]
  priv lists : Map[String, Array[String]]
  priv spellings : Map[String, Map[String, String]]
}

///|
/// Include Unicode spaces such as NBSP and ideographic space in blank checks.
fn blank(value : String) -> Bool {
  value.iter().all(c => c.is_whitespace())
}

///|
fn decode(
  value : StringView,
  items : Array[String]?,
  allow_list_escape~ : Bool,
) -> String raise Failure {
  let output = StringBuilder()
  let item = StringBuilder()
  let mut escape = false
  for ch in value {
    if (ch.to_int() < 32 && ch != '\t') || ch.to_int() == 127 {
      raise Failure("invalid control character in value")
    }
    if !escape && ch == '\\' {
      escape = true
      continue
    }
    let symbol = if escape {
      match ch {
        's' => ' '
        'n' => '\n'
        't' => '\t'
        'r' => '\r'
        '\\' => '\\'
        ';' if allow_list_escape => ';'
        _ => raise Failure("unknown desktop escape \\\{ch}")
      }
    } else {
      ch
    }
    if items is Some(parts) {
      if !escape && ch == ';' {
        parts.push(item.to_string())
        item.reset()
      } else {
        item.write_char(symbol)
      }
    }
    output.write_char(symbol)
    escape = false
  }
  guard !escape else { raise Failure("trailing backslash") }
  if items is Some(parts) && !item.is_empty() {
    parts.push(item.to_string())
  }
  output.to_string()
}

///|
fn valid_identifier(plain : String) -> Bool {
  if plain.is_empty() {
    return false
  }
  for ch in plain {
    if !(ch.is_ascii_alphabetic() || ch.is_ascii_digit() || ch == '-') {
      return false
    }
  }
  true
}

///|
/// Return the key used for comparison. Preserve the original spelling for
/// diagnostics, public maps and in-place replacement of an existing key.
fn canonical_key(key : String) -> String raise Failure {
  match key.split_once("[") {
    Some((name, tail)) => {
      guard valid_identifier(name.to_owned()) &&
        tail.strip_suffix("]") is Some(locale) else {
        raise Failure("invalid localized key \{key}")
      }
      "\{name}[\{locale_key(locale.to_owned())}]"
    }
    None => {
      guard valid_identifier(key) else { raise Failure("invalid key \{key}") }
      key
    }
  }
}

///|
fn spelling(aliases : Map[String, String]?, key : String) -> String {
  match aliases {
    None => key
    Some(names) => names.get(key).unwrap_or(key)
  }
}

///|
/// Recover at the next group header after a malformed or duplicate header.
/// Never merge that group's assignments into the previous one.
fn scan(source : String, issues : Array[Diagnostic]) -> Entry {
  let entry : Entry = {
    groups: Map([]),
    lines: Map([]),
    lists: Map([]),
    spellings: Map([]),
  }
  let mut current = ""
  let mut saw_header = false
  let mut number = 0
  for raw in source.split("\n") {
    number += 1
    // Ignore padding around '=', but keep trailing spaces in a display value.
    // Strip one CR for CRLF input without hiding embedded control characters.
    let line = raw.strip_suffix("\r").unwrap_or(raw).trim_start(chars=" \t")
    if line.is_empty() || line.has_prefix("#") {
      continue
    }
    if line.has_prefix("[") {
      let line = line.trim_end(chars=" \t")
      current = ""
      let first = !saw_header
      saw_header = true
      guard line.has_suffix("]") && line.length() > 2 else {
        issues.push({
          line: Some(number),
          group: None,
          key: None,
          message: "invalid group",
        })
        continue
      }
      let name = line[1:line.length() - 1].to_owned()
      guard !blank(name) &&
        name.iter().all(ch => ch >= ' ' && ch <= '~' && ch != '[' && ch != ']') else {
        issues.push({
          line: Some(number),
          group: None,
          key: None,
          message: "invalid group name",
        })
        continue
      }
      if entry.groups.contains(name) {
        entry.report(issues, name, "", "duplicate group \{name}", line=number)
        continue
      }
      if first && name != "Desktop Entry" {
        entry.report(
          issues,
          name,
          "",
          "the first group must be [Desktop Entry]",
          line=number,
        )
      }
      current = name
      entry.groups[name] = Map([])
      entry.lines[(name, "")] = number
      continue
    }
    if current.is_empty() {
      if !saw_header {
        issues.push({
          line: Some(number),
          group: None,
          key: None,
          message: "expected [Desktop Entry] before keys",
        })
      }
      continue
    }
    guard line.split_once("=") is Some((k, v)) else {
      entry.report(
        issues,
        current,
        "",
        "expected a key=value assignment",
        line=number,
      )
      continue
    }
    let key = k.trim_end(chars=" \t").to_owned()
    let canonical = canonical_key(key) catch {
      Failure(message) => {
        entry.report(issues, current, key, message, line=number)
        continue
      }
    }
    let original = spelling(entry.spellings.get(current), canonical)
    if entry.lines.get((current, original)) is Some(first) {
      entry.report(
        issues,
        current,
        key,
        "duplicate key \{key} (first on line \{first})",
        line=number,
      )
      continue
    }
    if canonical != key {
      entry.spellings.get_or_init(current, () => Map([]))[canonical] = key
    }
    entry.lines[(current, key)] = number
    let items = if current == "Desktop Entry" &&
      key is ("OnlyShowIn" | "NotShowIn" | "Actions") {
      Some([])
    } else {
      None
    }
    let allow_list_escape = match field_kind(base_key(key)) {
      Scalar | Localized => !standard_group(current)
      ListField | LocalizedList | Extension => true
    }
    let value = decode(v.trim_start(chars=" \t"), items, allow_list_escape~) catch {
      Failure(message) => {
        entry.report(issues, current, key, message)
        continue
      }
    }
    if items is Some(parts) {
      entry.lists[key] = parts
    }
    entry.groups[current][key] = value
  }
  if !entry.groups.contains("Desktop Entry") && issues.is_empty() {
    issues.push({
      line: None,
      group: None,
      key: None,
      message: "missing [Desktop Entry]",
    })
  }
  // Localized values may precede, but never replace, their default.
  for name, group in entry.groups {
    for key in group.keys() {
      if key.split_once("[") is Some((base, _)) &&
        !entry.lines.contains((name, base.to_owned())) {
        entry.report(issues, name, key, "\{key} requires a default \{base}")
      }
    }
  }
  entry
}

///|
/// Parse syntax and locale keys. Use inspect_entry for semantic validation
/// or diagnose to collect errors instead of stopping at the first one.
pub fn parse(source : String) -> Entry raise {
  let issues = []
  let entry = scan(source, issues)
  reject_errors(issues)
  entry
}

///|
/// Menu decision for the supplied desktop names, with the first matching
/// desktop and both filters. Hidden and NoDisplay take precedence.
#derive(ToJson)
pub struct Visibility {
  visible : Bool
  reason : String
  matched_desktop : String?
  only_show_in : Array[String]
  not_show_in : Array[String]
}

///|
fn Entry::check_filters(self : Entry, issues : Array[Diagnostic]) -> Unit {
  guard self.groups.get("Desktop Entry") is Some(group) else {
    self.report(issues, "Desktop Entry", "", "missing [Desktop Entry]")
    return
  }
  for key in ["Hidden", "NoDisplay"] {
    ignore(flag(group, key)) catch {
      Failure(message) => self.report(issues, "Desktop Entry", key, message)
    }
  }
  for key in ["OnlyShowIn", "NotShowIn"] {
    if self.names(key).any(blank) {
      self.report(issues, "Desktop Entry", key, "empty desktop name")
    } else if self
      .names(key)
      .any(id => {
        id.contains_char(':') ||
        id.iter().any(c => c.is_whitespace() || c.is_control())
      }) {
      self.report(issues, "Desktop Entry", key, "invalid desktop name")
    }
  }
  let deny = Map([])
  for id in self.names("NotShowIn") {
    deny[id] = true
  }
  for id in self.names("OnlyShowIn") {
    if !id.is_empty() && deny.contains(id) {
      self.report(
        issues,
        "Desktop Entry",
        "NotShowIn",
        "desktop \{id} occurs in both OnlyShowIn and NotShowIn",
      )
    }
  }
}

///|
fn Entry::menu(self : Entry, desktop : String) -> Visibility {
  let group = self.groups["Desktop Entry"]
  let only_show_in = self.names("OnlyShowIn").copy()
  let not_show_in = self.names("NotShowIn").copy()
  fn decision(
    visible : Bool,
    reason : String,
    matched_desktop : String?,
  ) -> Visibility {
    { visible, reason, matched_desktop, only_show_in, not_show_in, }
  }
  for key in ["Hidden", "NoDisplay"] {
    if group.get(key) == Some("true") {
      return decision(false, key, None)
    }
  }
  for item in desktop.split(":") {
    if item.is_empty() {
      continue
    }
    let id = item.to_owned()
    if only_show_in.contains(id) {
      return decision(true, "OnlyShowIn", Some(id))
    }
    if not_show_in.contains(id) {
      return decision(false, "NotShowIn", Some(id))
    }
  }
  if group.contains("OnlyShowIn") {
    return decision(false, "no matching desktop", None)
  }
  decision(true, "default", None)
}

///|
/// Evaluate the menu rules alone for a colon-separated XDG_CURRENT_DESKTOP.
pub fn visibility(entry : Entry, desktop : String) -> Visibility raise {
  let issues = []
  entry.check_filters(issues)
  reject_errors(issues)
  entry.menu(desktop)
}
