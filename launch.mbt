///|
fn append_word(
  args : Array[String],
  token : Array[Char],
  quoted : Bool,
) -> Unit raise {
  let word = String::from_array(token)
  if args.is_empty() && (word.is_empty() || word.contains_char('=')) {
    fail("invalid executable")
  }
  // Keep %% intact for expand_arg, but reject substitutions before losing
  // the distinction between quoted and unquoted arguments.
  if (quoted || args.is_empty()) &&
    word.contains_char('%') &&
    word.replace_all(old="%%", new="").contains_char('%') {
    fail("field codes are not allowed in a quoted argument or executable")
  }
  args.push(word)
}

///|
/// Tokenize after unescaping the desktop string, before expanding field codes.
/// This is not a shell: quoting an argument never evaluates its contents.
fn words(command : String) -> Array[String] raise {
  let args = []
  let mut token : Array[Char] = []
  let mut quoted = false
  let mut escaped = false
  let mut closed = false
  for ch in command {
    if escaped {
      guard ch == '"' || ch == '\\' || ch == '$' || ch.to_int() == 96 else {
        fail("invalid escape in Exec")
      }
      token.push(ch)
      escaped = false
    } else if quoted {
      if ch == '"' {
        quoted = false
        closed = true
      } else if ch == '\\' {
        escaped = true
      } else if ch == '$' || ch.to_int() == 96 {
        fail("unescaped reserved character inside quotes")
      } else {
        token.push(ch)
      }
    } else if ch == ' ' || ch == '\t' {
      if closed || !token.is_empty() {
        append_word(args, token, closed)
        token = []
        closed = false
      }
    } else if closed {
      fail("quotes must wrap an entire argument")
    } else if ch == '"' {
      guard token.is_empty() else {
        fail("quotes must start at an argument boundary")
      }
      quoted = true
    } else if "'\\><~|&;$*?#()\r\n".contains_char(ch) || ch.to_int() == 96 {
      fail("reserved character in Exec argument")
    } else {
      token.push(ch)
    }
  }
  guard !quoted && !escaped else { fail("unterminated quoted argument") }
  if closed || !token.is_empty() {
    append_word(args, token, closed)
  }
  guard !args.is_empty() else { fail("missing executable") }
  args
}

///|
fn expand_arg(word : String, name : String, path : String) -> String raise {
  let out = StringBuilder()
  let mut code = false
  for ch in word {
    if code {
      match ch {
        '%' => out.write_string("%")
        'c' => out.write_string(name)
        'k' => out.write_string(path)
        'f' | 'F' | 'u' | 'U' | 'i' => fail("use %\{ch} as a separate argument")
        _ => fail("unsupported Exec code %\{ch}")
      }
      code = false
    } else if ch == '%' {
      code = true
    } else {
      out.write_char(ch)
    }
  }
  guard !code else { fail("trailing % in Exec") }
  out.to_string()
}

///|
fn required(group : Map[String, String], key : String) -> String raise {
  guard group.get(key) is Some(value) && !value.trim().is_empty() else {
    fail("missing \{key}")
  }
  value
}

///|
fn expand(
  command : String,
  name : String,
  path : String,
  icon : String?,
  inputs : Array[String],
) -> Array[String] raise {
  let result = []
  let mut seen_input = false
  for arg in words(command) {
    match arg {
      "%i" =>
        if icon is Some(value) && value != "" {
          result.push("--icon")
          result.push(value)
        }
      "%f" | "%u" | "%F" | "%U" => {
        guard !seen_input else { fail("use only one file or URL field code") }
        seen_input = true
        if arg == "%F" || arg == "%U" {
          for input in inputs {
            result.push(input)
          }
        } else if !inputs.is_empty() {
          result.push(inputs[0])
        }
      }
      _ => result.push(expand_arg(arg, name, path))
    }
  }
  result
}

///|
#derive(ToJson)
pub struct Summary {
  entry_type : String
  name : String
  comment : String?
  visibility : Visibility
  actions : Array[String]
  dbus : Bool
}

///|
pub fn inspect_entry(
  entry : Entry,
  locale~ : String = "C",
  desktop~ : String = "",
) -> Summary raise {
  let requested = locale_key(locale)
  let group = entry.groups["Desktop Entry"]
  let kind = required(group, "Type")
  let name = required(group, "Name")
  if kind != "Link" && group.contains("URL") {
    fail("URL requires Type=Link")
  }
  if kind == "Link" || kind == "Directory" {
    for
      key in [
        "Exec", "TryExec", "Path", "Terminal", "Actions", "DBusActivatable", "StartupNotify",
        "StartupWMClass", "PrefersNonDefaultGPU", "SingleMainWindow",
      ] {
      if group.contains(key) {
        fail("\{key} requires Type=Application")
      }
    }
  }
  let dbus = flag(group, "DBusActivatable")
  for
    key in [
      "Terminal", "NoDisplay", "Hidden", "StartupNotify", "PrefersNonDefaultGPU",
      "SingleMainWindow",
    ] {
    ignore(flag(group, key))
  }
  let actions = names(group, "Actions")
  let seen = Map([])
  match kind {
    "Application" => {
      if !dbus || group.contains("Exec") {
        ignore(
          expand(
            required(group, "Exec"),
            name,
            "file.desktop",
            group.get("Icon"),
            [],
          ),
        )
      }
      for action in actions {
        guard !seen.contains(action) else {
          fail("duplicate action: \{action}")
        }
        seen[action] = true
        guard entry.groups.get("Desktop Action " + action) is Some(sub) else {
          fail("missing action group for \{action}")
        }
        ignore(required(sub, "Name"))
        if !dbus || sub.contains("Exec") {
          ignore(
            expand(
              required(sub, "Exec"),
              name,
              "file.desktop",
              group.get("Icon"),
              [],
            ),
          )
        }
      }
    }
    "Link" => ignore(required(group, "URL"))
    "Directory" => ()
    _ => fail("unsupported Type: \{kind}")
  }
  {
    entry_type: kind,
    name: localized(group, "Name", requested).unwrap_or(name),
    comment: localized(group, "Comment", requested),
    visibility: visibility(entry, desktop),
    actions,
    dbus,
  }
}

///|
/// Return the exact argument array for a launch preview. Never execute it.
pub fn preview(
  entry : Entry,
  path : String,
  inputs : Array[String],
  locale~ : String = "C",
  action? : String,
) -> Array[String] raise {
  let info = inspect_entry(entry, locale~)
  guard info.entry_type == "Application" else {
    fail("only applications can preview Exec")
  }
  let main = entry.groups["Desktop Entry"]
  let group = match action {
    None => main
    Some(id) => {
      guard info.actions.contains(id) else { fail("unknown action: \{id}") }
      entry.groups["Desktop Action " + id]
    }
  }
  let command = required(group, "Exec")
  // Like %c, %i refers to the application even for an action's Exec.
  expand(command, info.name, path, localized(main, "Icon", locale), inputs)
}
