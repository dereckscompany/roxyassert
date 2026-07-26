# Standalone contract generation: the same assert_args_*/assert_return_*
# helpers contract_roclet() writes during a package build, for R code that is
# deliberately NOT a package -- prototypes, research scratch, anything
# pre-promotion. See generate_contracts()'s own docs for the "why"; this
# header records the "how", because the obvious shortcut is broken.
#
# THE TRAP. roxygen2::roc_proc_text(contract_roclet(), src) looks like the
# standalone answer -- raw source text in, roclet results out, no DESCRIPTION
# needed -- and this package's OWN tests use exactly that call. It is also
# provably incomplete: roc_proc_text() calls roxygen2:::parse_text(), which
# finds one block per top-level assignment and never descends into an R6
# class's `public = list(...)` to recover a METHOD's own roxygen block. Every
# `assert_args_<Class>__initialize` an R6-based codebase relies on then
# silently never generates -- caught downstream by a regression from 1,397
# passing tests to 1,050 (see test-roclet.R's "real on-disk document() path"
# test for the same trap, guarded directly against the roclet).
#
# THE FIX. R6 method association (roxygen2:::extract_r6_methods(),
# topic_add_r6_methods()) only runs when a block's `$object` is a real,
# evaluated R6ClassGenerator -- which requires the source to be loaded, not
# merely parsed. roxygen2::parse_package(path) does exactly that: it reads
# `path`'s DESCRIPTION, loads the code with pkgload (so `object_from_call()`
# can evaluate each call and attach the real object), and returns blocks whose
# R6 blocks carry a working method split. That still needs *something* that
# looks enough like a package for pkgload to load -- hence the throwaway
# skeleton this file builds in a tempdir: a minimal DESCRIPTION + empty
# NAMESPACE, with the (non-excluded) input files copied into its R/. Nothing
# durable is ever written outside that tempdir except the caller's `output`.
#
# EXECUTION. Loading the input to recover real objects means every
# non-excluded file is SOURCED -- anything in it that is not inert (fetching,
# sweeping, plotting at the top level) runs. `exclude` is how a caller keeps a
# driver/pilot script out of the build.

