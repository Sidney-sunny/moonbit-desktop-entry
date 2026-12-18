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
