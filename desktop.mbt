///|
/// Groups contain decoded values. The parser also keeps source positions and
/// list boundaries, which cannot be reconstructed after decoding an escaped ';'.
pub struct Entry {
  groups : Map[String, Map[String, String]]
  priv lines : Map[(String, String), Int32]
  priv lists : Map[String, Array[String]]
}

///|
fn decode(value : String, items : Array[String]?) -> String raise Failure {
  let output = StringBuilder()
  let item = StringBuilder()
  let mut escape = false
  for ch in value {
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
        ';' => ';'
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
fn check_key(key : String) -> Unit raise Failure {
  let plain = match key.split_once("[") {
    Some((name, tail)) => {
      guard tail.strip_suffix("]") is Some(locale) else {
        raise Failure("invalid localized key \{key}")
      }
      ignore(locale_key(locale.to_owned()))
      name.to_owned()
    }
    None => key
  }
  guard valid_identifier(plain) else { raise Failure("invalid key \{key}") }
}

///|
/// Recover at the next group header after a malformed or duplicate header.
/// Never merge that group's assignments into the previous one.
fn scan(source : String, issues : Array[Diagnostic]) -> Entry {
  let entry : Entry = { groups: Map([]), lines: Map([]), lists: Map([]), }
  let mut current = ""
  let mut saw_header = false
  let mut number = 0
  for raw in source.split("\n") {
    number += 1
    let line = raw.trim()
    if line.is_empty() || line.has_prefix("#") {
      continue
    }
    if line.has_prefix("[") {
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
      guard name
        .iter()
        .all(ch => ch >= ' ' && ch <= '~' && ch != '[' && ch != ']') else {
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
    let key = k.trim().to_owned()
    check_key(key) catch {
      Failure(message) => {
        entry.report(issues, current, key, message, line=number)
        continue
      }
    }
    if entry.lines.contains((current, key)) {
      let first = entry.lines[(current, key)]
      entry.report(
        issues,
        current,
        key,
        "duplicate key \{key} (first on line \{first})",
        line=number,
      )
      continue
    }
    entry.lines[(current, key)] = number
    let items = if current == "Desktop Entry" &&
      key is ("OnlyShowIn" | "NotShowIn" | "Actions") {
      Some([])
    } else {
      None
    }
    let value = decode(v.trim_start().to_owned(), items) catch {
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
fn locales(locale : String) -> Array[String] {
  let (name, modifier) = match locale.split_once("@") {
    Some((n, m)) => (n.to_owned(), "@" + m.to_owned())
    None => (locale, "")
  }
  let base = name.split(".").to_array()[0].to_owned()
  let lang = base.split("_").to_array()[0].to_owned()
  [base + modifier, base, lang + modifier, lang]
}

///|
fn selected_key(
  group : Map[String, String],
  key : String,
  locale : String,
) -> String {
  for candidate in locales(locale) {
    let localized_name = "\{key}[\{candidate}]"
    if group.contains(localized_name) {
      return localized_name
    }
  }
  key
}

///|
pub fn localized(
  group : Map[String, String],
  key : String,
  locale : String,
) -> String? {
  group.get(selected_key(group, key, locale))
}

///|
/// One display string, with the source key selected after locale fallback.
#derive(ToJson)
pub struct Translation {
  group : String
  key : String
  selected : String
  exact : Bool
  value : String
}

///|
/// Report application and action labels in declaration order.
pub fn translations(entry : Entry, locale : String) -> Array[Translation] raise {
  let requested = locale_key(locale)
  let info = inspect_entry(entry)
  let result = []
  let groups = ["Desktop Entry"]
  if info.entry_type == "Application" {
    for action in info.actions {
      groups.push("Desktop Action " + action)
    }
  }
  for name in groups {
    let group = entry.groups[name]
    let keys = if name == "Desktop Entry" {
      ["Name", "GenericName", "Comment"]
    } else {
      ["Name"]
    }
    for key in keys {
      if !group.contains(key) {
        continue
      }
      let selected = selected_key(group, key, requested)
      result.push(Translation::{
        group: name,
        key,
        selected,
        exact: selected == "\{key}[\{requested}]",
        value: group[selected],
      })
    }
  }
  result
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
  let group = self.groups["Desktop Entry"]
  for key in ["Hidden", "NoDisplay"] {
    ignore(flag(group, key)) catch {
      Failure(message) => self.report(issues, "Desktop Entry", key, message)
    }
  }
  let deny = self.names("NotShowIn")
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
