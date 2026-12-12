///|
let usage =
  #|MoonDesktopEntry — inspect .desktop files without launching apps
  #|  check FILE
  #|  show FILE [--locale LL_CC] [--desktop DESKTOP[:FALLBACK]]
  #|  preview FILE [--locale LL_CC] [--action NAME] [-- INPUT ...]
  #|The arguments after -- are passed through as data. Output is JSON.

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
