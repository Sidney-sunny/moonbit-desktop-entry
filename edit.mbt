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
  for c in parts[0] {
    guard c.is_ascii_alphabetic() else { raise Failure("invalid language") }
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
fn encode_metadata(value : String) -> String raise {
  guard !value.trim().is_empty() else {
    raise Failure("use unset to remove empty metadata")
  }
  let chars = value.to_array()
  let out = StringBuilder()
  for i, ch in chars {
    match ch {
      '\\' => out.write_string("\\\\")
      '\n' => out.write_string("\\n")
      '\r' => out.write_string("\\r")
      '\t' => out.write_string("\\t")
      ' ' if i == 0 || i == chars.length() - 1 => out.write_string("\\s")
      _ => {
        guard ch.to_int() >= 32 && ch.to_int() != 127 else {
          raise Failure("invalid control character")
        }
        out.write_char(ch)
      }
    }
  }
  out.to_string()
}

///|
/// Find a line by group and exact key. Every byte outside the edit stays in
/// the original source, including mixed line endings and comments.
fn rewrite(
  source : String,
  group : String,
  key : String,
  value : String?,
) -> String raise {
  let mut in_group = false
  let mut next = 0
  let mut insert = 0
  let mut eol = "\n"
  for raw in source.split("\n") {
    let start = next
    let stop = start + raw.length()
    next = if stop < source.length() { stop + 1 } else { stop }
    let line = raw.trim()
    if line.is_empty() || line.has_prefix("#") {
      continue
    }
    if line.has_prefix("[") {
      in_group = line == "[\{group}]"
      continue
    }
    if !in_group {
      continue
    }
    guard raw.split_once("=") is Some((left, right)) else {
      raise Failure("malformed assignment")
    }
    insert = next
    if next > stop {
      eol = if raw.has_suffix("\r") { "\r\n" } else { "\n" }
    }
    if left.trim() != key[:] {
      continue
    }
    match value {
      Some(replacement) => {
        let end = if raw.has_suffix("\r") { stop - 1 } else { stop }
        let offset = stop - right.trim_start().length()
        return source[:if offset < end { offset } else { end }].to_owned() +
          replacement +
          source[end:].to_owned()
      }
      None => {
        let begin = if next == stop && start > 0 {
          if source[:start].has_suffix("\r\n") {
            start - 2
          } else {
            start - 1
          }
        } else {
          start
        }
        return source[:begin].to_owned() + source[next:].to_owned()
      }
    }
  }
  guard value is Some(replacement) else {
    raise Failure("missing \{key} in [\{group}]")
  }
  guard insert > 0 else { raise Failure("empty group [\{group}]") }
  let assignment = key + "=" + replacement
  if insert == source.length() && !source.has_suffix("\n") {
    return source + eol + assignment
  }
  source[:insert].to_owned() + assignment + eol + source[insert:].to_owned()
}

///|
/// Update display metadata on an application or declared action without
/// evaluating or changing its Exec line. None removes only the selected key.
pub fn edit_metadata(
  source : String,
  key : String,
  value : String?,
  locale? : String,
  action? : String,
) -> String raise {
  let entry = parse(source)
  let info = inspect_entry(entry)
  let group = match action {
    None => {
      guard ["Name", "GenericName", "Comment", "Icon"].contains(key) else {
        raise Failure("unsupported metadata key: \{key}")
      }
      "Desktop Entry"
    }
    Some(id) => {
      guard info.entry_type == "Application" && info.actions.contains(id) else {
        raise Failure("unknown desktop action: \{id}")
      }
      guard key == "Name" || key == "Icon" else {
        raise Failure("actions support Name and Icon")
      }
      "Desktop Action " + id
    }
  }
  let values = entry.groups[group]
  let target = match locale {
    None => {
      if value is None {
        guard key != "Name" else { raise Failure("Name is required") }
        for existing in values.keys() {
          guard !existing.has_prefix(key + "[") else {
            raise Failure("remove localized values of \{key} first")
          }
        }
      }
      key
    }
    Some(ll) => {
      if value is Some(_) && !values.contains(key) {
        raise Failure("add a base \{key} first")
      }
      "\{key}[\{locale_key(ll)}]"
    }
  }
  if values.get(target) == value && value is Some(_) {
    return source
  }
  let encoded = match value {
    Some(s) => Some(encode_metadata(s))
    None => None
  }
  let result = rewrite(source, group, target, encoded)
  let updated = parse(result)
  ignore(inspect_entry(updated))
  guard updated.groups[group].get(target) == value else {
    raise Failure("metadata did not round trip")
  }
  result
}
