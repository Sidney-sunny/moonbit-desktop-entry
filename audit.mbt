///|
/// Reuse the same validated locales, desktop sessions and CI policy across files.
struct AuditPlan {
  languages : Array[String]
  sessions : Array[String]
  require_exact : Bool
  require_visible : Bool
}

///|
/// Encoding suffixes are ignored. Each desktop argument describes one
/// session and may contain an ordered colon-separated list of names.
pub fn AuditPlan::new(
  locales~ : Array[String] = [],
  desktops~ : Array[String] = [],
  require_exact~ : Bool = false,
  require_visible~ : Bool = false,
) -> AuditPlan raise Failure {
  if require_exact && locales.is_empty() {
    raise Failure("require-exact needs at least one locale")
  }
  if require_visible && desktops.is_empty() {
    raise Failure("require-visible needs at least one desktop")
  }
  guard !locales.is_empty() || !desktops.is_empty() else {
    raise Failure("audit needs at least one locale or desktop")
  }
  let languages = []
  for locale in locales {
    let language = locale_key(locale)
    guard !languages.contains(language) else {
      raise Failure("duplicate locale: \{language}")
    }
    languages.push(language)
  }
  let sessions = []
  for desktop in desktops {
    for name in desktop.split(":") {
      guard !name.is_empty() &&
        !name.any(c => c == ';' || c.is_whitespace() || c.is_control()) else {
        raise Failure("invalid desktop session: \{desktop}")
      }
    }
    guard !sessions.contains(desktop) else {
      raise Failure("duplicate desktop session: \{desktop}")
    }
    sessions.push(desktop)
  }
  { languages, sessions, require_exact, require_visible, }
}

///|
/// The line points to the selected value, not the absent translation.
/// The reason is "blank", "fallback" (another locale), or "default".
#derive(ToJson)
pub struct TranslationGap {
  group : String
  target : String
  selected : String
  line : Int32
  reason : String
  value : String
}

///|
/// Exact, nonblank translations out of all translatable fields.
/// Icons shared across all languages are excluded from both counts.
#derive(ToJson)
pub struct LocaleCoverage {
  locale : String
  name : String
  exact : Int32
  total : Int32
  gaps : Array[TranslationGap]
}

///|
fn Entry::coverage(self : Entry, locale : String) -> LocaleCoverage {
  let fields = self.display_fields(locale)
  let gaps = []
  let mut total = 0
  for field in fields {
    if field.shared_icon(self) {
      continue
    }
    total += 1
    guard field.gap_reason() is Some(reason) else { continue }
    gaps.push(TranslationGap::{
      group: field.group,
      target: "\{field.key}[\{locale}]",
      selected: field.selected,
      line: self.lines[(field.group, field.selected)],
      reason,
      value: field.value,
    })
  }
  // Every validated entry has a main Name, the first display field.
  { locale, name: fields[0].value, exact: total - gaps.length(), total, gaps, }
}

///|
/// One menu decision per requested session.
#derive(ToJson)
pub struct DesktopCheck {
  desktop : String
  visible : Bool
  reason : String
  matched_desktop : String?
}

///|
/// Invalid documents have diagnostics and no speculative menu or language results.
#derive(ToJson)
pub struct AuditReport {
  ok : Bool
  errors : Array[Diagnostic]
  locales : Array[LocaleCoverage]
  desktops : Array[DesktopCheck]
}

///|
/// Parse and validate a single source once. Policy failures retain all results.
pub fn AuditPlan::inspect(self : AuditPlan, source : String) -> AuditReport {
  let (entry, errors) = validate_source(source)
  if !errors.is_empty() {
    return { ok: false, errors, locales: [], desktops: [], }
  }
  let locales = self.languages.map(locale => entry.coverage(locale))
  let desktops = self.sessions.map(desktop => {
    let decision = entry.menu(desktop)
    DesktopCheck::{
      desktop,
      visible: decision.visible,
      reason: decision.reason,
      matched_desktop: decision.matched_desktop,
    }
  })
  let ok = (!self.require_exact || locales.all(row => row.gaps.is_empty())) &&
    (!self.require_visible || desktops.all(row => row.visible))
  { ok, errors, locales, desktops, }
}
