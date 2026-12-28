///|
test "main and action icons report their own locale keys in action order" {
  let source =
    #|[Desktop Entry]
    #|Type=Application
    #|Name=Studio
    #|GenericName=Editor
    #|Comment=Draw
    #|Icon=studio
    #|Icon[fr]=studio-fr
    #|Exec=studio %i
    #|Actions=Open;New;
    #|[Desktop Action New]
    #|Name=Blank
    #|Exec=studio --new
    #|[Desktop Action Open]
    #|Name=Open
    #|Icon=folder
    #|Icon[fr_CA]=folder-ca
    #|Exec=studio %i --open
  let entry = @desktop_entry.parse(source)
  let report = @desktop_entry.translations(entry, "fr_CA.UTF-8")
  assert_eq(report.map(row => row.key), [
    "Name", "GenericName", "Comment", "Icon", "Name", "Icon", "Name",
  ])
  let icons = report.filter(row => row.key == "Icon")
  assert_eq(icons.map(row => row.group), [
    "Desktop Entry", "Desktop Action Open",
  ])
  assert_eq(icons.map(row => row.selected), ["Icon[fr]", "Icon[fr_CA]"])
  assert_eq(icons.map(row => row.exact), [false, true])
  assert_eq(icons.map(row => row.value), ["studio-fr", "folder-ca"])
  assert_true(
    @desktop_entry.inspect_entry(entry, locale="fr_CA").icon ==
    Some(icons[0].value),
  )
  assert_eq(
    @desktop_entry.preview(entry, "f", [], locale="fr_CA", action="Open"),
    ["studio", "--icon", "studio-fr", "--open"],
  )
}

///|
test "link and directory icons use the same territory and modifier fallback as names" {
  for kind in ["Type=Link\nURL=https://example.org", "Type=Directory"] {
    let entry = @desktop_entry.parse(
      "[Desktop Entry]\n\{kind}\nName=Docs\nIcon=docs\nIcon[sr@latin]=latin\nIcon[sr_RS]=serbia\n",
    )
    let icons = ["sr_RS.UTF-8@latin", "sr_BA@latin", "sr@latin", "de"].map(locale => {
      let report = @desktop_entry.translations(entry, locale)
      assert_eq(report.map(row => row.key), ["Name", "Icon"])
      report[1]
    })
    assert_eq(icons.map(row => row.selected), [
      "Icon[sr_RS]", "Icon[sr@latin]", "Icon[sr@latin]", "Icon",
    ])
    assert_eq(icons.map(row => row.exact), [false, false, true, false])
    assert_eq(icons.map(row => row.value), ["serbia", "latin", "latin", "docs"])
  }
}

///|
test "an action icon edit switches the selected key and restores the default" {
  let source = "[Desktop Entry]\nType=Application\nName=App\nExec=run\nActions=New;\n[Desktop Action New]\nName=New\nIcon=canvas\nExec=run --new\n"
  let edited = @desktop_entry.edit_metadata(
    source,
    "Icon",
    Some("canvas-ca"),
    action="New",
    locale="fr_CA.UTF-8",
  )
  let report = @desktop_entry.translations(
    @desktop_entry.parse(edited),
    "fr_CA",
  )
  assert_eq(report.map(row => row.key), ["Name", "Name", "Icon"])
  assert_eq(report[2].selected, "Icon[fr_CA]")
  assert_true(report[2].exact)
  assert_eq(report[2].value, "canvas-ca")
  let restored = @desktop_entry.edit_metadata(
    edited,
    "Icon",
    None,
    action="New",
    locale="fr_CA",
  )
  assert_eq(restored, source)
  let fallback = @desktop_entry.translations(
      @desktop_entry.parse(restored),
      "fr_CA",
    )[2]
  assert_eq(fallback.selected, "Icon")
  assert_false(fallback.exact)
  assert_eq(fallback.value, "canvas")
}

///|
test "encoded source keys retain their spelling and source line through lookup and editing" {
  let source =
    #|[Desktop Entry]
    #|Type=Application
    #|Name=App
    #|Name[sr]=Other
    #|Name[sr_RS.UTF-8@latin]=Ime
    #|Icon=app
    #|Icon[sr.UTF-8@latin]=ikon
    #|Exec=draw %i %c
    #|Actions=New;
    #|[Desktop Action New]
    #|Name=New
    #|Name[sr_RS.utf8@latin]=Novo
    #|Exec=draw --new
  let entry = @desktop_entry.parse(source)
  let locale = "sr_RS@latin"
  let main = entry.groups["Desktop Entry"]
  assert_eq(main["Name[sr_RS.UTF-8@latin]"], "Ime")
  assert_eq(@desktop_entry.localized(main, "Name", locale), Some("Ime"))
  assert_eq(@desktop_entry.preview(entry, "f", [], locale~), [
    "draw", "--icon", "ikon", "Ime",
  ])
  let fields = @desktop_entry.translations(entry, "sr_RS.UTF-8@latin")
  assert_eq(fields.map(row => row.selected), [
    "Name[sr_RS.UTF-8@latin]", "Icon[sr.UTF-8@latin]", "Name[sr_RS.utf8@latin]",
  ])
  assert_eq(fields.map(row => row.exact), [true, false, true])
  let plan = @desktop_entry.AuditPlan::new(locales=[locale])
  let row = plan.inspect(source).locales[0]
  assert_eq(row.exact, 2)
  assert_eq(row.gaps[0].line, 7)
  assert_eq(row.gaps[0].selected, "Icon[sr.UTF-8@latin]")
  let update = @desktop_entry.edit_metadata(
    source,
    "Name",
    Some("Izmena"),
    locale~,
  )
  assert_eq(update, source.replace(old="Ime", new="Izmena"))
  let undo = @desktop_entry.edit_metadata(
    source,
    "Name",
    None,
    locale~,
    action="New",
  )
  assert_eq(undo, source.replace(old="Name[sr_RS.utf8@latin]=Novo\n", new=""))
}

///|
test "equivalent locale spellings cannot silently shadow each other" {
  let prefix = "[Desktop Entry]\nType=Directory\nName=Tools\n"
  for
    pair in [
      "Name[fr.UTF-8]=Un\nName[fr]=Deux", "Name[fr]=Un\nName[fr.UTF-8]=Deux", "Name[fr.utf8]=Un\nName[fr.UTF-8]=Deux",
    ] {
    let errors = @desktop_entry.diagnose(prefix + pair)
    assert_eq(errors.length(), 1)
    assert_eq(errors[0].line, Some(5))
    assert_true(errors[0].message.contains("first on line 4"))
  }
}

///|
test "modifier and encoding components cannot consist of punctuation" {
  let entry = @desktop_entry.parse(
    "[Desktop Entry]\nType=Directory\nName=Tools",
  )
  for bad in ["fr.-", "en.__", "en@-", "fr@_"] {
    assert_true(
      (Some(@desktop_entry.translations(entry, bad)) catch { _ => None })
      is None,
    )
  }
}
