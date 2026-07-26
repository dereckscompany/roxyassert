# Tests for generate_contracts(): the standalone (no-package) contract
# generation path. See R/generate_contracts.R's own header for why the naive
# roc_proc_text() shortcut is not enough -- the R6 test below is the guard
# against exactly that regression.

test_that("directory input generates a plain function's contract", {
  dir <- withr::local_tempdir()
  writeLines(
    c(
      "#' F.",
      "#' @param x (scalar<character>) name.",
      "#' @return (scalar<integer>) count.",
      "#' @export",
      "f <- function(x) NULL"
    ),
    file.path(dir, "f.R")
  )
  code <- generate_contracts(dir)
  expect_true(any(grepl("^assert_args_f <- function\\(x\\)", code)))
  expect_true(any(grepl("assert_scalar_character\\(x\\)", code)))
  expect_true(any(grepl("^assert_return_f <- function\\(value\\)", code)))
  expect_true(any(grepl("assert_scalar_integer\\(value\\)", code)))
})

test_that("R6 method contracts are generated from a directory (the roc_proc_text() trap)", {
  # This is the regression this function exists to prevent: a bare
  # roxygen2::roc_proc_text(contract_roclet(), src) call over the same source
  # never finds initialize()'s own @param/@return block (it does not descend
  # into public = list(...)), so assert_args_Widget__initialize would silently
  # never be generated. generate_contracts() must not have that gap.
  dir <- withr::local_tempdir()
  writeLines(
    c(
      "#' @title Widget",
      "#' @description A widget.",
      "Widget <- R6::R6Class('Widget',",
      "  public = list(",
      "    #' @description Make one.",
      "    #' @param id (scalar<character>) the widget id.",
      "    #' @param qty (scalar<integer in [1, Inf[>) how many.",
      "    initialize = function(id, qty) NULL,",
      "    #' @description Total value.",
      "    #' @return (scalar<numeric in [0, Inf[>) the value.",
      "    value = function() NULL",
      "  )",
      ")"
    ),
    file.path(dir, "Widget.R")
  )
  code <- generate_contracts(dir)
  expect_true(any(grepl("^assert_args_Widget__initialize <- function\\(id, qty\\)", code)))
  expect_true(any(grepl("assert_scalar_character\\(id\\)", code)))
  expect_true(any(grepl("assert_scalar_integer\\(qty\\)", code)))
  expect_true(any(grepl("assert_between\\(qty, lower = 1\\)", code)))
  expect_true(any(grepl("^assert_return_Widget__value <- function\\(value\\)", code)))
  expect_true(any(grepl("assert_scalar_double\\(value\\)", code)))
})

test_that("works on a directory with no DESCRIPTION/NAMESPACE (not a package)", {
  dir <- withr::local_tempdir()
  expect_false(file.exists(file.path(dir, "DESCRIPTION")))
  expect_false(file.exists(file.path(dir, "NAMESPACE")))
  writeLines(
    c(
      "#' F.",
      "#' @param x (scalar<numeric>) v.",
      "#' @export",
      "f <- function(x) NULL"
    ),
    file.path(dir, "f.R")
  )
  code <- generate_contracts(dir)
  expect_true(any(grepl("assert_scalar_double\\(x\\)", code)))
  # generate_contracts() must not have created either in the caller's directory
  expect_false(file.exists(file.path(dir, "DESCRIPTION")))
  expect_false(file.exists(file.path(dir, "NAMESPACE")))
})

test_that("a character vector of individual file paths is accepted", {
  dir <- withr::local_tempdir()
  writeLines(
    c("#' A.", "#' @param x (scalar<character>) v.", "#' @export", "a <- function(x) NULL"),
    file.path(dir, "a.R")
  )
  writeLines(
    c("#' B.", "#' @param y (scalar<numeric>) v.", "#' @export", "b <- function(y) NULL"),
    file.path(dir, "b.R")
  )
  # no annotations; must still be sourced safely
  writeLines(c("plain <- function() NULL"), file.path(dir, "untouched.R"))
  code <- generate_contracts(c(file.path(dir, "a.R"), file.path(dir, "b.R"), file.path(dir, "untouched.R")))
  expect_true(any(grepl("assert_args_a", code)))
  expect_true(any(grepl("assert_args_b", code)))
})

test_that("a single file path (not a directory) is accepted", {
  dir <- withr::local_tempdir()
  file <- file.path(dir, "solo.R")
  writeLines(c("#' F.", "#' @param x (scalar<character>) v.", "#' @export", "solo_fn <- function(x) NULL"), file)
  code <- generate_contracts(file)
  expect_true(any(grepl("assert_args_solo_fn", code)))
})

test_that("exclude drops a driver script by basename before it is ever sourced", {
  dir <- withr::local_tempdir()
  writeLines(
    c("#' F.", "#' @param x (scalar<character>) v.", "#' @export", "f <- function(x) NULL"),
    file.path(dir, "f.R")
  )
  # A driver that would blow up (or have side effects) if sourced.
  writeLines("stop('this driver script must never be sourced')", file.path(dir, "run_pilot.R"))
  code <- generate_contracts(dir, exclude = "^run_")
  expect_true(any(grepl("assert_args_f", code)))
})

test_that("output = NULL (the default) returns without writing anything", {
  dir <- withr::local_tempdir()
  writeLines(
    c("#' F.", "#' @param x (scalar<character>) v.", "#' @export", "f <- function(x) NULL"),
    file.path(dir, "f.R")
  )
  before <- list.files(dir)
  code <- generate_contracts(dir)
  expect_true(any(grepl("assert_args_f", code)))
  expect_identical(list.files(dir), before) # nothing written into the input directory
})

