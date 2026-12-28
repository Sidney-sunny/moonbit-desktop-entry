///|
test "locale fallback drops codeset and considers country before modifier" {
  let e = @desktop_entry.parse(
    "[Desktop Entry]\r\nName=Main\r\nName[sr]=One\nName[sr@latin]=Two\nName[sr_RS]=Three\nName[zh_CN]=编辑器\\sA\n",
  )
  let g = e.groups["Desktop Entry"]
  assert_eq(
    @desktop_entry.localized(g, "Name", "sr_RS.UTF-8@latin"),
    Some("Three"),
  )
  assert_eq(@desktop_entry.localized(g, "Name", "sr_BA@latin"), Some("Two"))
  assert_eq(
    @desktop_entry.localized(g, "Name", "zh_CN.UTF-8"),
    Some("编辑器 A"),
  )
  assert_eq(@desktop_entry.localized(g, "Name", "de"), Some("Main"))
}

///|
test "desktop order and visibility flags" {
  let e = @desktop_entry.parse(
    "[Desktop Entry]\nOnlyShowIn=GNOME;Unity;\nNotShowIn=KDE;",
  )
  assert_true(@desktop_entry.visibility(e, "GNOME:KDE").visible)
  assert_false(@desktop_entry.visibility(e, "KDE:GNOME").visible)
  assert_false(@desktop_entry.visibility(e, "XFCE").visible)
  let hidden = @desktop_entry.parse("[Desktop Entry]\nHidden=true\nName=Test\n")
  assert_eq(@desktop_entry.visibility(hidden, "KDE").reason, "Hidden")
}

///|
test "syntax and duplicate keys are diagnosed" {
  for
    input in [
      "Name=No group", "[App]", "[Desktop Entry]\nName=x\nName=y", "[Desktop Entry]\nName[fr=Bad",
      "[Desktop Entry]\nName=bad\\q",
    ] {
    assert_true((Some(@desktop_entry.parse(input)) catch { _ => None }) is None)
  }
}

///|
test "group headers use printable ASCII even when labels are translated" {
  for name in ["Bad\tGroup", "A[B", "组", "End\u007f"] {
    let source = "[Desktop Entry]\n[\{name}]\nName=Test"
    assert_true(
      (Some(@desktop_entry.parse(source)) catch { _ => None }) is None,
    )
  }
  let entry = @desktop_entry.parse("[Desktop Entry]\n[X-Tool 1.0]\nName=示例")
  assert_eq(entry.groups["X-Tool 1.0"]["Name"], "示例")
}

///|
test "translations require a default in the same group in either order" {
  let source = "[Desktop Entry]\nName[fr]=Outil\nName=Tool\n"
  let parsed = @desktop_entry.parse(source)
  assert_eq(
    @desktop_entry.localized(parsed.groups["Desktop Entry"], "Name", "fr"),
    Some("Outil"),
  )
  for extra in ["Comment[fr]=Texte", "[Desktop Action Edit]\nName[fr]=Modifier"] {
    assert_true(
      (Some(@desktop_entry.parse(source + extra)) catch { _ => None }) is None,
    )
  }
}

///|
test "show reports the first matching desktop and both decoded filters" {
  let input =
    #|[Desktop Entry]
    #|Name=Folder
    #|Type=Directory
    #|OnlyShowIn=GNOME;A\;B;KDE;
    #|NotShowIn=XFCE;Unity
  let entry = @desktop_entry.parse(input)
  let result = @desktop_entry.inspect_entry(entry, desktop=":Other:XFCE:GNOME")
  assert_false(result.visibility.visible)
  assert_true(result.visibility.matched_desktop == Some("XFCE"))
  assert_eq(result.visibility.only_show_in, ["GNOME", "A;B", "KDE"])
  assert_eq(result.visibility.not_show_in, ["XFCE", "Unity"])
  assert_false(@desktop_entry.visibility(entry, "A:B").visible)
  assert_true(@desktop_entry.visibility(entry, "A;B").visible)
  let hidden = @desktop_entry.parse(input + "\nNoDisplay=true\nHidden=true")
  let decision = @desktop_entry.visibility(hidden, "GNOME")
  assert_false(decision.visible)
  assert_eq(decision.reason, "Hidden")
  assert_true(decision.matched_desktop is None)
}

///|
test "show includes a link target and localized generic name and icon" {
  let input = "[Desktop Entry]\nType=Link\nName=Site\nGenericName=Web\nGenericName[fr]=Page\nIcon=world\nIcon[fr_CA]=globe\nURL=https://example.org/"
  let info = @desktop_entry.inspect_entry(
    @desktop_entry.parse(input),
    locale="fr_CA.UTF-8",
  )
  assert_true(info.url == Some("https://example.org/"))
  assert_true(info.generic_name == Some("Page"))
  assert_true(info.icon == Some("globe"))
}

