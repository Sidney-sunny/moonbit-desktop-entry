///|
test "localized arguments, icon and percent expansion are literal" {
  let input =
    #|[Desktop Entry]
    #|Type=Application
    #|Name=Example
    #|Name[zh]=示例
    #|Icon=paint
    #|Exec="/opt/My App/run" %i --title=%c %k 80%% %F
    #|Actions=New;
    #|
    #|[Desktop Action New]
    #|Name=New file
    #|Exec=app --new %f
  let entry = @desktop_entry.parse(input)
  let args = @desktop_entry.preview(
    entry,
    "/tmp/app.desktop",
    ["a b", "%c"],
    locale="zh_CN",
  )
  assert_eq(args, [
    "/opt/My App/run", "--icon", "paint", "--title=示例", "/tmp/app.desktop", "80%",
    "a b", "%c",
  ])
  assert_eq(@desktop_entry.preview(entry, "a", ["one", "two"], action="New"), [
    "app", "--new", "one",
  ])
}

///|
test "icon expansion follows the application locale even for action commands" {
  let input =
    #|[Desktop Entry]
    #|Type=Application
    #|Name=Studio
    #|Icon=studio
    #|Icon[fr]=studio-fr
    #|Icon[fr_CA]=studio-ca
    #|Icon[de]=
    #|Exec=studio %i
    #|Actions=Open;
    #|[Desktop Action Open]
    #|Name=Open
    #|Icon=folder
    #|Exec=studio %i --open
  let entry = @desktop_entry.parse(input)
  assert_eq(@desktop_entry.preview(entry, "f", [], locale="fr_CA.UTF-8"), [
    "studio", "--icon", "studio-ca",
  ])
  assert_eq(
    @desktop_entry.preview(entry, "f", [], locale="fr_BE", action="Open"),
    ["studio", "--icon", "studio-fr", "--open"],
  )
  assert_eq(@desktop_entry.preview(entry, "f", [], locale="de"), ["studio"])
  assert_eq(@desktop_entry.preview(entry, "f", [], locale="en"), [
    "studio", "--icon", "studio",
  ])
}

///|
test "missing keys and invalid expansion codes" {
  for
    field in [
      "Exec=app %Z", "Exec=app %F %u", "Exec=app x%F", "Exec=app \"abc", "Exec=run & other",
      "Exec=app\nActions=New;", "Terminal=maybe",
    ] {
    let entry = @desktop_entry.parse(
      "[Desktop Entry]\nType=Application\nName=App\n" + field,
    )
    assert_true(
      (Some(@desktop_entry.inspect_entry(entry)) catch { _ => None }) is None,
    )
  }
}

///|
test "quoted arguments reject substitutions but preserve escaped percent signs" {
  let source = "[Desktop Entry]\nType=Application\nName=Viewer\nExec="
  for
    command in [
      "run \"%F\"", "run \"Title: %c\" x", "run \"%%%k\"", "run \"%i\"", "%c arg",
    ] {
    let entry = @desktop_entry.parse(source + command)
    assert_true(
      (Some(@desktop_entry.preview(entry, "f", [])) catch { _ => None }) is None,
    )
  }
  let entry = @desktop_entry.parse(
    source + "\"/opt/100%% App\" \"\" \"%%c 90%%\" %c",
  )
  assert_eq(@desktop_entry.preview(entry, "f", []), [
    "/opt/100% App", "", "%c 90%", "Viewer",
  ])
}

///|
test "D-Bus activation, links and directories" {
  for
    extra in [
      "Type=Link\nURL=https://example.org", "Type=Directory", "Type=Application\nDBusActivatable=true",
    ] {
    let entry = @desktop_entry.parse("[Desktop Entry]\nName=App\n" + extra)
    assert_eq(@desktop_entry.inspect_entry(entry).name, "App")
    assert_true(
      (Some(@desktop_entry.preview(entry, "a", [])) catch { _ => None }) is None,
    )
  }
}

///|
test "launch settings and link targets must match the entry type" {
  for
    fields in [
      "Type=Directory\nExec=app", "Type=Directory\nActions=New;", "Type=Link\nURL=https://example.org\nTerminal=false",
      "Type=Application\nExec=app\nURL=https://example.org", "Type=Link",
    ] {
    let entry = @desktop_entry.parse("[Desktop Entry]\nName=Test\n" + fields)
    assert_true(
      (Some(@desktop_entry.inspect_entry(entry)) catch { _ => None }) is None,
    )
  }
}

///|
test "optional application hints use strict boolean values" {
  let app = "[Desktop Entry]\nName=Test\nType=Application\nExec=run\n"
  for key in ["StartupNotify", "PrefersNonDefaultGPU", "SingleMainWindow"] {
    for value in ["true", "false"] {
      let entry = @desktop_entry.parse(app + key + "=" + value)
      assert_eq(@desktop_entry.inspect_entry(entry).name, "Test")
    }
    let entry = @desktop_entry.parse(app + key + "=1")
    assert_true(
      (Some(@desktop_entry.inspect_entry(entry)) catch { _ => None }) is None,
    )
  }
}

