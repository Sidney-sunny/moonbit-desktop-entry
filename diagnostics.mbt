///|
/// A problem in the input, with a one-based source line when available.
/// Missing fields point to the group header.
#derive(ToJson)
pub(all) struct Diagnostic {
  line : Int32?
  group : String?
  key : String?
  message : String
}

///|
pub impl Show for Diagnostic with fn output(self, logger) {
  if self.line is Some(number) {
    logger.write_string("line \{number}: ")
  }
  if self.group is Some(name) {
    logger.write_string("[\{name}] ")
  }
  if self.key is Some(key) {
    logger.write_string("\{key}: ")
  }
  logger.write_string(self.message)
}

///|
fn Entry::report(
  self : Entry,
  issues : Array[Diagnostic],
  group : String,
  key : String,
  message : String,
  line? : Int32,
) -> Unit {
  let position = match line {
    Some(_) => line
    None =>
      match self.lines.get((group, key)) {
        Some(n) => Some(n)
        None => self.lines.get((group, ""))
      }
  }
  issues.push({
    line: position,
    group: Some(group),
    key: if key.is_empty() {
      None
    } else {
      Some(key)
    },
    message,
  })
}

///|
fn sort_issues(issues : Array[Diagnostic]) -> Unit {
  issues
  .mut_view()
  .stable_sort_by((a, b) => a.line.unwrap_or(0).compare(b.line.unwrap_or(0)))
}

///|
fn reject_errors(issues : Array[Diagnostic]) -> Unit raise Failure {
  if !issues.is_empty() {
    sort_issues(issues)
    raise Failure(Show::to_string(issues[0]))
  }
}

///|
/// Collect all syntax errors, then check semantics if the document parsed.
/// Results follow the input order. An empty array means validation succeeded.
pub fn diagnose(source : String) -> Array[Diagnostic] {
  let (_, issues) = validate_source(source)
  issues
}

///|
fn validate_source(source : String) -> (Entry, Array[Diagnostic]) {
  let issues = []
  let entry = scan(source, issues)
  if issues.is_empty() {
    entry.validate(issues)
  }
  sort_issues(issues)
  (entry, issues)
}

///|
fn Entry::names(self : Entry, key : String) -> Array[String] {
  self.lists.get(key).unwrap_or([])
}

///|
fn flag(group : Map[String, String], key : String) -> Bool raise Failure {
  match group.get(key) {
    None | Some("false") => false
    Some("true") => true
    _ => raise Failure("\{key} must be true or false")
  }
}

///|
fn Entry::require_key(
  self : Entry,
  issues : Array[Diagnostic],
  group : String,
  key : String,
) -> Unit {
  if self.groups[group].get(key).unwrap_or("").trim().is_empty() {
    self.report(issues, group, key, "missing \{key}")
  }
}

///|
fn Entry::check_exec(
  self : Entry,
  issues : Array[Diagnostic],
  group : String,
  dbus : Bool,
) -> Unit {
  let command = self.groups[group].get("Exec")
  if dbus && command is None {
    return
  }
  self.require_key(issues, group, "Exec")
  if command is Some(value) && !value.trim().is_empty() {
    ignore(prepare_args(value, "Name", "file.desktop", None)) catch {
      Failure(message) => self.report(issues, group, "Exec", message)
    }
  }
}

///|
fn Entry::check_actions(
  self : Entry,
  issues : Array[Diagnostic],
  dbus : Bool,
) -> Unit {
  let seen = Map([])
  for id in self.names("Actions") {
    if !valid_identifier(id) {
      self.report(
        issues,
        "Desktop Entry",
        "Actions",
        "invalid action identifier '\{id}'",
      )
      continue
    }
    if seen.contains(id) {
      self.report(issues, "Desktop Entry", "Actions", "duplicate action: \{id}")
      continue
    }
    seen[id] = true
    let name = "Desktop Action " + id
    if !self.groups.contains(name) {
      self.report(
        issues,
        "Desktop Entry",
        "Actions",
        "missing action group for \{id}",
      )
      continue
    }
    self.require_key(issues, name, "Name")
    self.check_exec(issues, name, dbus)
  }
  for name in self.groups.keys() {
    if name.strip_prefix("Desktop Action ") is Some(id) &&
      !seen.contains(id.to_owned()) {
      self.report(issues, name, "", "action is not listed in Actions")
    }
  }
}

///|
/// Only localestring and iconstring fields take locale suffixes. Leave
/// unrecognized keys and vendor-specific groups alone.
fn Entry::check_localizations(self : Entry, issues : Array[Diagnostic]) -> Unit {
  for name, group in self.groups {
    if name != "Desktop Entry" && !name.has_prefix("Desktop Action ") {
      continue
    }
    for key in group.keys() {
      guard key.split_once("[") is Some((base, _)) else { continue }
      match base {
        "Type"
        | "Version"
        | "NoDisplay"
        | "Hidden"
        | "OnlyShowIn"
        | "NotShowIn"
        | "DBusActivatable"
        | "TryExec"
        | "Exec"
        | "Path"
        | "Terminal"
        | "Actions"
        | "MimeType"
        | "Categories"
        | "Implements"
        | "StartupNotify"
        | "StartupWMClass"
        | "URL"
        | "PrefersNonDefaultGPU"
        | "SingleMainWindow" =>
          self.report(issues, name, key, "\{base} cannot be localized")
        _ => ()
      }
    }
  }
}

///|
fn Entry::validate(self : Entry, issues : Array[Diagnostic]) -> Unit {
  let main = "Desktop Entry"
  let group = self.groups[main]
  let kind = group.get("Type").unwrap_or("")
  self.require_key(issues, main, "Type")
  self.require_key(issues, main, "Name")
  for
    key in [
      "Terminal", "StartupNotify", "PrefersNonDefaultGPU", "SingleMainWindow", "DBusActivatable",
    ] {
    ignore(flag(group, key)) catch {
      Failure(message) => self.report(issues, main, key, message)
    }
  }
  self.check_localizations(issues)
  self.check_filters(issues)
  if kind != "Link" && group.contains("URL") {
    self.report(issues, main, "URL", "URL requires Type=Link")
  }
  match kind {
    "Application" => {
      let dbus = group.get("DBusActivatable") == Some("true")
      self.check_exec(issues, main, dbus)
      self.check_actions(issues, dbus)
    }
    "Link" | "Directory" => {
      if kind == "Link" {
        self.require_key(issues, main, "URL")
      }
      for
        key in [
          "Exec", "TryExec", "Path", "Terminal", "Actions", "DBusActivatable", "StartupNotify",
          "StartupWMClass", "PrefersNonDefaultGPU", "SingleMainWindow", "MimeType",
          "Categories", "Keywords",
        ] {
        if group.contains(key) {
          self.report(issues, main, key, "\{key} requires Type=Application")
        }
      }
      for name in self.groups.keys() {
        if name.has_prefix("Desktop Action ") {
          self.report(
            issues, name, "", "desktop actions require Type=Application",
          )
        }
      }
    }
    _ =>
      if !kind.trim().is_empty() {
        self.report(issues, main, "Type", "unsupported Type: \{kind}")
      }
  }
}