#' Generate roxyassert contracts for loose R files, with no package required
#'
#' @description
#' [contract_roclet()] only runs from inside a package build
#' (`devtools::document()`). Code that is deliberately **not** a package --
#' a prototype strategy, research scratch, anything pre-promotion -- gets
#' none of that: a `@param`/`@return` annotation looks right, but the
#' `assert_args_*()`/`assert_return_*()` helper it calls is never generated,
#' and the function fails at runtime with `could not find function
#' "assert_args_..."`.
#'
#' `generate_contracts()` is the standalone path. Point it at a directory or a
#' vector of file paths and it produces the same contracts a real package
#' build would -- **including R6 method contracts**
#' (`assert_args_<Class>__<method>`), which is exactly what a naive
#' [roxygen2::roc_proc_text()] call over raw source text silently fails to
#' produce (it never descends into an R6 class's `public = list()`; see
#' *Details*).
#'
#' @details
#' # How this actually works
#'
#' Under the hood, this builds a throwaway package skeleton in a temporary
#' directory (a minimal `DESCRIPTION` and an empty `NAMESPACE`), copies the
#' resolved, non-excluded input files into its `R/`, and drives the real
#' [roxygen2::parse_package()] / [contract_roclet()] machinery over it -- the
#' same path a package's own `devtools::document()` takes, R6 method
#' association included. The skeleton, and everything copied into it, is
#' removed before this function returns; nothing is left on disk except
#' `output`, if one was given.
#'
#' # Generation executes your code
#'
#' Recovering a real object for an R6 class (so its methods can be found and
#' matched to their roxygen blocks) requires *loading* the input as R code, not
#' merely parsing it -- so every non-excluded file is **sourced**, and
#' anything in it that is not inert (top-level fetching, sweeping, plotting,
#' ...) **runs**. Use `exclude` to keep driver/pilot scripts out of the build.
#'
#' # Failure is loud, and names the file (and line)
#'
#' A malformed annotation aborts the whole call with an error identifying
#' **where** it came from -- the real input file and, where it can be
#' recovered, the line (not only the tag) -- rather than writing a partial
#' contracts file; a check that silently stops checking is worse than one
#' that never ran. `output`, if it already exists, is left untouched on
#' failure.
#'
#' @param input A single directory path, or a character vector of one or more
#'   individual file paths. For a directory, its top-level `*.R`/`*.r` files
#'   are used; the directory is **not** scanned recursively (for a nested
#'   layout, build the file list yourself, e.g. with your own recursive
#'   `list.files()` call, and pass that instead).
#' @param output A single file path to write the generated code to, or `NULL`
#'   (the default), which writes nothing -- the generated code is only
#'   returned, so you can inspect (or diff, or test) it before committing to a
#'   file. When `output` happens to already be among the resolved input files
#'   (re-running generation in place over a directory that already holds a
#'   previous `output`), it is dropped from the input automatically, so a
#'   prior generated file is never fed back in as a source.
#' @param exclude A character vector of one or more regular expressions
#'   matched against each candidate file's **basename**; a file matching any
#'   pattern is dropped before generation, and so never sourced. Use this for
#'   driver/pilot scripts that do real work at the top level (fetching,
#'   sweeping, ...) -- e.g. `exclude = "^run_"`. `NULL` (the default) excludes
#'   nothing beyond the automatic `output` guard above.
#' @return A character vector of the generated file's lines (a header banner
#'   naming the sources, followed by the generated `assert_*` code), invisibly.
#' @export
generate_contracts <- function(input, output = NULL, exclude = NULL) {
  files <- .ra_gc_resolve_input(input)
  files <- .ra_gc_apply_exclude(files, exclude, output)
  if (length(files) == 0L) {
    stop(
      "roxyassert::generate_contracts(): no R files to generate from (after applying `exclude`) for: ",
      paste(input, collapse = ", "),
      call. = FALSE
    )
  }
  dup <- unique(basename(files)[duplicated(basename(files))])
  if (length(dup) > 0L) {
    stop(
      "roxyassert::generate_contracts(): input files are copied into one directory to build, ",
      "so their basenames must be unique -- duplicated: ",
      paste(dup, collapse = ", "),
      call. = FALSE
    )
  }

  # R6 method source-reference extraction needs keep.source = TRUE, which is
  # off by default in a plain Rscript session; restore the caller's option on
  # exit regardless of how this function returns.
  old_keep_source <- getOption("keep.source")
  options(keep.source = TRUE)
  on.exit(options(keep.source = old_keep_source), add = TRUE)

  pkg_dir <- tempfile("gcpkg")
  dir.create(file.path(pkg_dir, "R"), recursive = TRUE)
  on.exit(unlink(pkg_dir, recursive = TRUE, force = TRUE), add = TRUE)
  # Resolved AFTER creation (mustWork = TRUE): this is exactly the form
  # roxygen2/pkgload will report in block$file / a located error's message.
  # normalizePath() cannot fully resolve a path that does not exist yet -- on
  # macOS in particular, tempfile()'s raw /tmp/... only resolves to the real
  # /private/tmp/... once the directory is actually there -- so resolving
  # before dir.create() would silently produce the wrong string to match
  # against below.
  pkg_dir_real <- normalizePath(pkg_dir, mustWork = TRUE)
  file.copy(files, file.path(pkg_dir, "R", basename(files)))
  .ra_gc_write_skeleton(pkg_dir)

  code <- tryCatch(
    {
      # parse_package() loads the skeleton via pkgload, which announces
      # "Loading <pkgname>" as an informational message on every call; muffled
      # here since the throwaway package name is meaningless to a caller.
      # Warnings and errors are untouched -- only message() output is caught.
      blocks <- suppressMessages(roxygen2::parse_package(pkg_dir))
      results <- roxygen2::roclet_process(contract_roclet(), blocks, env = NULL, base_path = pkg_dir)
      roxygen2::roclet_output(contract_roclet(), results, base_path = pkg_dir)
      .ra_gc_read_generated(pkg_dir)
    },
    error = function(e) {
      # A located error (see roclet.R's .ra_stop_located()) names the file
      # INSIDE this call's throwaway tempdir -- meaningless to the caller, and
      # gone the moment this function returns. Translate it back to the real
      # input path the tempdir copy came from (basenames are unique by
      # construction, so this substitution is exact, not a guess) before the
      # message ever reaches anyone.
      msg <- conditionMessage(e)
      for (f in files) {
        msg <- gsub(file.path(pkg_dir_real, "R", basename(f)), f, msg, fixed = TRUE)
      }
      stop(
        sprintf(
          paste0(
            "roxyassert::generate_contracts(): generation FAILED across %d file(s).\n",
            "  %s\n",
            "  Fix the annotation and re-run -- a partially generated contracts file is worse than none."
          ),
          length(files),
          msg
        ),
        call. = FALSE
      )
    }
  )

  final <- .ra_gc_banner(files, code)
  if (!is.null(output)) {
    .ra_gc_write_output(final, output)
  }
  return(invisible(final))
}