///|
test "single-file fields inside arguments preserve boundaries and expand only once" {
  let entry = @desktop_entry.parse(
    "[Desktop Entry]\nType=Application\nName=App %F\nExec=draw --input=%f:%c %%u %k",
  )
  let inputs = ["my art.svg", "图纸 %k.svg", ""]
  let calls = @desktop_entry.preview_all(entry, "path %u", inputs)
  assert_eq(calls.length(), 3)
  for i, input in inputs {
    assert_eq(calls[i], ["draw", "--input=\{input}:App %F", "%u", "path %u"])
  }
  assert_eq(@desktop_entry.preview(entry, "path %u", inputs), calls[0])
  assert_eq(@desktop_entry.preview(entry, "app", []), [
    "draw", "--input=:App %F", "%u", "app",
  ])
}

///|
test "preview all splits action URLs but keeps lists together" {
  let entry = @desktop_entry.parse(
    "[Desktop Entry]\nType=Application\nName=App\nExec=app %U\nActions=Open;\n[Desktop Action Open]\nName=Open\nExec=app %u --open",
  )
  let urls = ["file:///two%20words", "https://example.org/?q=%c"]
  let main = @desktop_entry.preview_all(entry, "f", urls)
  assert_eq(main.length(), 1)
  assert_eq(main[0], ["app", urls[0], urls[1]])
  let action = @desktop_entry.preview_all(entry, "f", urls, action="Open")
  assert_eq(action.length(), 2)
  assert_eq(action[0], ["app", urls[0], "--open"])
  assert_eq(action[1], ["app", urls[1], "--open"])
  let no_input = @desktop_entry.preview_all(entry, "f", [], action="Open")
  assert_eq(no_input.length(), 1)
  assert_eq(no_input[0], ["app", "--open"])
}

///|
test "deprecated fields are removed without losing a quoted empty argument" {
  let entry = @desktop_entry.parse(
    "[Desktop Entry]\nType=Application\nName=App\nExec=app %d %D %n %N %v %m \"\" left%vright %%f",
  )
  let calls = @desktop_entry.preview_all(entry, "", ["a", "b"])
  assert_eq(calls.length(), 1)
  assert_eq(calls[0], ["app", "", "leftright", "%f"])
}

///|
test "embedded fields share the one-input rule with standalone fields" {
  for arg in ["--one=%f %U", "%f%u", "%U x%u", "a%F", "%Utail", "a%i", "a%"] {
    let input = "[Desktop Entry]\nType=Application\nName=App\nExec=draw " + arg
    let issues = @desktop_entry.diagnose(input)
    assert_eq(issues.length(), 1)
    assert_true(issues[0].key == Some("Exec"))
  }
}

///|
test "directories and dot segments never identify an executable" {
  let base = "[Desktop Entry]\nType=Application\nName=App\n"
  for name in ["/", "/opt/bin/", ".", "..", "/tmp/.", "/tmp/.."] {
    let issues = @desktop_entry.diagnose(base + "Exec=" + name + " --flag")
    assert_eq(issues.length(), 1)
    assert_eq(issues[0].key, Some("Exec"))
    let probe = @desktop_entry.diagnose(base + "Exec=app\nTryExec=" + name)
    assert_eq(probe.length(), 1)
    assert_eq(probe[0].key, Some("TryExec"))
  }
  for name in [".hidden", "/opt/dir/../app", "tool."] {
    let source = base + "TryExec=" + name + "\nExec=" + name
    assert_true(@desktop_entry.diagnose(source).is_empty())
  }
  assert_false(
    @desktop_entry.diagnose(base + "Exec=app\nTryExec=  ").is_empty(),
  )
}

///|
test "a program is a name or absolute path, and literal tabs need quotes" {
  let base = "[Desktop Entry]\nType=Application\nName=App\nExec="
  for
    bad in [
      "\"   \"", "./tool", "bin/tool", "\"sub dir/tool\"", "app\\targ", "app\targ",
    ] {
    let issues = @desktop_entry.diagnose(base + bad)
    assert_eq(issues.length(), 1)
    assert_eq(issues[0].key, Some("Exec"))
  }
  let command = "\"/opt/Tool Bin/draw\" \"a\\tb\" %f"
  assert_eq(
    @desktop_entry.preview(@desktop_entry.parse(base + command), "", ["hello"]),
    ["/opt/Tool Bin/draw", "a\tb", "hello"],
  )
}

///|
test "desktop escaping precedes Exec quoting and never evaluates shell syntax" {
  let input =
    #|[Desktop Entry]
    #|Type=Application
    #|Name=Escape
    #|Exec=tool "a\\\\b" "say \\"hi\\"" "\\$HOME" "\\`echo hi\\`" "a;b"
  let entry = @desktop_entry.parse(input)
  assert_eq(@desktop_entry.preview(entry, "", []), [
    "tool", "a\\b", "say \"hi\"", "$HOME", "`echo hi`", "a;b",
  ])
  assert_true(
    (Some(@desktop_entry.preview_all(entry, "", [], action="Missing")) catch {
      _ => None
    })
    is None,
  )
}

///|
test "reject invalid executables, partial quotes, and unescaped shell markers" {
  let base = "[Desktop Entry]\nType=Application\nName=App\nExec="
  for
    command in [
      "\"\"", "x=y run", "app \"quoted\"suffix", "app prefix\"quoted\"", "app \"$HOME\"",
      "app \"\\\\q\"", "app ~", "app x > y",
    ] {
    let issues = @desktop_entry.diagnose(base + command)
    assert_eq(issues.length(), 1)
    assert_true(issues[0].key == Some("Exec"))
  }
}