///|
test "conflicting rules fail checks and visibility even for hidden files" {
  let input = "[Desktop Entry]\nType=Directory\nName=Tools\nHidden=true\nOnlyShowIn=GNOME;\nNotShowIn=GNOME;"
  let entry = @desktop_entry.parse(input)
  assert_true(
    (Some(@desktop_entry.visibility(entry, "GNOME")) catch { _ => None })
    is None,
  )
  assert_true(@desktop_entry.diagnose(input)[0].line == Some(6))
}

///|
test "reject broken headers, malformed escapes, controls and incomplete assignments" {
  let bad = "[Desktop Entry]\nName=Editor\\\nNot a key\nExec=draw\u0000arg\nType=Application\n[Bad"
  let issues = @desktop_entry.diagnose(bad)
  assert_eq(issues.map(issue => issue.line.unwrap_or(0)), [2, 3, 4, 6])
  assert_eq(issues[0].message, "trailing backslash")
  assert_eq(issues[2].message, "invalid control character in value")
  let invalid = @desktop_entry.diagnose(
    "[Desktop Entry]\nType=Other\nName=App\nHidden=yes\nNoDisplay=1",
  )
  assert_eq(invalid.map(issue => issue.key.unwrap_or("")), [
    "Type", "Hidden", "NoDisplay",
  ])
}

///|
test "reject malformed locale fragments and preserve alternate script labels" {
  let input = "[Desktop Entry]\nName=Base\nType=Directory\n"
  for identifier in ["fr@bad!", "de.UTF.8", "en_G!", "en_", "en--GB", "sr_RS@"] {
    let issues = @desktop_entry.diagnose(input + "Name[\{identifier}]=Test")
    assert_eq(issues.length(), 1)
    assert_true(issues[0].line == Some(4))
  }
  let entry = @desktop_entry.parse(
    input + "Name[sr@latin2]=Latin\nName[x-test]=Marker",
  )
  assert_eq(
    @desktop_entry.inspect_entry(entry, locale="sr_RS.UTF-8@latin2").name,
    "Latin",
  )
  assert_eq(@desktop_entry.inspect_entry(entry, locale="x-test").name, "Marker")
}

///|
test "assignment padding is distinct from trailing display text" {
  let input = "[Desktop Entry] \r\nType = Directory\r\nName =  Tools  \t\r\nName[fr]=Outils  \n"
  let entry = @desktop_entry.parse(input)
  assert_eq(entry.groups["Desktop Entry"]["Name"], "Tools  \t")
  assert_eq(@desktop_entry.inspect_entry(entry, locale="fr").name, "Outils  ")
  assert_eq(
    @desktop_entry.edit_metadata(input, "Name", Some("New")),
    input.replace(old="Tools  \t", new="New"),
  )
  for bad in ["\rTools", "Tools\rMore", "Tools\r\r"] {
    let issues = @desktop_entry.diagnose(
      "[Desktop Entry]\nType=Directory\nName=" + bad + "\n",
    )
    assert_eq(issues.length(), 1)
    assert_eq(issues[0].line, Some(3))
  }
}

///|
test "only lists use escaped semicolons and vendor data remains untouched" {
  let base = "[Desktop Entry]\nType=Application\nName=Tools\nExec=draw\n"
  for key in ["Comment", "Icon", "Name[fr]"] {
    let issues = @desktop_entry.diagnose(base + key + "=a\\;b")
    assert_eq(issues.length(), 1)
    assert_eq(issues[0].key, Some(key))
  }
  let source = base +
    "Keywords=a\\;b;c;\nKeywords[fr]=d\\;e;\nX-List=1\\;2;\n[X-Extra]\nName=a\\;b"
  assert_true(@desktop_entry.diagnose(source).is_empty())
  assert_eq(
    @desktop_entry.edit_metadata(source, "Name", Some("A;B")),
    source.replace(old="Tools", new="A;B"),
  )
}

///|
test "menu filters reject blank entries and unreachable session names" {
  let source = "[Desktop Entry]\nType=Directory\nName=Folder\nOnlyShowIn="
  for names in ["GNOME; ;", "GNOME;\\t;", "X:Y;", "GNOME;\u{3000};"] {
    let issues = @desktop_entry.diagnose(source + names)
    assert_eq(issues.length(), 1)
    assert_eq(issues[0].key, Some("OnlyShowIn"))
  }
}