# Resolve `input` (a single directory, or a character vector of file paths)
# into a sorted character vector of existing `.R`/`.r` file paths.
.ra_gc_resolve_input <- function(input) {
  if (!is.character(input) || length(input) == 0L || anyNA(input)) {
    stop(
      "roxyassert::generate_contracts(): `input` must be a directory path or a character vector of file paths.",
      call. = FALSE
    )
  }
  if (length(input) == 1L && dir.exists(input)) {
    return(sort(list.files(input, pattern = "\\.[Rr]$", full.names = TRUE)))
  }
  missing <- input[!file.exists(input)]
  if (length(missing) > 0L) {
    stop("roxyassert::generate_contracts(): input file(s) not found: ", paste(missing, collapse = ", "), call. = FALSE)
  }
  not_r <- input[!grepl("\\.[Rr]$", input)]
  if (length(not_r) > 0L) {
    stop(
      "roxyassert::generate_contracts(): `input` must name `.R` files: ",
      paste(not_r, collapse = ", "),
      call. = FALSE
    )
  }
  return(input)
}

# Drop `exclude`-matched files (by basename), then drop `output` itself when
# it is already among the resolved files (never feed a prior output back in).
.ra_gc_apply_exclude <- function(files, exclude, output) {
  if (!is.null(exclude)) {
    if (!is.character(exclude)) {
      stop(
        "roxyassert::generate_contracts(): `exclude` must be a character vector of regular expressions, or NULL.",
        call. = FALSE
      )
    }
    keep <- rep(TRUE, length(files))
    for (pattern in exclude) {
      keep <- keep & !grepl(pattern, basename(files), perl = TRUE)
    }
    files <- files[keep]
  }
  if (!is.null(output)) {
    is_output <- normalizePath(files, mustWork = FALSE) == normalizePath(output, mustWork = FALSE)
    files <- files[!is_output]
  }
  return(files)
}

# Write the minimal DESCRIPTION + empty NAMESPACE that lets
# roxygen2::parse_package() -- via pkgload -- load the throwaway package
# skeleton and evaluate its objects (R6 classes included). The empty NAMESPACE
# also means @exportassert works standalone: without it,
# .ra_write_namespace_exports() would error asking for a `namespace` roclet
# that has no reason to exist in a one-off tempdir build.
.ra_gc_write_skeleton <- function(pkg_dir) {
  writeLines(
    c(
      sprintf("Package: %s", basename(pkg_dir)),
      "Title: Throwaway Shell for roxyassert::generate_contracts()",
      "Version: 0.0.0",
      "Description: Not a real package; exists only so roxygen2 + roxyassert can",
      "    generate contracts -- including R6 method contracts -- for a directory",
      "    of loose R files. See roxyassert::generate_contracts().",
      "Authors@R: person(\"roxyassert\", \"generate_contracts\", role = c(\"aut\", \"cre\"))",
      "License: MIT",
      "Encoding: UTF-8"
    ),
    file.path(pkg_dir, "DESCRIPTION")
  )
  file.create(file.path(pkg_dir, "NAMESPACE"))
  return(invisible(pkg_dir))
}

# Read back R/contracts-generated.R from the built skeleton (character(0) if
# the run produced no contracts at all -- a valid, non-error outcome), with
# the roclet's own banner stripped (generate_contracts() writes its own).
.ra_gc_read_generated <- function(pkg_dir) {
  generated <- file.path(pkg_dir, "R", "contracts-generated.R")
  if (!file.exists(generated)) {
    return(character())
  }
  return(.ra_gc_strip_banner(readLines(generated)))
}

.ra_gc_strip_banner <- function(code) {
  banner <- c(
    "# Generated by roxyassert: do not edit by hand.",
    "# Re-generated on devtools::document(). Commit this file like NAMESPACE."
  )
  if (length(code) >= 2L && identical(code[1:2], banner)) {
    code <- code[-(1:2)]
  }
  while (length(code) > 0L && !nzchar(code[[1L]])) {
    code <- code[-1L]
  }
  return(code)
}

# The generate_contracts()-authored header: names the sources and the
# regeneration inputs, and counts the generated helpers -- so the output file
# is self-explanatory to whoever finds it committed, without needing this
# function's own docs open alongside it.
.ra_gc_banner <- function(files, code) {
  n_fns <- length(grep("^assert_(args|return|type)_.* <- function", code))
  header <- c(
    "# Generated by roxyassert::generate_contracts() -- DO NOT EDIT BY HAND.",
    "#",
    "# assert_args_*/assert_return_*/assert_type_* contracts compiled from the",
    "# @param/@return/@type annotations in this file's sources, via a throwaway",
    "# package build. This correctly walks R6 class methods",
    "# (assert_args_<Class>__<method>), which a bare parse over raw source text",
    "# does not -- it never descends into an R6 class's public = list().",
    "#",
    sprintf("# Sources (%d file%s):", length(files), if (length(files) == 1L) "" else "s"),
    paste0("#   ", files),
    "#",
    sprintf("# Contracts: %d.", n_fns),
    ""
  )
  return(c(header, code))
}

.ra_gc_write_output <- function(lines, output) {
  dir <- dirname(output)
  if (!dir.exists(dir)) {
    stop("roxyassert::generate_contracts(): output directory does not exist: ", dir, call. = FALSE)
  }
  writeLines(lines, output)
  return(invisible(output))
}
