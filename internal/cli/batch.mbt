///|
priv struct BatchOptions {
  paths : Array[String]
  recursive : Bool
  json : Bool
  plan : @desktop_entry.AuditPlan?
}

///|
/// Parse policy and validate targets before reading any files or stdin.
fn parse_batch(
  command : String,
  args : ArrayView[String],
) -> BatchOptions raise {
  let audit = command == "audit"
  let mut rest = args
  let paths = []
  let locales = []
  let desktops = []
  let mut recursive = false
  let mut json = false
  let mut require_exact = false
  let mut require_visible = false
  while rest is [arg, .. tail] {
    rest = tail
    match arg {
      "--" => {
        paths.append(tail)
        break
      }
      "--json" if !json => json = true
      "--recursive" if !recursive => recursive = true
      "--require-exact" if audit && !require_exact => require_exact = true
      "--require-visible" if audit && !require_visible => require_visible = true
      "--locale" | "--desktop" if audit => {
        guard tail is [value, .. others] && !value.has_prefix("--") else {
          raise Failure("missing value for \{arg}")
        }
        if arg == "--locale" {
          locales.push(value)
        } else {
          desktops.push(value)
        }
        rest = others
      }
      _ if arg.has_prefix("--") =>
        raise Failure(
          "invalid or duplicate option: \{arg} (use -- before file names)",
        )
      _ => paths.push(arg)
    }
  }
  guard !paths.is_empty() else { raise Failure("\{command} needs a path") }
  let plan = if audit {
    Some(
      @desktop_entry.AuditPlan::new(
        locales~,
        desktops~,
        require_exact~,
        require_visible~,
      ),
    )
  } else {
    None
  }
  { paths, recursive, json, plan, }
}

///|
/// Omit the two optional arrays in check mode to preserve its JSON schema.
#derive(ToJson)
priv struct FileReport {
  path : String
  ok : Bool
  errors : Array[@desktop_entry.Diagnostic]
  locales : Array[@desktop_entry.LocaleCoverage]?
  desktops : Array[@desktop_entry.DesktopCheck]?
}

///|
async fn inspect_file(
  input : Input,
  plan : @desktop_entry.AuditPlan?,
) -> FileReport {
  let path = input.path
  try {
    if input.error is Some(message) {
      raise Failure(message)
    }
    let source = read_source(path)
    if plan is Some(query) {
      let result = query.inspect(source)
      {
        path,
        ok: result.ok,
        errors: result.errors,
        locales: Some(result.locales),
        desktops: Some(result.desktops),
      }
    } else {
      let errors = @desktop_entry.diagnose(source)
      { path, ok: errors.is_empty(), errors, locales: None, desktops: None, }
    }
  } catch {
    err => {
      let message = input_error(err)
      {
        path,
        ok: false,
        errors: [{ line: None, group: None, key: None, message, }],
        locales: if plan is Some(_) {
          Some([])
        } else {
          None
        },
        desktops: if plan is Some(_) {
          Some([])
        } else {
          None
        },
      }
    }
  }
}

///|
#derive(ToJson)
priv struct LocaleTotals {
  mut exact : Int32
  mut total : Int32
}

///|
#derive(ToJson)
priv struct DesktopTotals {
  mut visible : Int32
  mut hidden : Int32
}

///|
#derive(ToJson)
priv struct Totals {
  mut files : Int32
  mut failed : Int32
  mut invalid : Int32
  locales : Map[String, LocaleTotals]
  desktops : Map[String, DesktopTotals]
}

///|
fn Totals::record(self : Totals, file : FileReport) -> Unit {
  self.files += 1
  if !file.ok {
    self.failed += 1
  }
  if !file.errors.is_empty() {
    self.invalid += 1
    return
  }
  if file.locales is Some(rows) {
    for row in rows {
      let counts = self.locales.get_or_init(row.locale, () => {
        exact: 0,
        total: 0,
      })
      counts.exact += row.exact
      counts.total += row.total
    }
  }
  if file.desktops is Some(rows) {
    for row in rows {
      let counts = self.desktops.get_or_init(row.desktop, () => {
        visible: 0,
        hidden: 0,
      })
      if row.visible {
        counts.visible += 1
      } else {
        counts.hidden += 1
      }
    }
  }
}

///|
fn FileReport::print_audit(self : FileReport) -> Unit {
  let status = if self.ok { "OK" } else { "FAIL" }
  println("\{status}  \{self.path}")
  for error in self.errors {
    println("  \{error}")
  }
  for row in self.locales.unwrap_or([]) {
    let name = ToJson::to_json(row.name).stringify()
    println("  \{row.locale}  \{row.exact}/\{row.total} exact  \{name}")
    for gap in row.gaps {
      println(
        "    [\{gap.group}] \{gap.target} <- \{gap.selected} (line \{gap.line}, \{gap.reason})",
      )
    }
  }
  for row in self.desktops.unwrap_or([]) {
    let state = if row.visible { "visible" } else { "hidden" }
    let matched = match row.matched_desktop {
      Some(id) => " " + id
      None => ""
    }
    println("  \{row.desktop}  \{state} (\{row.reason}\{matched})")
  }
}

///|
fn Totals::print_summary(self : Totals) -> Unit {
  println(
    "Files \{self.files} | Failed \{self.failed} | Invalid \{self.invalid}",
  )
  for locale, row in self.locales {
    println("  \{locale}  \{row.exact}/\{row.total} exact")
  }
  for desktop, row in self.desktops {
    println("  \{desktop}  \{row.visible} visible, \{row.hidden} hidden")
  }
}

///|
#derive(ToJson)
priv struct BatchAudit {
  summary : Totals
  files : Array[FileReport]
}

///|
async fn run_batch(options : BatchOptions) -> Unit {
  let targets = collect_inputs(options.paths, recursive=options.recursive)
  let summary : Totals = {
    files: 0,
    failed: 0,
    invalid: 0,
    locales: Map([]),
    desktops: Map([]),
  }
  let reports = []
  let audit = options.plan is Some(_)
  for target in targets {
    let file = inspect_file(target, options.plan)
    summary.record(file)
    if options.json {
      reports.push(file)
    } else if audit {
      file.print_audit()
    } else {
      for error in file.errors {
        @stdio.stderr.text.write("\{file.path}: \{error}\n")
      }
    }
  }
  if options.json {
    let result = if audit {
      ToJson::to_json(BatchAudit::{ summary, files: reports, })
    } else {
      ToJson::to_json(reports)
    }
    println(result.stringify(indent=2))
  } else if audit {
    summary.print_summary()
  } else if summary.failed == 0 {
    println("OK")
  }
  if summary.failed > 0 {
    @env.exit(1)
  }
}