test_that("output writes the generated code to the given path", {
  dir <- withr::local_tempdir()
  writeLines(
    c("#' F.", "#' @param x (scalar<character>) v.", "#' @export", "f <- function(x) NULL"),
    file.path(dir, "f.R")
  )
  out <- file.path(dir, "contracts-generated.R")
  code <- generate_contracts(dir, output = out)
  expect_true(file.exists(out))
  expect_identical(readLines(out), code)
  expect_true(any(grepl("assert_args_f", code)))
  expect_true(any(grepl("^# Generated by roxyassert::generate_contracts\\(\\)", code)))
  expect_true(any(grepl("^# Sources \\(1 file\\):", code)))
})

test_that("a prior output already on disk is dropped from input, not fed back in", {
  dir <- withr::local_tempdir()
  writeLines(
    c("#' F.", "#' @param x (scalar<character>) v.", "#' @export", "f <- function(x) NULL"),
    file.path(dir, "f.R")
  )
  out <- file.path(dir, "contracts-generated.R")
  first <- generate_contracts(dir, output = out)
  expect_true(file.exists(out))
  # Regenerating in place must not choke on (or duplicate from) its own prior output.
  second <- generate_contracts(dir, output = out)
  expect_identical(first, second)
})

test_that("a malformed annotation fails loudly, naming the offending file and line, and writes nothing", {
  dir <- withr::local_tempdir()
  writeLines(
    c(
      "#' F.",
      "#' @param x (scalar<frobnicate>) bad type.",
      "#' @export",
      "f <- function(x) NULL"
    ),
    file.path(dir, "bad.R")
  )
  out <- file.path(dir, "contracts-generated.R")
  err <- tryCatch(generate_contracts(dir, output = out), error = function(e) e)
  expect_s3_class(err, "error")
  # The real INPUT file is named -- not the (already-deleted) tempdir copy
  # generate_contracts() built internally to drive the generation.
  expect_match(conditionMessage(err), "bad\\.R:2", perl = TRUE)
  expect_false(grepl("gcpkg", conditionMessage(err), fixed = TRUE))
  expect_false(file.exists(out))
})

test_that("duplicate basenames across a file-vector input are rejected", {
  d1 <- withr::local_tempdir()
  d2 <- withr::local_tempdir()
  writeLines(
    c("#' F.", "#' @param x (scalar<character>) v.", "#' @export", "f <- function(x) NULL"),
    file.path(d1, "dup.R")
  )
  writeLines(
    c("#' G.", "#' @param y (scalar<numeric>) v.", "#' @export", "g <- function(y) NULL"),
    file.path(d2, "dup.R")
  )
  expect_error(generate_contracts(c(file.path(d1, "dup.R"), file.path(d2, "dup.R"))), "unique")
})

test_that("a directory with no R files is an error", {
  dir <- withr::local_tempdir()
  expect_error(generate_contracts(dir), "no R files")
})

test_that("an exclude pattern that removes everything is an error", {
  dir <- withr::local_tempdir()
  writeLines("f <- function() NULL", file.path(dir, "run_only.R"))
  expect_error(generate_contracts(dir, exclude = "^run_"), "no R files")
})

test_that("a non-existent file path is a clear error", {
  expect_error(generate_contracts("/no/such/file.R"), "not found")
})

test_that("`exclude` must be character or NULL", {
  dir <- withr::local_tempdir()
  writeLines(
    c("#' F.", "#' @param x (scalar<character>) v.", "#' @export", "f <- function(x) NULL"),
    file.path(dir, "f.R")
  )
  expect_error(generate_contracts(dir, exclude = 1L), "character vector")
})

test_that("a directory with only untyped functions generates zero contracts without error", {
  dir <- withr::local_tempdir()
  writeLines(
    c("#' F.", "#' @param x just a description.", "#' @export", "f <- function(x) NULL"),
    file.path(dir, "f.R")
  )
  code <- generate_contracts(dir)
  expect_false(any(grepl("^assert_args_", code)))
  expect_true(any(grepl("^# Contracts: 0\\.$", code)))
})

test_that("no tempdir is left behind after generation", {
  before <- list.files(tempdir(), pattern = "^gcpkg")
  dir <- withr::local_tempdir()
  writeLines(
    c("#' F.", "#' @param x (scalar<character>) v.", "#' @export", "f <- function(x) NULL"),
    file.path(dir, "f.R")
  )
  generate_contracts(dir)
  after <- list.files(tempdir(), pattern = "^gcpkg")
  expect_identical(after, before)
})

test_that("the input directory itself is left byte-for-byte untouched", {
  dir <- withr::local_tempdir()
  writeLines(
    c(
      "#' @title Widget",
      "#' @description A widget.",
      "Widget <- R6::R6Class('Widget', public = list(",
      "  #' @description Make one.",
      "  #' @param id (scalar<character>) id.",
      "  initialize = function(id) NULL",
      "))"
    ),
    file.path(dir, "Widget.R")
  )
  before <- readLines(file.path(dir, "Widget.R"))
  generate_contracts(dir, exclude = "^run_")
  expect_identical(readLines(file.path(dir, "Widget.R")), before)
  expect_identical(list.files(dir), "Widget.R")
})

test_that("@genassert / @exportassert work standalone (no NAMESPACE required by the caller)", {
  dir <- withr::local_tempdir()
  writeLines(
    c(
      "#' A count.",
      "#' @type PositiveCount (scalar<integer in [1, Inf[>)",
      "#' @genassert",
      "#' @exportassert",
      "NULL"
    ),
    file.path(dir, "types.R")
  )
  code <- generate_contracts(dir)
  expect_true(any(grepl("^assert_type_PositiveCount <- function\\(value\\)", code)))
})
