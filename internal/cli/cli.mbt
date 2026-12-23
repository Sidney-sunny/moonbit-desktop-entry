///|
let usage =
  #|MoonDesktopEntry — inspect .desktop files without launching apps
  #|  check [--json] [--] FILE [FILE ...]
  #|  show FILE [--locale LL_CC] [--desktop DESKTOP[:FALLBACK]]
  #|  preview FILE [--all] [--locale LL_CC] [--action NAME] [-- INPUT ...]
  #|  translations FILE LOCALE [--missing] [--require-exact]
  #|  set FILE KEY VALUE [--locale LL_CC] [--action NAME]
  #|  unset FILE KEY [--locale LL_CC] [--action NAME]
  #|Use - for FILE to read UTF-8 from stdin. In a batch, use it only once.
  #|check --json reports every path, including read errors. Failures exit 1.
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
      "--desktop" if command == "show" && desktop is None =>
        desktop = Some(value)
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
      @fs.read_text(path)
    }
  } catch {
    @io.MalformedText => raise Failure("invalid UTF-8 in \{path}")
    err => raise err
  }
}

///|
#derive(ToJson)
priv struct FileReport {
  path : String
  ok : Bool
  errors : Array[@desktop_entry.Diagnostic]
}

///|
/// Check all inputs so packaging jobs see every failing path in a single run.
async fn check_files(paths : ArrayView[String], json~ : Bool) -> Unit {
  let mut failed = false
  let reports : Array[FileReport] = []
  let mut used_stdin = false
  for path in paths {
    let errors = try {
      if path == "-" {
        guard !used_stdin else { raise Failure("stdin can only be read once") }
        used_stdin = true
      }
      @desktop_entry.diagnose(read_source(path))
    } catch {
      Failure(message) => [{ line: None, group: None, key: None, message, }]
      err => [{ line: None, group: None, key: None, message: "\{err}", }]
    }
    let ok = errors.is_empty()
    if !ok {
      failed = true
    }
    if json {
      reports.push({ path, ok, errors, })
    } else {
      for error in errors {
        @stdio.stderr.text.write("\{path}: \{error}\n")
      }
    }
  }
  if json {
    println(ToJson::to_json(reports).stringify(indent=2))
  } else if !failed {
    println("OK")
  }
  if failed {
    @env.exit(1)
  }
}

///|
async fn dispatch(args : ArrayView[String]) -> Unit {
  match args {
    [] | ["--help"] | ["-h"] | ["help"] => println(usage)
    ["check", .. rest] => {
      let (json, paths) = match rest {
        ["--json", .. tail] => (true, tail)
        _ => (false, rest)
      }
      let paths = match paths {
        ["--", .. tail] => tail
        _ => {
          for path in paths {
            if path.has_prefix("--") {
              raise Failure("invalid option \{path} (use -- before file names)")
            }
          }
          paths
        }
      }
      guard !paths.is_empty() else { raise Failure("check needs a file") }
      check_files(paths, json~)
    }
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
      let gaps = fields.filter(field => {
        // A shared icon needs no translation. Once a group provides a
        // localized variant, check its fallback and blank values like text.
        if field.key == "Icon" &&
          !entry.groups[field.group].keys().any(key => key.has_prefix("Icon[")) {
          return false
        }
        !field.exact || field.value.trim().is_empty()
      })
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
