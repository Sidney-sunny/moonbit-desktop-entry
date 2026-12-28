///|
fn append_word(
  args : Array[String],
  token : Array[Char],
  quoted : Bool,
) -> Unit raise Failure {
  let word = String::from_array(token)
  if args.is_empty() && (!executable_candidate(word) || word.contains_char('=')) {
    raise Failure("invalid executable")
  }
  if args.is_empty() && word.contains_char('/') && !word.has_prefix("/") {
    raise Failure("use an executable name or an absolute path")
  }
  // Keep %% intact for expand_arg, but reject substitutions before losing
  // the distinction between quoted and unquoted arguments.
  if (quoted || args.is_empty()) &&
    word.contains_char('%') &&
    word.replace_all(old="%%", new="").contains_char('%') {
    raise Failure(
      "field codes are not allowed in a quoted argument or executable",
    )
  }
  args.push(word)
}

///|
/// Tokenize after unescaping the desktop string, before expanding field codes.
/// This is not a shell: quoting an argument never evaluates its contents.
fn words(command : String) -> Array[String] raise Failure {
  let args = []
  let mut token : Array[Char] = []
  let mut quoted = false
  let mut escaped = false
  let mut closed = false
  for ch in command {
    if escaped {
      guard ch == '"' || ch == '\\' || ch == '$' || ch.to_int() == 96 else {
        raise Failure("invalid escape in Exec")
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
        raise Failure("unescaped reserved character inside quotes")
      } else {
        token.push(ch)
      }
    } else if ch == ' ' {
      if closed || !token.is_empty() {
        append_word(args, token, closed)
        token = []
        closed = false
      }
    } else if closed {
      raise Failure("quotes must wrap an entire argument")
    } else if ch == '"' {
      guard token.is_empty() else {
        raise Failure("quotes must start at an argument boundary")
      }
      quoted = true
    } else if "'\\><~|&;$*?#()\t\r\n".contains_char(ch) || ch.to_int() == 96 {
      raise Failure("reserved character in Exec argument")
    } else {
      token.push(ch)
    }
  }
  guard !quoted && !escaped else {
    raise Failure("unterminated quoted argument")
  }
  if closed || !token.is_empty() {
    append_word(args, token, closed)
  }
  guard !args.is_empty() else { raise Failure("missing executable") }
  args
}

///|
/// Keep the input placeholder separate from literal text. This prevents a
/// filename or a translated name containing a percent sign from being rescanned.
priv enum Argument {
  Text(String)
  Single(String, String)
  Multiple
}

///|
fn expand_arg(
  word : String,
  name : String,
  path : String,
) -> Argument? raise Failure {
  let out = StringBuilder()
  let mut prefix = None
  let mut code = false
  let mut removed = false
  for ch in word {
    if code {
      match ch {
        '%' => out.write_string("%")
        'c' => out.write_string(name)
        'k' => out.write_string(path)
        'f' | 'u' => {
          guard prefix is None else {
            raise Failure("use only one file or URL field code")
          }
          prefix = Some(out.to_string())
          out.reset()
        }
        'F' | 'U' | 'i' => raise Failure("use %\{ch} as a separate argument")
        'd' | 'D' | 'n' | 'N' | 'v' | 'm' => removed = true
        _ => raise Failure("unsupported Exec code %\{ch}")
      }
      code = false
    } else if ch == '%' {
      code = true
    } else {
      out.write_char(ch)
    }
  }
  guard !code else { raise Failure("trailing % in Exec") }
  match prefix {
    Some(before) => Some(Single(before, out.to_string()))
    None if removed && out.is_empty() => None
    None => Some(Text(out.to_string()))
  }
}

///|
fn prepare_args(
  command : String,
  name : String,
  path : String,
  icon : String?,
) -> Array[Argument] raise Failure {
  let result : Array[Argument] = []
  let mut seen_input = false
  for word in words(command) {
    let arg = match word {
      "%i" => {
        if icon is Some(value) && !value.is_empty() {
          result.push(Text("--icon"))
          result.push(Text(value))
        }
        continue
      }
      "%F" | "%U" => Multiple
      _ => {
        guard expand_arg(word, name, path) is Some(token) else { continue }
        token
      }
    }
    if arg is (Single(_, _) | Multiple) {
      guard !seen_input else {
        raise Failure("use only one file or URL field code")
      }
      seen_input = true
    }
    result.push(arg)
  }
  result
}

///|
fn render_args(
  args : Array[Argument],
  inputs : ArrayView[String],
) -> Array[String] {
  let result = []
  for arg in args {
    match arg {
      Text(value) => result.push(value)
      Multiple => result.append(inputs)
      Single(before, after) =>
        if inputs is [first, ..] {
          result.push(before + first + after)
        } else if !before.is_empty() || !after.is_empty() {
          result.push(before + after)
        }
    }
  }
  result
}

///|
#derive(ToJson)
pub struct Summary {
  entry_type : String
  name : String
  generic_name : String?
  icon : String?
  url : String?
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
  let issues = []
  entry.validate(issues)
  reject_errors(issues)
  let group = entry.groups["Desktop Entry"]
  let aliases = entry.spellings.get("Desktop Entry")
  fn display(key : String) -> String? {
    let (selected, _) = selected_key(group, key, requested, aliases)
    group.get(selected)
  }
  {
    entry_type: group["Type"],
    name: display("Name").unwrap_or(group["Name"]),
    comment: display("Comment"),
    generic_name: display("GenericName"),
    icon: display("Icon"),
    url: group.get("URL"),
    visibility: entry.menu(desktop),
    actions: entry.names("Actions").copy(),
    dbus: group.get("DBusActivatable") == Some("true"),
  }
}

///|
fn prepare_preview(
  entry : Entry,
  path : String,
  locale : String,
  action : String?,
) -> Array[Argument] raise {
  let info = inspect_entry(entry, locale~)
  guard info.entry_type == "Application" else {
    raise Failure("only applications can preview Exec")
  }
  let group = match action {
    None => "Desktop Entry"
    Some(id) => {
      guard info.actions.contains(id) else {
        raise Failure("unknown action: \{id}")
      }
      "Desktop Action " + id
    }
  }
  guard entry.groups[group].get("Exec") is Some(command) else {
    raise Failure("[\{group}] missing Exec (D-Bus activation only)")
  }
  // Like %c, %i refers to the application even for an action's Exec.
  prepare_args(command, info.name, path, info.icon)
}

///|
/// Preview one invocation. Single-file and single-URL placeholders take
/// only the first input. No files or applications are opened.
pub fn preview(
  entry : Entry,
  path : String,
  inputs : Array[String],
  locale~ : String = "C",
  action? : String,
) -> Array[String] raise {
  render_args(prepare_preview(entry, path, locale, action), inputs)
}

///|
/// Preview one invocation per input for %f or %u. All other commands,
/// including launches without inputs, yield exactly one argument array.
pub fn preview_all(
  entry : Entry,
  path : String,
  inputs : Array[String],
  locale~ : String = "C",
  action? : String,
) -> Array[Array[String]] raise {
  let args = prepare_preview(entry, path, locale, action)
  if !inputs.is_empty() && args.any(arg => arg is Single(_, _)) {
    inputs.map(input => render_args(args, [input]))
  } else {
    [render_args(args, inputs)]
  }
}
