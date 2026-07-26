#!/usr/bin/env Rscript
# Command-line wrapper for roxyassert::generate_contracts() -- generate
# standalone contracts (including R6 method contracts) for a directory or a
# list of loose R files, with no package required, without writing any R
# yourself. See ?roxyassert::generate_contracts for the full behaviour.
#
# Usage:
#   Rscript generate-contracts.R <input> [output] [exclude]
#
#   <input>   A directory path, or a comma-separated list of file paths.
#   [output]  A file path to write the generated code to. Omit it, or pass
#             "-", to print the generated code to stdout instead of writing
#             a file.
#   [exclude] A comma-separated list of regular expressions, matched against
#             each candidate file's basename, for driver/pilot scripts that
#             must not be sourced. Omit for no exclusions.
#
# Examples:
#   Rscript generate-contracts.R candidates/ candidates/contracts-generated.R
#   Rscript generate-contracts.R candidates/ candidates/contracts-generated.R "^run_"
#   Rscript generate-contracts.R R/a.R,R/b.R -
#
# Once roxyassert is installed, find this script's installed path with:
#   system.file("generate-contracts.R", package = "roxyassert")

args <- commandArgs(trailingOnly = TRUE)
if (length(args) < 1L) {
  stop("Usage: Rscript generate-contracts.R <input> [output] [exclude]", call. = FALSE)
}

input <- strsplit(args[[1L]], ",", fixed = TRUE)[[1L]]
output <- NULL
if (length(args) >= 2L && !identical(args[[2L]], "-")) {
  output <- args[[2L]]
}
exclude <- NULL
if (length(args) >= 3L) {
  exclude <- strsplit(args[[3L]], ",", fixed = TRUE)[[1L]]
}

code <- roxyassert::generate_contracts(input, output = output, exclude = exclude)
if (is.null(output)) {
  cat(code, sep = "\n")
} else {
  cat(sprintf("[generate_contracts] wrote %s\n", output), file = stderr())
}
