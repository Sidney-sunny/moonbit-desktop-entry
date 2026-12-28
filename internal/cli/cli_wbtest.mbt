///|
test "batch options distinguish policy targets from literal filenames" {
  let opts = parse_batch("audit", [
    "--json", "--recursive", "--locale", "fr_CA", "--desktop", "GNOME:KDE", "--require-visible",
    "--require-exact", "folder", "--", "--json", "-",
  ])
  assert_true(opts.recursive && opts.json)
  assert_eq(opts.paths, ["folder", "--json", "-"])
  let plan = opts.plan.unwrap()
  let result = plan.inspect(
    "[Desktop Entry]\nType=Directory\nName=One\nName[fr]=Un",
  )
  assert_false(result.ok)
  assert_true(result.errors.is_empty() && result.desktops[0].visible)
  assert_eq(result.locales[0].gaps[0].reason, "fallback")
  let check = parse_batch("check", ["--", "--locale"])
  assert_true(check.plan is None)
  assert_eq(check.paths, ["--locale"])
  for
    args in [
      ["--locale", "fr"],
      ["--locale", "--json", "f"],
      ["--json", "--json", "f"],
      ["--require-exact", "f"],
      ["--desktop", "GNOME", "--desktop", "GNOME", "f"],
      ["--desktop", "GNOME\u{3000}KDE", "f"],
    ] {
    assert_true(
      (Some(parse_batch("audit", args[:])) catch { _ => None }) is None,
    )
  }
}

///|
test "preview separates flags from inputs and show validates sessions consistently" {
  let preview = parse_options("preview", [
    "--action", "Open", "--all", "--locale", "fr", "--", "%c", "--locale", "--",
    "",
  ])
  assert_true(preview.all)
  assert_eq(preview.action, Some("Open"))
  assert_eq(preview.locale, Some("fr"))
  assert_eq(preview.inputs, ["%c", "--locale", "--", ""])
  let show = parse_options("show", ["--desktop", "Other:KDE"])
  assert_eq(show.desktop, Some("Other:KDE"))
  for
    args in [
      ["--desktop", ""],
      ["--desktop", "X::Y"],
      ["--desktop", "X;Y"],
      ["--desktop", "X Y"],
      ["--desktop", "X\u{3000}Y"],
      ["--desktop", "--locale"],
      ["--desktop", "X", "--desktop", "Y"],
      ["--action", "Open"],
      ["--locale"],
    ] {
    assert_true(
      (Some(parse_options("show", args[:])) catch { _ => None }) is None,
    )
  }
}

///|
async test "recursive inputs are ordered, report discovery errors and leave stdin unread" {
  let dir = @fs.tmpdir(prefix="desktop-entry")
  defer @fs.remove(dir, recursive=true)
  let root = @path.Path(dir)
  let child = (root / @path.Path("a")).to_string()
  @fs.mkdir(child)
  let missing = (root / @path.Path("missing")).to_string()
  let empty = collect_inputs([child, missing], recursive=true)
  assert_true(
    empty[0].error is Some(message) && message.contains("no .desktop"),
  )
  assert_true(empty[1].error is Some(_))
  let first = (@path.Path(child) / @path.Path("图 1.desktop")).to_string()
  let second = (root / @path.Path("b.directory")).to_string()
  let other = (root / @path.Path("notes.txt")).to_string()
  let source = "[Desktop Entry]\nType=Directory\nName=Folder\n"
  @fs.write_text(first, source)
  @fs.write_text(second, source)
  @fs.write_text(other, source)
  let files = collect_inputs([dir, "-", other, "-"], recursive=true)
  assert_eq(files.map(item => item.path), [first, second, "-", other, "-"])
  assert_true(files[2].error is None)
  assert_true(files[4].error is Some(msg) && msg.contains("only be read once"))
  let invalid = inspect_file(files[4], None)
  assert_false(invalid.ok)
  assert_true(invalid.locales is None && invalid.desktops is None)
  let normal = collect_inputs([dir, first], recursive=false)
  let rejected = inspect_file(normal[0], None)
  assert_false(rejected.ok)
  assert_true(rejected.errors[0].message.contains("regular file"))
  let accepted = inspect_file(normal[1], None)
  assert_true(accepted.ok && accepted.errors.is_empty())
}

///|
async test "invalid inputs and failed gates contribute to distinct audit totals" {
  let dir = @fs.tmpdir(prefix="entry-counts")
  defer @fs.remove(dir, recursive=true)
  let plan = @desktop_entry.AuditPlan::new(
    locales=["fr"],
    desktops=["GNOME", "XFCE"],
    require_exact=true,
    require_visible=true,
  )
  let totals : Totals = {
    files: 0,
    failed: 0,
    invalid: 0,
    locales: Map([]),
    desktops: Map([]),
  }
  let file = (@path.Path(dir) / @path.Path("one.directory")).to_string()
  let source = "[Desktop Entry]\nType=Directory\nName=Folder\n"
  for text in [source + "Name[fr]=Dossier", source + "OnlyShowIn=GNOME;", "bad"] {
    @fs.write_text(file, text)
    let report = inspect_file({ path: file, error: None, }, Some(plan))
    totals.record(report)
  }
  let error = inspect_file(
    { path: dir, error: Some("empty tree"), },
    Some(plan),
  )
  assert_eq(error.errors[0].message, "empty tree")
  assert_true(error.locales is Some([]) && error.desktops is Some([]))
  totals.record(error)
  assert_eq(totals.files, 4)
  assert_eq(totals.failed, 3)
  assert_eq(totals.invalid, 2)
  assert_eq(totals.locales["fr"].total, 2)
  assert_eq(totals.locales["fr"].exact, 1)
  assert_eq(totals.desktops["GNOME"].visible, 2)
  assert_eq(totals.desktops["XFCE"].visible, 1)
  assert_eq(totals.desktops["XFCE"].hidden, 1)
}

///|
test "strip trailing separators for link probes without changing filesystem roots" {
  assert_eq(root_for_stat("/"), "/")
  assert_eq(root_for_stat("dir///"), "dir")
  assert_eq(root_for_stat("dir//././/"), "dir")
  assert_eq(root_for_stat("./.hidden/."), "./.hidden")
  assert_eq(root_for_stat("../././"), "..")
  assert_eq(root_for_stat("."), ".")
  assert_eq(root_for_stat("./a/../dir/"), "./a/../dir")
  if @path.sep == '\\' {
    assert_eq(root_for_stat("C:\\"), "C:\\")
    assert_eq(root_for_stat("C:\\dir\\"), "C:\\dir")
    assert_eq(root_for_stat("C:\\dir\\.\\./"), "C:\\dir")
  } else {
    assert_eq(root_for_stat("dir\\"), "dir\\")
  }
}

///|
async test "malformed UTF-8 is a file error and option failures precede reads" {
  let dir = @fs.tmpdir(prefix="entry-bad")
  defer @fs.remove(dir, recursive=true)
  let path = (@path.Path(dir) / @path.Path("bad.desktop")).to_string()
  @fs.write_binary(path, b"\xff")
  let report = inspect_file({ path, error: None, }, None)
  assert_false(report.ok)
  assert_true(report.errors[0].line is None)
  assert_true(report.errors[0].message.contains("invalid UTF-8"))
  for
    args in [
      ["translations", path, "fr", "--other"],
      ["translations", path, "fr", "--missing", "--missing"],
      ["set", path, "Name"],
    ] {
    let message = try {
      dispatch(args[:])
      ""
    } catch {
      Failure(text) => text
      other => raise other
    }
    assert_true(message.contains("option") || message.contains("needs a value"))
  }
}
