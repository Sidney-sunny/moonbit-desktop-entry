///|
/// Only write locale keys that can be selected by localized(). The encoding
/// part, if present, describes the caller's environment, not the UTF-8 key.
fn locale_key(input : String) -> String raise Failure {
  let (base, modifier) = match input.split_once("@") {
    Some((b, m)) => {
      guard !m.is_empty() else { raise Failure("empty locale modifier") }
      for c in m {
        guard c.is_ascii_alphabetic() ||
          c.is_ascii_digit() ||
          c == '-' ||
          c == '_' else {
          raise Failure("invalid locale modifier")
        }
      }
      (b.to_owned(), "@" + m.to_owned())
    }
    None => (input, "")
  }
  let stem = match base.split_once(".") {
    Some((language, encoding)) => {
      guard !encoding.is_empty() else { raise Failure("empty locale encoding") }
      for c in encoding {
        guard c.is_ascii_alphabetic() ||
          c.is_ascii_digit() ||
          c == '-' ||
          c == '_' else {
          raise Failure("invalid locale encoding")
        }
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
  if self.value.trim().is_empty() {
    Some("blank")
  } else if self.exact {
    None
  } else if self.key == self.selected {
    Some("default")
  } else {
    Some("fallback")
  }
}
