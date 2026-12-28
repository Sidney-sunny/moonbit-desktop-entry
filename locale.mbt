///|
fn valid_locale_part(part : StringView) -> Bool {
  let mut has_alnum = false
  for c in part {
    if c.is_ascii_alphabetic() || c.is_ascii_digit() {
      has_alnum = true
    } else if c != '-' && c != '_' {
      return false
    }
  }
  has_alnum
}

///|
/// Strip the optional encoding from both a requested locale and a source key.
fn locale_key(input : String) -> String raise Failure {
  let (base, modifier) = match input.split_once("@") {
    Some((b, m)) => {
      guard valid_locale_part(m) else {
        raise Failure("invalid locale modifier")
      }
      (b.to_owned(), "@" + m.to_owned())
    }
    None => (input, "")
  }
  let stem = match base.split_once(".") {
    Some((language, encoding)) => {
      guard valid_locale_part(encoding) else {
        raise Failure("invalid locale encoding")
      }
      language.to_owned()
    }
    None => base
  }
  let parts = stem.split("_").to_array()
  guard parts.length() <= 2 && !parts[0].is_empty() else {
    raise Failure("invalid locale")
  }
  // Keep hyphenated tags such as KDE's x-test distinct from POSIX territories.
  for token in parts[0].split("-") {
    guard !token.is_empty() && token.iter().all(c => c.is_ascii_alphabetic()) else {
      raise Failure("invalid language")
    }
  }
  if parts.length() == 2 {
    guard !parts[1].is_empty() else { raise Failure("empty locale territory") }
    for c in parts[1] {
      guard c.is_ascii_alphabetic() || c.is_ascii_digit() else {
        raise Failure("invalid locale territory")
      }
    }
  }
  stem + modifier
}

///|
fn locales(locale : String) -> Array[String] {
  let (name, modifier) = match locale.split_once("@") {
    Some((n, m)) => (n.to_owned(), "@" + m.to_owned())
    None => (locale, "")
  }
  let base = match name.split_once(".") {
    Some((base, _)) => base.to_owned()
    None => name
  }
  let result = [base + modifier]
  if !modifier.is_empty() {
    result.push(base)
  }
  if base.split_once("_") is Some((lang, _)) {
    if !modifier.is_empty() {
      result.push(lang.to_owned() + modifier)
    }
    result.push(lang.to_owned())
  }
  result
}

///|
fn selected_key(
  group : Map[String, String],
  key : String,
  locale : String,
  aliases : Map[String, String]?,
) -> (String, Bool) {
  for index, candidate in locales(locale) {
    let localized_name = spelling(aliases, "\{key}[\{candidate}]")
    if group.contains(localized_name) {
      return (localized_name, index == 0)
    }
  }
  (key, false)
}

///|
/// Look up a display value in a decoded group, ignoring encoding suffixes.
pub fn localized(
  group : Map[String, String],
  key : String,
  locale : String,
) -> String? {
  // A standalone map has no Entry index. Only encoded keys need aliases.
  let aliases = Map([])
  for name in group.keys() {
    guard name.contains_char('.') && name.has_prefix(key + "[") else {
      continue
    }
    let canonical = canonical_key(name) catch { _ => continue }
    if !group.contains(canonical) {
      aliases[canonical] = name
    }
  }
  let (selected, _) = selected_key(group, key, locale, Some(aliases))
  group.get(selected)
}

///|
/// A label or icon and its source key after locale fallback.
#derive(ToJson)
pub struct Translation {
  group : String
  key : String
  selected : String
  exact : Bool
  value : String
}

///|
/// Report main display fields followed by declared actions in Actions order.
/// Each group's Icon is resolved independently, even for actions whose
/// Exec uses the main application's icon for %i.
pub fn translations(entry : Entry, locale : String) -> Array[Translation] raise {
  let requested = locale_key(locale)
  let issues = []
  entry.validate(issues)
  reject_errors(issues)
  entry.display_fields(requested)
}

///|
/// Use only after validation. A multi-locale audit validates Exec and
/// action references once, independently of the number of locales.
fn Entry::display_fields(
  self : Entry,
  requested : String,
) -> Array[Translation] {
  let result = []
  let groups = ["Desktop Entry"]
  for action in self.names("Actions") {
    groups.push("Desktop Action " + action)
  }
  for name in groups {
    let group = self.groups[name]
    let keys = if name == "Desktop Entry" {
      ["Name", "GenericName", "Comment", "Icon"]
    } else {
      ["Name", "Icon"]
    }
    for key in keys {
      if !group.contains(key) {
        continue
      }
      let (selected, exact) = selected_key(
        group,
        key,
        requested,
        self.spellings.get(name),
      )
      result.push(Translation::{
        group: name,
        key,
        selected,
        exact,
        value: group[selected],
      })
    }
  }
  result
}

///|
fn Translation::shared_icon(self : Translation, entry : Entry) -> Bool {
  self.key == "Icon" &&
  entry.groups.get(self.group) is Some(group) &&
  !group.keys().any(key => key.has_prefix("Icon["))
}

///|
/// Check a field against its originating entry. Shared icons need no
/// translation. A blank exact value still counts as a gap.
pub fn Translation::is_gap(self : Translation, entry : Entry) -> Bool {
  !self.shared_icon(entry) && self.gap_reason() is Some(_)
}

///|
fn Translation::gap_reason(self : Translation) -> String? {
  if blank(self.value) {
    Some("blank")
  } else if self.exact {
    None
  } else if self.key == self.selected {
    Some("default")
  } else {
    Some("fallback")
  }
}
