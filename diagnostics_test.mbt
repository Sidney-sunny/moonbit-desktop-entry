///|
test "batch diagnostics include each independent semantic problem in file order" {
  let input =
    #|# package output
    #|[Desktop Entry]
    #|Type=Application
    #|Exec=draw %Z
    #|Terminal=1
    #|Actions=Open;Missing;Open;
    #|
    #|[Desktop Action Open]
    #|Name=Open file
    #|Exec=draw %F %u
    #|[Desktop Action Old]
    #|Name=Forgotten
  let issues = @desktop_entry.diagnose(input)
  assert_eq(issues.map(d => d.line.unwrap_or(0)), [2, 4, 5, 6, 6, 10, 11])
  assert_eq(issues.map(d => d.key.unwrap_or("")), [
    "Name", "Exec", "Terminal", "Actions", "Actions", "Exec", "",
  ])
  assert_eq(issues[1].message, "unsupported Exec code %Z")
  assert_eq(issues[3].message, "missing action group for Missing")
  assert_eq(issues[4].message, "duplicate action: Open")
  assert_true(issues[5].group == Some("Desktop Action Open"))
  assert_true(issues[6].group == Some("Desktop Action Old"))
}

///|
test "collect syntax errors without merging duplicate groups or inventing missing fields" {
  let input = "[Desktop Entry]\r\nName=First\r\nName=Second\r\nName[fr_]=Bad\r\nComment[fr]=Orphan\r\n[Desktop Entry]\r\nComment=Wrong\r\n[bad[group]\r\nType=Directory\r\n[X-Other]\r\nBroken=\\q"
  let issues = @desktop_entry.diagnose(input)
  assert_eq(issues.map(d => d.line.unwrap_or(0)), [3, 4, 5, 6, 8, 11])
  assert_eq(issues[0].message, "duplicate key Name (first on line 2)")
  assert_true(issues[2].key == Some("Comment[fr]"))
  assert_true(issues[5].group == Some("X-Other"))
  assert_eq(
    @desktop_entry.diagnose("# empty\n")[0].message,
    "missing [Desktop Entry]",
  )
}

///|
test "action identifiers use key syntax and require a declaration" {
  let input = "[Desktop Entry]\nType=Application\nName=App\nExec=app\nActions="
  for ids in ["New;;Edit;", "two words;", "New_View;", "New\\;Edit;", ";"] {
    let issues = @desktop_entry.diagnose(input + ids)
    assert_true(
      issues.any(e => e.message.contains("invalid action identifier")),
    )
  }
  let valid = input + "View-2\n[Desktop Action View-2]\nName=Open\nExec=run"
  assert_true(@desktop_entry.diagnose(valid).is_empty())
  let orphan = "[Desktop Entry]\nType=Directory\nName=Folder\n[Desktop Action New]\nName=New"
  assert_eq(@desktop_entry.diagnose(orphan).length(), 1)
}

///|
test "validate application-only fields and report the URL against a Link header" {
  for key in ["Categories", "Keywords", "MimeType"] {
    let input = "[Desktop Entry]\nType=Link\nName=Website\n\{key}=item;\n"
    let issues = @desktop_entry.diagnose(input)
    assert_eq(issues.length(), 2)
    assert_true(issues[0].line == Some(1) && issues[0].key == Some("URL"))
    assert_true(issues[1].line == Some(4) && issues[1].key == Some(key))
  }
}

///|
test "a DBus-only action needs a label but no Exec" {
  let input = "[Desktop Entry]\nType=Application\nName=App\nDBusActivatable=true\nActions=Open;\n[Desktop Action Open]\n"
  let issues = @desktop_entry.diagnose(input)
  assert_eq(issues.length(), 1)
  assert_true(issues[0].key == Some("Name") && issues[0].line == Some(6))
  assert_true(@desktop_entry.diagnose(input + "Name=Open").is_empty())
}

///|
test "locale suffixes belong to display fields, not executable settings" {
  let input =
    #|[Desktop Entry]
    #|Type=Application
    #|Type[fr]=Application
    #|Name=Editor
    #|Name[x-test]=xxEditorxx
    #|X-Label=Custom
    #|X-Label[fr]=Autre
    #|Exec=draw
    #|Exec[fr]=other
    #|Actions=New;
    #|[Desktop Action New]
    #|Name=New
    #|Exec=draw --new
    #|Exec[fr]=other
    #|[X-Other]
    #|Exec=Hello
    #|Exec[fr]=Bonjour
  let issues = @desktop_entry.diagnose(input)
  assert_eq(issues.map(d => d.line.unwrap_or(0)), [3, 9, 14])
  assert_eq(issues[1].message, "Exec cannot be localized")
}

///|
test "a trailing separator is optional but embedded empty desktop names are errors" {
  let base = "[Desktop Entry]\nType=Directory\nName=Tools\nOnlyShowIn="
  for names in ["GNOME;KDE", "GNOME;KDE;", ""] {
    assert_true(@desktop_entry.diagnose(base + names).is_empty())
  }
  for names in ["GNOME;;KDE", ";", "KDE;;"] {
    assert_eq(
      @desktop_entry.diagnose(base + names)[0].message,
      "empty desktop name",
    )
  }
}

