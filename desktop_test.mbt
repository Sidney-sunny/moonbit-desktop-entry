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
