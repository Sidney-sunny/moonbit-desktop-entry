///|
fn append_word(
  args : Array[String],
  token : Array[Char],
  quoted : Bool,
) -> Unit raise Failure {
  let word = String::from_array(token)
  if args.is_empty() && (word.is_empty() || word.contains_char('=')) {
    raise Failure("invalid executable")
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
    } else if ch == ' ' || ch == '\t' {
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
    } else if "'\\><~|&;$*?#()\r\n".contains_char(ch) || ch.to_int() == 96 {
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
fn expand_arg(
  word : String,
  name : String,
  path : String,
) -> String raise Failure {
  let out = StringBuilder()
  let mut code = false
  for ch in word {
    if code {
      match ch {
        '%' => out.write_string("%")
        'c' => out.write_string(name)
        'k' => out.write_string(path)
        'f' | 'F' | 'u' | 'U' | 'i' =>
          raise Failure("use %\{ch} as a separate argument")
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
  out.to_string()
}

///|
fn required(group : Map[String, String], key : String) -> String raise Failure {
  guard group.get(key) is Some(value) && !value.trim().is_empty() else {
    raise Failure("missing \{key}")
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
) -> Array[String] raise Failure {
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
        guard !seen_input else {
          raise Failure("use only one file or URL field code")
        }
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
  let group = entry.groups["Desktop Entry"]
  let issues = []
  entry.validate(issues)
  reject_errors(issues)
  {
    entry_type: group["Type"],
    name: localized(group, "Name", requested).unwrap_or(group["Name"]),
    comment: localized(group, "Comment", requested),
    generic_name: localized(group, "GenericName", requested),
    icon: localized(group, "Icon", requested),
    url: group.get("URL"),
    visibility: entry.menu(desktop),
    actions: entry.names("Actions").copy(),
    dbus: group.get("DBusActivatable") == Some("true"),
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
    raise Failure("only applications can preview Exec")
  }
  let main = entry.groups["Desktop Entry"]
  let group = match action {
    None => main
    Some(id) => {
      guard info.actions.contains(id) else {
        raise Failure("unknown action: \{id}")
      }
      entry.groups["Desktop Action " + id]
    }
  }
  let command = required(group, "Exec")
  // Like %c, %i refers to the application even for an action's Exec.
  expand(command, info.name, path, info.icon, inputs)
}
