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
  if blank(self.groups[group].get(key).unwrap_or("")) {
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
  if command is Some(value) && !blank(value) {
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
/// Standard key types determine whether a locale suffix or an escaped list
/// separator is meaningful. Vendor-defined fields may have their own grammar.
priv enum FieldKind {
  Scalar
  Localized
  ListField
  LocalizedList
  Extension
}

///|
fn base_key(key : String) -> String {
  match key.split_once("[") {
    Some((name, _)) => name.to_owned()
    None => key
  }
}

///|
fn field_kind(base : String) -> FieldKind {
  match base {
    "Name" | "Comment" | "GenericName" | "Icon" => Localized
    "Keywords" => LocalizedList
    "OnlyShowIn"
    | "NotShowIn"
    | "Actions"
    | "MimeType"
    | "Categories"
    | "Implements" => ListField
    "Type"
    | "Version"
    | "NoDisplay"
    | "Hidden"
    | "DBusActivatable"
    | "TryExec"
    | "Exec"
    | "Path"
    | "Terminal"
    | "StartupNotify"
    | "StartupWMClass"
    | "URL"
    | "PrefersNonDefaultGPU"
    | "SingleMainWindow" => Scalar
    _ => Extension
  }
}

///|
fn standard_group(name : String) -> Bool {
  name == "Desktop Entry" || name.has_prefix("Desktop Action ")
}

///|
fn Entry::check_fields(self : Entry, issues : Array[Diagnostic]) -> Unit {
  for name, group in self.groups {
    if name == "Desktop Action" {
      self.report(issues, name, "", "missing action identifier")
      continue
    }
    guard standard_group(name) else { continue }
    for key in group.keys() {
      let base = base_key(key)
      let kind = field_kind(base)
      if kind is Extension {
        continue
      }
      if base != key && kind is (Scalar | ListField) {
        self.report(issues, name, key, "\{base} cannot be localized")
        continue
      }
      if name != "Desktop Entry" && !(base is ("Name" | "Icon" | "Exec")) {
        self.report(issues, name, key, "\{base} is not an action key")
      }
    }
  }
}

///|
/// Check syntax only. No URL is fetched and no local path is opened.
fn valid_link_target(value : String) -> Bool {
  let target = @url.parse(value[:]) catch { _ => return false }
  guard target.scheme is Some(scheme) && value.length() > scheme.length() + 1 else {
    return false
  }
  match scheme {
    "http" | "https" => target.host is Some(host) && !host.is_empty()
    _ => true
  }
}

///|
/// Reject definite directory references without testing PATH on the build host.
fn executable_candidate(path : String) -> Bool {
  !blank(path) &&
  path != "." &&
  path != ".." &&
  !path.has_suffix("/") &&
  !path.has_suffix("/.") &&
  !path.has_suffix("/..")
}

///|
/// Desktop Entry section 9 uses D-Bus interface names, not bus names.
/// Valid names are ASCII, so the byte and code unit limits coincide.
fn valid_interface(name : String) -> Bool {
  guard name.length() <= 255 && name.contains_char('.') else { return false }
  for part in name.split(".") {
    guard part is [first, .. tail] &&
      (first.is_ascii_alphabetic() || first == '_') &&
      tail.all(c => c.is_ascii_alphabetic() || c.is_ascii_digit() || c == '_') else {
      return false
    }
  }
  true
}

///|
/// Require two nonempty MIME tokens. Leave registry membership to the packager.
fn valid_mime_type(item : String) -> Bool {
  fn token(s : StringView) -> Bool {
    !s.is_empty() &&
    s.all(c => c > ' ' && c <= '~' && !"()<>@,;:\\\"/[]?=".contains_char(c))
  }
  item.split_once("/") is Some((kind, subtype)) && token(kind) && token(subtype)
}

///|
fn Entry::validate(self : Entry, issues : Array[Diagnostic]) -> Unit {
  let main = "Desktop Entry"
  guard self.groups.get(main) is Some(group) else {
    self.report(issues, main, "", "missing [Desktop Entry]")
    return
  }
  let kind = group.get("Type").unwrap_or("")
  self.require_key(issues, main, "Type")
  self.require_key(issues, main, "Name")
  if group.get("Version") is Some(version) &&
    (
      !version.contains_char('.') ||
      version
      .split(".")
      .any(part => part.is_empty() || !part.all(c => c.is_ascii_digit()))
    ) {
    self.report(
      issues, main, "Version", "expected a dotted numeric specification version",
    )
  }
  for
    key in [
      "Terminal", "StartupNotify", "PrefersNonDefaultGPU", "SingleMainWindow", "DBusActivatable",
    ] {
    ignore(flag(group, key)) catch {
      Failure(message) => self.report(issues, main, key, message)
    }
  }
  self.check_fields(issues)
  self.check_filters(issues)
  if self.names("Implements").any(id => !valid_interface(id)) {
    self.report(issues, main, "Implements", "invalid D-Bus interface name")
  }
  if kind != "Link" && group.contains("URL") {
    self.report(issues, main, "URL", "URL requires Type=Link")
  }
  match kind {
    "Application" => {
      if group.get("TryExec") is Some(path) && !executable_candidate(path) {
        self.report(
          issues, main, "TryExec", "expected an executable file name or path",
        )
      }
      if self.names("MimeType").any(item => !valid_mime_type(item)) {
        self.report(issues, main, "MimeType", "expected MIME type/subtype")
      }
      if self.names("Categories").any(blank) {
        self.report(issues, main, "Categories", "empty category")
      }
      let dbus = group.get("DBusActivatable") == Some("true")
      self.check_exec(issues, main, dbus)
      self.check_actions(issues, dbus)
    }
    "Link" | "Directory" => {
      if kind == "Link" {
        self.require_key(issues, main, "URL")
        if group.get("URL") is Some(url) &&
          !blank(url) &&
          !valid_link_target(url) {
          self.report(issues, main, "URL", "invalid link target")
        }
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
      if !blank(kind) {
        self.report(issues, main, "Type", "unsupported Type: \{kind}")
      }
  }
}