///|
test "actions require a nonempty identifier and accept only action-specific standard fields" {
  let base = "[Desktop Entry]\nType=Application\nName=Tools\nExec=tools\n"
  let orphan = @desktop_entry.diagnose(
    base + "[Desktop Action]\nName=Open\nExec=tools",
  )
  assert_eq(orphan.length(), 1)
  assert_eq(orphan[0].line, Some(5))
  let source = base +
    "Actions=Open;\n[Desktop Action Open]\nName=Open\nExec=tools --open\nX-Mode=light\n"
  assert_true(@desktop_entry.diagnose(source).is_empty())
  for
    field in [
      "Type=Link", "URL=https://example.org", "Terminal=no", "Actions=Other;", "Hidden=true",
      "Comment=Bad",
    ] {
    let errors = @desktop_entry.diagnose(source + field)
    assert_eq(errors.length(), 1)
    assert_eq(errors[0].group, Some("Desktop Action Open"))
    assert_eq(errors[0].line, Some(10))
  }
}

///|
test "link targets need a scheme, meaningful target and well-formed percent escapes" {
  let base = "[Desktop Entry]\nType=Link\nName=Site\nURL="
  for
    target in [
      "https://example.org/a%20b?q=1#doc", "file:///tmp/one%20two", "mailto:user@example.org",
      "x-example+view.2:data", "https://[::1]/", "urn:isbn:978...",
    ] {
    assert_true(@desktop_entry.diagnose(base + target).is_empty())
  }
  for
    target in [
      "example.org", "not a url", ":x", "42:foo", "bad/key:abc", "http://", "HTTP:///foo",
      "https:abc", "https://?q", "http://user@/x", "http://:80", "file:", "https://a/b c",
      "file:///d%xx", "mailto:a%", "https://x/%1", "file:///a\\nb",
    ] {
    let issues = @desktop_entry.diagnose(base + target)
    assert_eq(issues.length(), 1)
    assert_eq(issues[0].key, Some("URL"))
    assert_eq(issues[0].line, Some(4))
  }
}

///|
test "optional Version describes the specification with dotted numbers" {
  let base = "[Desktop Entry]\nName=Demo\nType=Directory\nVersion="
  for version in ["1.0", "1.5", "0.9.4"] {
    assert_true(@desktop_entry.diagnose(base + version).is_empty())
  }
  for version in ["", "bad", "v1.0", ".0", "1.", "1..5"] {
    let errors = @desktop_entry.diagnose(base + version)
    assert_eq(errors.length(), 1)
    assert_eq(errors[0].key, Some("Version"))
  }
}

///|
test "removing the main group cannot trap public inspection functions" {
  let entry = @desktop_entry.parse("[Desktop Entry]\nType=Directory\nName=Demo")
  entry.groups.remove("Desktop Entry")
  assert_true(
    (Some(@desktop_entry.inspect_entry(entry)) catch { _ => None }) is None,
  )
  assert_true(
    (Some(@desktop_entry.translations(entry, "fr")) catch { _ => None }) is None,
  )
  assert_true(
    (Some(@desktop_entry.visibility(entry, "KDE")) catch { _ => None }) is None,
  )
}

///|
test "HTTP authority and URI wire syntax are checked without opening a connection" {
  let base = "[Desktop Entry]\nType=Link\nName=Site\nURL="
  for
    url in [
      "https://[2001:db8::1]:443/%E5%9B%BE?q=x%26y#ref", "mailto:user@example.org?subject=Tools",
      "file:/tmp/draw",
    ] {
    let info = @desktop_entry.inspect_entry(@desktop_entry.parse(base + url))
    assert_eq(info.url, Some(url))
  }
  for
    url in [
      "https://host:x", "https://host:70000/", "http://[oops/path", "http://[::gg]/",
      "http://a@b@host/", "https://host/a\"b", "https://host/a<b", "https:///x",
      "https://host/#a#b",
    ] {
    let issues = @desktop_entry.diagnose(base + url)
    assert_eq(issues.length(), 1)
    assert_eq(issues[0].message, "invalid link target")
  }
}

///|
test "Implements uses D-Bus interface elements and the 255 byte boundary" {
  let base = "[Desktop Entry]\nName=App\nType=Application\nExec=app\nImplements="
  let longest = "a." + "b".repeat(253)
  for interfaces in ["org.example.Editor1;_app._2;", longest, "x.y"] {
    assert_true(@desktop_entry.diagnose(base + interfaces).is_empty())
  }
  for
    interfaces in [
      "App",
      ".abc",
      "abc.",
      "1org.example",
      "org.2app",
      "org.a-b",
      "org.例",
      "org..app",
      "org.good;;org.bad",
      "org.a\\;b",
      longest + "x",
    ] {
    let issues = @desktop_entry.diagnose(base + interfaces)
    assert_eq(issues.length(), 1)
    assert_eq(issues[0].key, Some("Implements"))
    assert_eq(issues[0].line, Some(5))
  }
}

///|
test "application lists distinguish MIME types, categories and escaped keywords" {
  let base = "[Desktop Entry]\nName=App\nType=Application\nExec=app\n"
  let valid = base +
    "MimeType=image/svg+xml;x-scheme-handler/https;application/x-vnd.foo;\nCategories=Graphics;X-Tools\nKeywords=a\\;b;two;"
  assert_true(@desktop_entry.diagnose(valid).is_empty())
  for
    invalid in [
      "MimeType=text", "MimeType=text/", "MimeType=/plain", "MimeType=x/y/z", "MimeType=text/ plain",
      "MimeType=text/plain;;image/png", "MimeType=text/plain\\;charset=utf-8", "Categories=Graphics;;Tools;",
      "Categories=Graphics;\\s;",
    ] {
    let issues = @desktop_entry.diagnose(base + invalid)
    assert_eq(issues.length(), 1)
    assert_eq(issues[0].line, Some(5))
  }
}
