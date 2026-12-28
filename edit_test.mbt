///|
let sample = "[Desktop Entry]\r\n# 保留\r\nType=Application\r\nName =  Studio\r\nName[fr]=Atelier\r\nX-Custom=💎\r\nExec=draw %c\r\nActions=New;\r\n\r\n[Desktop Action New]\r\nName=Canvas\r\nExec=draw --new"

///|
test "preserve layout and isolate similarly named action metadata" {
  assert_eq(
    @desktop_entry.edit_metadata(sample, "Name", Some("Desk")),
    sample.replace(old="Studio", new="Desk"),
  )
  let changed = @desktop_entry.edit_metadata(
    sample,
    "Name",
    Some("新画布"),
    locale="zh_CN.UTF-8",
    action="New",
  )
  assert_eq(changed, sample + "\r\nName[zh_CN]=新画布")
  assert_eq(
    @desktop_entry.edit_metadata(
      changed,
      "Name",
      None,
      locale="zh_CN",
      action="New",
    ),
    sample,
  )
  assert_eq(
    @desktop_entry.edit_metadata(sample, "Name", Some("Atelier"), locale="fr"),
    sample,
  )
}

///|
test "preserve unedited lines and fallback after removing a translation" {
  let changed = @desktop_entry.edit_metadata(
    sample,
    "Name",
    Some("Atelier canadien"),
    locale="fr_CA",
  )
  assert_eq(
    changed,
    sample.replace(
      old="Actions=New;\r\n",
      new="Actions=New;\r\nName[fr_CA]=Atelier canadien\r\n",
    ),
  )
  let original = @desktop_entry.edit_metadata(
    changed,
    "Name",
    None,
    locale="fr_CA",
  )
  assert_eq(original, sample)
  assert_eq(
    @desktop_entry.inspect_entry(@desktop_entry.parse(original), locale="fr_CA").name,
    "Atelier",
  )
}

///|
test "control characters and whitespace remain in the value, not the next key" {
  let base = "[Desktop Entry]\nType=Directory\nName=Tools\n"
  let value = "  Tools\\Folder\nExec=other\t📂  "
  let changed = @desktop_entry.edit_metadata(base, "Comment", Some(value))
  assert_eq(
    changed,
    base + "Comment=\\s Tools\\\\Folder\\nExec=other\\t📂 \\s\n",
  )
  let entry = @desktop_entry.parse(changed)
  assert_true(!entry.groups["Desktop Entry"].contains("Exec"))
  assert_true(@desktop_entry.inspect_entry(entry).comment == Some(value))
  assert_eq(@desktop_entry.edit_metadata(changed, "Comment", None), base)
}

///|
test "refuse unsafe keys, orphan translations and undesignated groups" {
  for key in ["Exec", "Actions", "Name[fr]", "Type", "Name\nExec"] {
    assert_true(
      (Some(@desktop_entry.edit_metadata(sample, key, Some("bad"))) catch {
        _ => None
      })
      is None,
    )
  }
  for locale in ["", "fr\nExec", "fr[en]", "x=we", "LANG@", "en_.UTF-8"] {
    assert_true(
      (Some(@desktop_entry.edit_metadata(sample, "Name", Some("bad"), locale~)) catch {
        _ => None
      })
      is None,
    )
  }
  assert_true(
    (Some(@desktop_entry.edit_metadata(sample, "Name", None)) catch {
      _ => None
    })
    is None,
  )
  assert_true(
    (Some(
      @desktop_entry.edit_metadata(
        sample,
        "Name",
        Some("x"),
        action="NotListed",
      ),
    ) catch {
      _ => None
    })
    is None,
  )
  assert_true(
    (Some(
      @desktop_entry.edit_metadata(sample, "Comment", Some("x"), locale="fr"),
    ) catch {
      _ => None
    })
    is None,
  )
  let localized = sample + "\r\nIcon=draw\r\nIcon[fr]=outil\r\n"
  assert_true(
    (Some(@desktop_entry.edit_metadata(localized, "Icon", None, action="New")) catch {
      _ => None
    })
    is None,
  )
}

///|
test "an unchanged empty value still fails set validation" {
  let source = "[Desktop Entry]\nType=Directory\nName=Folder\nName[fr]=\n"
  for value in ["", "\u{00a0}", "\u{3000}"] {
    assert_true(
      (Some(
        @desktop_entry.edit_metadata(source, "Name", Some(value), locale="fr"),
      ) catch {
        _ => None
      })
      is None,
    )
  }
}

///|
test "report exactly which key supplied the value for each group" {
  let entry = @desktop_entry.parse(sample)
  let selected = @desktop_entry.translations(entry, "fr_CA.UTF-8")
  assert_eq(selected.length(), 2)
  assert_eq(selected[0].selected, "Name[fr]")
  assert_true(!selected[0].exact)
  assert_eq(selected[1].group, "Desktop Action New")
  assert_eq(selected[1].value, "Canvas")
  assert_true(@desktop_entry.translations(entry, "fr")[0].exact)
}

///|
test "preserve mixed endings and avoid leaving a final newline after undo" {
  let input = "# Header\r\n[Desktop Entry]\nType=Directory\r\nName=Folder\n# comment\r\nX-Custom=untouched"
  let changed = @desktop_entry.edit_metadata(input, "Comment", Some("one\rtwo"))
  assert_eq(changed, input + "\r\nComment=one\\rtwo")
  assert_eq(@desktop_entry.edit_metadata(changed, "Comment", None), input)
  let lf = "[Desktop Entry]\nName=Site\nType=Link\nURL=https://example.org/"
  let edited = @desktop_entry.edit_metadata(
    lf,
    "Name",
    Some("Web"),
    locale="fr",
  )
  assert_eq(@desktop_entry.edit_metadata(edited, "Name", None, locale="fr"), lf)
}

///|
test "reject missing target, blank values and unsupported action keys" {
  for value in ["", "  ", "Value\u0000After", "Bad\u007f"] {
    assert_true(
      (Some(@desktop_entry.edit_metadata(sample, "Name", Some(value))) catch {
        _ => None
      })
      is None,
    )
  }
  assert_true(
    (Some(@desktop_entry.edit_metadata(sample, "Comment", None)) catch {
      _ => None
    })
    is None,
  )
  assert_true(
    (Some(
      @desktop_entry.edit_metadata(sample, "Comment", Some("No"), action="New"),
    ) catch {
      _ => None
    })
    is None,
  )
}
