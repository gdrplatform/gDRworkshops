# Toy oracle of the driver self-test (scenario ZZ): the reference total and a stub agent.
#   Rscript oracle.R reference <refdir> [<variant>]   writes the reference total to <refdir>/sum.txt
#   Rscript oracle.R agent <rundir> [<variant>]       writes the deliverable <rundir>/work/out/sum.txt and a synthetic transcript
# The variants match stage.sh: alpha adds up the numbers 1 to 10 (total 55), beta the numbers 1 to 4 (total 10); the default is alpha.
# Requires the R package jsonlite.
args <- commandArgs(trailingOnly = TRUE)
mode <- args[1L]
target <- args[2L]
variant <- if (length(args) >= 3L) args[3L] else "alpha"
n <- switch(variant, alpha = 10L, beta = 4L, stop("unknown variant"))
total <- sum(seq_len(n))
ev <- function(x) cat(jsonlite::toJSON(x, auto_unbox = TRUE, null = "null"), "\n", sep = "")
if (mode == "reference") {
  writeLines(as.character(total), file.path(target, "sum.txt"))
} else if (mode == "agent") {
  out <- file.path(target, "work", "out")
  dir.create(out, recursive = TRUE, showWarnings = FALSE)
  writeLines(as.character(total), file.path(out, "sum.txt"))
  con <- file(file.path(target, "transcript.jsonl"), "w")
  sink(con)
  ev(list(type = "system", subtype = "init", model = "oracle", skills = list("zz_toy")))
  ev(list(type = "assistant", message = list(id = "m1", role = "assistant", content = list(list(type = "tool_use", id = "t1", name = "Skill", input = list(skill = "zz_toy"))))))
  ev(list(type = "user", message = list(role = "user", content = list(list(type = "tool_result", tool_use_id = "t1", content = "Launching skill: zz_toy"))), tool_use_result = list(success = TRUE, commandName = "zz_toy")))
  ev(list(type = "assistant", message = list(id = "m2", role = "assistant", content = list(list(type = "text", text = paste("The total is", total))))))
  ev(list(type = "result", subtype = "success", is_error = FALSE, result = paste("The total is", total), num_turns = 2L))
  sink()
  close(con)
} else {
  stop("unknown mode")
}
