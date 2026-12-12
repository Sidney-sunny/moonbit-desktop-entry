///|
let usage =
  #|MoonDesktopEntry — inspect .desktop files without launching apps
  #|  check FILE
  #|  show FILE [--locale LL_CC] [--desktop DESKTOP[:FALLBACK]]
  #|  preview FILE [--locale LL_CC] [--action NAME] [-- INPUT ...]
  #|  translations FILE LOCALE
  #|  set FILE KEY VALUE [--locale LL_CC] [--action NAME]
  #|  unset FILE KEY [--locale LL_CC] [--action NAME]
  #|Display keys: Name, GenericName, Comment, Icon. Actions allow Name and Icon.
  #|set and unset write the updated document to stdout. They never launch Exec.

///|
async fn run(args : ArrayView[String]) -> Unit {
  match args {
    [] | ["--help"] | ["-h"] | ["help"] => println(usage)
    ["check", path] => {
      ignore(
        @desktop_entry.inspect_entry(@desktop_entry.parse(@fs.read_text(path))),
      )
      println("OK")
    }
    ["translations", path, locale] => {
      let entry = @desktop_entry.parse(@fs.read_text(path))
      println(
        ToJson::to_json(@desktop_entry.translations(entry, locale)).stringify(
          indent=2,
        ),
      )
    }
    ["set" | "unset", path, key, .. rest] => {
      let mut options = rest
      let mut locale = None
      let mut action = None
      let value = if args[0] == "set" {
        guard options is [new_value, .. tail] else { fail("set needs a value") }
        options = tail
        Some(new_value)
      } else {
        None
      }
      while !options.is_empty() {
        match options {
          ["--action", id, .. tail] if action is None => {
            action = Some(id)
            options = tail
          }
          ["--locale", ll, .. tail] if locale is None => {
            locale = Some(ll)
            options = tail
          }
          _ => fail("invalid or duplicate option: \{options[0]}")
        }
      }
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
      let preview = args[0] == "preview"
      let mut options = rest
      let mut locale = "C"
      let mut desktop = ""
      let mut action = None
      let mut inputs = []
      while !options.is_empty() {
        match options {
          ["--locale", value, .. tail] => {
            locale = value
            options = tail
          }
          ["--desktop", value, .. tail] if !preview => {
            desktop = value
            options = tail
          }
          ["--action", value, .. tail] if preview => {
            action = Some(value)
            options = tail
          }
          ["--", .. tail] if preview => {
            inputs = tail.to_owned()
            break
          }
          _ => fail("invalid or incomplete option: \{options[0]}")
        }
      }
      let entry = @desktop_entry.parse(@fs.read_text(path))
      let output = if preview {
        ToJson::to_json(
          @desktop_entry.preview(entry, path, inputs, locale~, action?),
        )
      } else {
        ToJson::to_json(@desktop_entry.inspect_entry(entry, locale~, desktop~))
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
    err => {
      @stdio.stderr.text.write("\{err}\n")
      @env.exit(1)
    }
  }
}
