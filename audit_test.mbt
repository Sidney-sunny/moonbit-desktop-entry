///|
let audit_example =
  #|[Desktop Entry]
  #|Type=Application
  #|Name=Studio
  #|Name[fr]=Atelier
  #|Comment=Draw
  #|Comment[fr_CA]=
  #|Icon=paint
  #|Exec=draw %i %F
  #|OnlyShowIn=GNOME;KDE;
  #|NotShowIn=XFCE;
  #|Actions=New;
  #|[Desktop Action New]
  #|Name=Canvas
  #|Name[fr]=Toile
  #|Icon=canvas
  #|Icon[fr_CA]=canvas-ca
  #|Exec=draw --new

///|
test "audit counts nonblank exact fields and locates each selected key" {
  let plan = @desktop_entry.AuditPlan::new(locales=[
    "fr_CA.UTF-8", "fr", "zh_CN",
  ])
  let report = plan.inspect(audit_example)
  assert_true(report.ok)
  assert_true(report.errors.is_empty() && report.desktops.is_empty())
  assert_eq(report.locales.map(row => row.locale), ["fr_CA", "fr", "zh_CN"])
  assert_eq(report.locales.map(row => row.name), [
    "Atelier", "Atelier", "Studio",
  ])
  assert_eq(report.locales.map(row => row.total), [4, 4, 4])
  assert_eq(report.locales.map(row => row.exact), [1, 2, 0])
  let gaps = report.locales[0].gaps
  assert_eq(gaps.map(gap => gap.line), [4, 6, 14])
  assert_eq(gaps.map(gap => gap.reason), ["fallback", "blank", "fallback"])
  assert_eq(gaps.map(gap => gap.target), [
    "Name[fr_CA]", "Comment[fr_CA]", "Name[fr_CA]",
  ])
  assert_eq(gaps.map(gap => gap.selected), [
    "Name[fr]", "Comment[fr_CA]", "Name[fr]",
  ])
  assert_eq(gaps[2].group, "Desktop Action New")
  assert_eq(gaps[2].value, "Toile")
  assert_true(report.locales[2].gaps.all(g => g.reason == "default"))
}

///|
test "audits and translations agree on localized icons, modifiers and whitespace" {
  let source = audit_example + "\nIcon[sr@latin]=art\nName[sr_RS]=\\s"
  let entry = @desktop_entry.parse(source)
  let report = @desktop_entry.AuditPlan::new(locales=[
    "sr_RS@latin", "fr", "fr_CA",
  ]).inspect(source)
  for row in report.locales {
    let missing = @desktop_entry.translations(entry, row.locale).filter(f => {
      f.is_gap(entry)
    })
    assert_eq(row.gaps.map(g => g.selected), missing.map(f => f.selected))
    assert_eq(row.total, row.exact + row.gaps.length())
  }
  assert_eq(report.locales[0].gaps[2].reason, "blank")
  assert_eq(report.locales[0].gaps[3].selected, "Icon[sr@latin]")
}

///|
test "audit compares ordered sessions independently and strict policies retain results" {
  let sessions = ["GNOME:XFCE", "XFCE:GNOME", "Other"]
  let plan = @desktop_entry.AuditPlan::new(
    desktops=sessions,
    require_visible=true,
  )
  let report = plan.inspect(audit_example)
  assert_false(report.ok)
  assert_true(report.errors.is_empty() && report.locales.is_empty())
  assert_eq(report.desktops.map(d => d.desktop), sessions)
  assert_eq(report.desktops.map(d => d.visible), [true, false, false])
  assert_eq(report.desktops.map(d => d.reason), [
    "OnlyShowIn", "NotShowIn", "no matching desktop",
  ])
  assert_true(report.desktops[1].matched_desktop == Some("XFCE"))
  assert_true(report.desktops[2].matched_desktop is None)
  let strict = @desktop_entry.AuditPlan::new(
    locales=["fr"],
    desktops=["GNOME"],
    require_visible=true,
    require_exact=true,
  )
  let incomplete = strict.inspect(audit_example)
  assert_false(incomplete.ok)
  assert_true(incomplete.desktops[0].visible)
  assert_true(
    strict.inspect(
      "[Desktop Entry]\nType=Directory\nName=Tools\nName[fr]=Outils\nIcon=shared",
    ).ok,
  )
}

///|
test "a reusable plan rejects malformed sources without producing spurious gaps" {
  let locales = ["fr"]
  let desktops = ["GNOME"]
  let plan = @desktop_entry.AuditPlan::new(locales~, desktops~)
  locales[0] = "de"
  desktops[0] = "KDE"
  for
    source in [
      "",
      "[Desktop Entry]\nName[ca]=Web",
      "[Desktop Entry]\nType=Link\nName=Site",
      audit_example + "\nExec=bad",
    ] {
    let result = plan.inspect(source)
    assert_false(result.ok)
    assert_true(!result.errors.is_empty())
    assert_true(result.locales.is_empty() && result.desktops.is_empty())
    assert_eq(
      result.errors.map(e => e.message),
      @desktop_entry.diagnose(source).map(e => e.message),
    )
  }
  let valid = plan.inspect(
    "[Desktop Entry]\nType=Link\nName=Home\nURL=https://example.org/\nHidden=true",
  )
  assert_true(valid.ok)
  assert_eq(valid.locales[0].locale, "fr")
  assert_eq(valid.desktops[0].desktop, "GNOME")
  assert_eq(valid.desktops[0].reason, "Hidden")
}

///|
test "reject duplicate targets, empty sessions and policies without targets" {
  for locales in [[], ["fr_CA", "fr_CA.UTF-8"], ["fr_"], [""]] {
    assert_true(
      (Some(@desktop_entry.AuditPlan::new(locales~)) catch { _ => None })
      is None,
    )
  }
  for
    desktops in [
      [""],
      ["GNOME:"],
      ["KDE::GNOME"],
      ["X Y"],
      ["GNOME;KDE"],
      ["KDE", "KDE"],
    ] {
    assert_true(
      (Some(@desktop_entry.AuditPlan::new(desktops~)) catch { _ => None })
      is None,
    )
  }
  assert_true(
    (Some(@desktop_entry.AuditPlan::new(locales=["fr"], require_visible=true)) catch {
      _ => None
    })
    is None,
  )
  assert_true(
    (Some(@desktop_entry.AuditPlan::new(desktops=["KDE"], require_exact=true)) catch {
      _ => None
    })
    is None,
  )
}

///|
test "translation gates reject Unicode whitespace while preserving the exact value" {
  let plan = @desktop_entry.AuditPlan::new(
    locales=["zh_CN"],
    require_exact=true,
  )
  let base = "[Desktop Entry]\nType=Directory\nName=Folder\nName[zh_CN]="
  for value in ["\u{00a0}", "\u{3000}", "\u{2003}\u{202f}"] {
    let report = plan.inspect(base + value)
    assert_false(report.ok)
    assert_true(report.errors.is_empty())
    assert_eq(report.locales[0].exact, 0)
    assert_eq(report.locales[0].gaps[0].reason, "blank")
    assert_eq(report.locales[0].gaps[0].value, value)
    assert_eq(
      @desktop_entry.diagnose("[Desktop Entry]\nType=Directory\nName=" + value).length(),
      1,
    )
  }
  assert_true(plan.inspect(base + "\u{3000}文件夹").ok)
}
