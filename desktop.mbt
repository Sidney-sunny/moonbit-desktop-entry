///|
/// Preserve groups separately. An action can have its own Exec and localized Name.
pub struct Entry {
  groups : Map[String, Map[String, String]]
}

///|
fn decode(value : String) -> String raise {
  let output : Array[Char] = []
  let mut escape = false
  for ch in value {
    if escape {
      let symbol = match ch {
        's' => ' '
        'n' => '\n'
        't' => '\t'
        'r' => '\r'
        '\\' => '\\'
        ';' => ';'
        _ => fail("unknown desktop escape \\\{ch}")
      }
      output.push(symbol)
      escape = false
    } else if ch == '\\' {
      escape = true
    } else {
      output.push(ch)
    }
  }
  guard !escape else { fail("trailing backslash") }
  String::from_array(output)
}

///|
fn valid_key(key : String) -> Bool {
  let plain = match key.split_once("[") {
    Some((name, tail)) => {
      guard tail.has_suffix("]") &&
        tail.length() > 1 &&
        !tail[:tail.length() - 1].contains_any(chars="[] \t") else {
        return false
      }
      name.to_owned()
    }
    None => key
  }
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
pub fn parse(source : String) -> Entry raise {
  let groups : Map[String, Map[String, String]] = Map([])
  let mut current = ""
  for i, raw in source.split("\n").to_array() {
    let line = raw.trim()
    if line.is_empty() || line.has_prefix("#") {
      continue
    }
    if line.has_prefix("[") {
      guard line.has_suffix("]") && line.length() > 2 else {
        fail("line \{i+1}: invalid group")
      }
      let name = line[1:line.length() - 1].to_owned()
      for ch in name {
        guard ch >= ' ' && ch <= '~' && ch != '[' && ch != ']' else {
          fail("line \{i+1}: invalid group name")
        }
      }
      guard !groups.contains(name) else {
        fail("line \{i+1}: duplicate group \{name}")
      }
      if current.is_empty() && name != "Desktop Entry" {
        fail("the first group must be [Desktop Entry]")
      }
      current = name
      groups[name] = Map([])
      continue
    }
    guard !current.is_empty() && line.split_once("=") is Some((k, v)) else {
      fail("line \{i+1}: expected a key in a group")
    }
    let key = k.trim().to_owned()
    guard valid_key(key) && !groups[current].contains(key) else {
      fail("line \{i+1}: invalid or duplicate key \{key}")
    }
    let value = decode(v.trim_start().to_owned()) catch {
      err => fail("line \{i+1}: \{err}")
    }
    groups[current][key] = value
  }
  guard groups.contains("Desktop Entry") else {
    fail("missing [Desktop Entry]")
  }
  // A translation may appear before its default, but not in a different group.
  for name, group in groups {
    for key in group.keys() {
      if key.split_once("[") is Some((base, _)) &&
        !group.contains(base.to_owned()) {
        fail("[\{name}]: \{key} requires a default \{base}")
      }
    }
  }
  { groups, }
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
fn flag(group : Map[String, String], key : String) -> Bool raise {
  match group.get(key) {
    None | Some("false") => false
    Some("true") => true
    _ => fail("\{key} must be true or false")
  }
}

///|
fn names(group : Map[String, String], key : String) -> Array[String] {
  group
  .get(key)
  .unwrap_or("")
  .split(";")
  .filter(s => !s.is_empty())
  .map(s => s.to_owned())
  .to_array()
}

///|
#derive(ToJson)
pub struct Visibility {
  visible : Bool
  reason : String
}

///|
/// Evaluate menu filters for a colon-separated XDG_CURRENT_DESKTOP.
pub fn visibility(entry : Entry, desktop : String) -> Visibility raise {
  let group = entry.groups["Desktop Entry"]
  let allow = names(group, "OnlyShowIn")
  let deny = names(group, "NotShowIn")
  for id in allow {
    if deny.contains(id) {
      fail("desktop \{id} occurs in both OnlyShowIn and NotShowIn")
    }
  }
  if flag(group, "Hidden") {
    return { visible: false, reason: "Hidden", }
  }
  if flag(group, "NoDisplay") {
    return { visible: false, reason: "NoDisplay", }
  }
  for item in desktop.split(":") {
    if allow.contains(item.to_owned()) {
      return { visible: true, reason: "OnlyShowIn", }
    }
    if deny.contains(item.to_owned()) {
      return { visible: false, reason: "NotShowIn", }
    }
  }
  if group.contains("OnlyShowIn") {
    return { visible: false, reason: "no matching desktop", }
  }
  { visible: true, reason: "default", }
}
