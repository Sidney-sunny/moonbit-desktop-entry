///|
let usage =
  #|MoonDesktopEntry — inspect .desktop files without launching apps
  #|  check [--json] FILE [FILE ...]
  #|  show FILE [--locale LL_CC] [--desktop DESKTOP[:FALLBACK]]
  #|  preview FILE [--locale LL_CC] [--action NAME] [-- INPUT ...]
  #|  translations FILE LOCALE
  #|  set FILE KEY VALUE [--locale LL_CC] [--action NAME]
  #|  unset FILE KEY [--locale LL_CC] [--action NAME]
  #|Display keys: Name, GenericName, Comment, Icon. Actions allow Name and Icon.
  #|set and unset write the updated document to stdout. They never launch Exec.

///|
priv struct Options {
  locale : String?
  desktop : String?
  action : String?
  inputs : Array[String]
}

///|
fn parse_options(command : String, rest : ArrayView[String]) -> Options raise {
  let mut options = rest
  let mut locale = None
  let mut desktop = None
  let mut action = None
  let mut inputs = []
  while !options.is_empty() {
    if command == "preview" && options is ["--", .. tail] {
      inputs = tail.to_owned()
      break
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
  { locale, desktop, action, inputs, }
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
  for path in paths {
    let errors = @desktop_entry.diagnose(@fs.read_text(path)) catch {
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
async fn run(args : ArrayView[String]) -> Unit {
  match args {
    [] | ["--help"] | ["-h"] | ["help"] => println(usage)
    ["check", "--json", _, ..] => check_files(args[2:], json=true)
    ["check", path, ..] if path != "--json" => check_files(args[1:], json=false)
    ["translations", path, locale] => {
      let entry = @desktop_entry.parse(@fs.read_text(path))
      println(
        ToJson::to_json(@desktop_entry.translations(entry, locale)).stringify(
          indent=2,
        ),
      )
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
        @fs.read_text(path),
        key,
        value,
        locale?,
        action?,
      )
      @stdio.stdout.text.write(result)
    }
    ["show" | "preview", path, .. rest] => {
      let { locale, desktop, action, inputs, } = parse_options(args[0], rest)
      let entry = @desktop_entry.parse(@fs.read_text(path))
      let output = if args[0] == "preview" {
        ToJson::to_json(
          @desktop_entry.preview(entry, path, inputs, locale?, action?),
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
async fn main {
  run(@env.args()[1:]) catch {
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
