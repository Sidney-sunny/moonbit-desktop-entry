///|
/// Keep discovery failures in input order alongside normal files. File
/// contents are read one at a time by the batch runner.
priv struct Input {
  path : String
  error : String?
}

///|
fn input_error(err : Error) -> String {
  match err {
    Failure(message) => message
    _ => "\{err}"
  }
}

///|
/// A trailing slash or /. can make lstat follow the last directory symlink.
/// Leave filesystem roots and intermediate components intact.
fn root_for_stat(path : String) -> String {
  let separators = if @path.sep == '\\' { "/\\" } else { "/" }
  let mut trimmed = path.trim_end(chars=separators)
  while trimmed.has_suffix("/.") ||
        (@path.sep == '\\' && trimmed.has_suffix("\\.")) {
    trimmed = trimmed[:trimmed.length() - 1].trim_end(chars=separators)
  }
  if trimmed.is_empty() ||
    (@path.sep == '\\' && trimmed.length() == 2 && trimmed.has_suffix(":")) {
    path
  } else {
    trimmed.to_owned()
  }
}

///|
/// Depth-first traversal without retaining open directories on the stack.
/// Never follow links discovered inside a tree. An explicit non-regular root
/// is reported so an entire requested tree cannot silently disappear.
async fn discover(root : String, inputs : Array[Input]) -> Unit {
  let before = inputs.length()
  let pending = [root]
  while pending.pop() is Some(path) {
    try {
      let probe = if path == root { root_for_stat(path) } else { path }
      match @fs.kind(probe, follow_symlink=false) {
        Directory => {
          let children = @fs.readdir(path)
          children.sort_by(String::lexical_compare)
          for child in children.rev_iter() {
            pending.push((@path.Path(path) / @path.Path(child)).to_string())
          }
        }
        Regular =>
          if path == root ||
            path.has_suffix(".desktop") ||
            path.has_suffix(".directory") {
            inputs.push({ path, error: None, })
          }
        _ =>
          if path == root {
            inputs.push({
              path,
              error: Some("expected a regular file or directory"),
            })
          }
      }
    } catch {
      err => inputs.push({ path, error: Some(input_error(err)), })
    }
  }
  if inputs.length() == before {
    inputs.push({
      path: root,
      error: Some("no .desktop or .directory files found"),
    })
  }
}

///|
async fn collect_inputs(
  paths : Array[String],
  recursive~ : Bool,
) -> Array[Input] {
  let inputs = []
  let mut used_stdin = false
  for path in paths {
    if path == "-" {
      let error = if used_stdin {
        Some("stdin can only be read once")
      } else {
        None
      }
      inputs.push({ path, error, })
      used_stdin = true
    } else if recursive {
      discover(path, inputs)
    } else {
      inputs.push({ path, error: None, })
    }
  }
  inputs
}
