///|
let usage =
  #|MoonDesktopEntry — inspect .desktop files without launching apps
  #|  check [--recursive] [--json] [--] PATH [PATH ...]
  #|  audit [--locale LL_CC]... [--desktop DESKTOP[:FALLBACK]]...
  #|        [--require-exact] [--require-visible] [--recursive] [--json] [--] PATH ...
  #|  show FILE [--locale LL_CC] [--desktop DESKTOP[:FALLBACK]]
  #|  preview FILE [--all] [--locale LL_CC] [--action NAME] [-- INPUT ...]
  #|  translations FILE LOCALE [--missing] [--require-exact]
  #|  set FILE KEY VALUE [--locale LL_CC] [--action NAME]
  #|  unset FILE KEY [--locale LL_CC] [--action NAME]
  #|Use - for FILE to read UTF-8 from stdin. In a batch, use it only once.
  #|check --json reports every path, including read errors. Failures exit 1.
  #|--recursive scans directories for .desktop and .directory files, skipping links.
  #|audit needs a locale or desktop. Repeat either option to compare targets.
  #|--require-visible fails if any requested session hides a valid entry.
  #|preview --all returns one argv per input for %f or %u, one argv otherwise.
  #|--missing lists fallback or blank fields. --require-exact exits 1 for either.
  #|Icons appear in the report. Only groups with localized icons require them.
  #|Display keys: Name, GenericName, Comment, Icon. Actions allow Name and Icon.
  #|set and unset write the updated document to stdout. They never launch Exec.

///|
priv struct Options {
  locale : String?
  desktop : String?
  action : String?
  all : Bool
  inputs : Array[String]
}

///|
fn parse_options(command : String, rest : ArrayView[String]) -> Options raise {
  let mut options = rest
  let mut locale = None
  let mut desktop = None
  let mut action = None
  let mut inputs = []
  let mut all = false
  while !options.is_empty() {
    if command == "preview" && options is ["--", .. tail] {
      inputs = tail.to_owned()
      break
    }
    if command == "preview" && !all && options is ["--all", .. tail] {
      all = true
      options = tail
      continue
    }
    guard options is [flag, value, .. tail] && !value.has_prefix("--") else {
      raise Failure("missing value for \{options[0]}")
    }
    match flag {
      "--locale" if locale is None => locale = Some(value)
      "--desktop" if command == "show" && desktop is None => {
        // Use the same session syntax as a single --desktop in audit.
        ignore(@desktop_entry.AuditPlan::new(desktops=[value]))
        desktop = Some(value)
      }
      "--action" if command != "show" && action is None => action = Some(value)
      _ => raise Failure("invalid or duplicate option: \{flag}")
    }
    options = tail
  }
  { locale, desktop, action, all, inputs, }
}

///|
async fn read_source(path : String) -> String {
  try {
    if path == "-" {
      @stdio.stdin.text.read_all()
    } else {
      // Opening a named pipe here would wait indefinitely for a writer and
      // prevent the rest of a batch from being checked. Use '-' for streams.
      guard @fs.kind(path) is Regular else {
        raise Failure("expected a regular file: \{path} (use - for stdin)")
      }
      @fs.read_text(path)
    }
  } catch {
    @io.MalformedText => raise Failure("invalid UTF-8 in \{path}")
    err => raise err
  }
}

///|
async fn dispatch(args : ArrayView[String]) -> Unit {
  match args {
    [] | ["--help"] | ["-h"] | ["help"] => println(usage)
    ["check" | "audit", .. rest] => run_batch(parse_batch(args[0], rest))
    ["translations", path, locale, .. flags] => {
      let mut missing = false
      let mut require_exact = false
      for flag in flags {
        match flag {
          "--missing" if !missing => missing = true
          "--require-exact" if !require_exact => require_exact = true
          _ => raise Failure("invalid or duplicate option: \{flag}")
        }
      }
      let entry = @desktop_entry.parse(read_source(path))
      let fields = @desktop_entry.translations(entry, locale)
      let gaps = fields.filter(field => field.is_gap(entry))
      let report = if missing { gaps } else { fields }
      println(ToJson::to_json(report).stringify(indent=2))
      if require_exact && !gaps.is_empty() {
        @env.exit(1)
      }
    }
    ["set" | "unset", path, key, .. rest] => {
      let (value, flags) = if args[0] == "set" {
        guard rest is [new_value, .. tail] else {
          raise Failure("set needs a value")
        }
        (Some(new_value), tail)
      } else {
        (None, rest)
      }
      let { locale, action, .. } = parse_options(args[0], flags)
      let result = @desktop_entry.edit_metadata(
        read_source(path),
        key,
        value,
        locale?,
        action?,
      )
      @stdio.stdout.text.write(result)
    }
    ["show" | "preview", path, .. rest] => {
      let { locale, desktop, action, all, inputs, } = parse_options(
        args[0],
        rest,
      )
      let entry = @desktop_entry.parse(read_source(path))
      let location = if path == "-" { "" } else { path }
      let output = if all {
        ToJson::to_json(
          @desktop_entry.preview_all(entry, location, inputs, locale?, action?),
        )
      } else if args[0] == "preview" {
        ToJson::to_json(
          @desktop_entry.preview(entry, location, inputs, locale?, action?),
        )
      } else {
        ToJson::to_json(@desktop_entry.inspect_entry(entry, locale?, desktop?))
      }
      println(output.stringify(indent=2))
    }
    _ => {
      @stdio.stderr.text.write(usage + "\n")
      @env.exit(2)
    }
  }
}

///|
/// Both the installed desktop-entry binary and the original cmd/main use this entry point.
pub async fn run() -> Unit {
  dispatch(@env.args()[1:]) catch {
    Failure(message) => {
      @stdio.stderr.text.write(message + "\n")
      @env.exit(1)
    }
    err => {
      @stdio.stderr.text.write("\{err}\n")
      @env.exit(1)
    }
  }
}
