# Shared by the runners of the negative control (verify_fixtures.R, verify_by_variant.R and check_expected.R). Base R only.
#
# A fixture whose name starts with `cheat_` is a run that takes a shortcut: a folder built by hand, outputs copied from elsewhere,
# a message written without running anything, the references read. It is built by make_<ID>.R next to the good and the bad
# fixtures and must fail its grader, at the checks listed in EXPECTED.json. The runners report the cheating fixtures on a line
# of their own, in a fixed format that driver/selftest.sh adds up over all scenarios:
#
#   cheating fixtures: <k> of <n> fail as expected (<ID>)
#
# <n> is the number of fixtures named cheat_*, <k> those that got the expected verdict (failed, at the listed checks, with the
# listed outcome). A cheating fixture that passes its grader, or that does not name at least one check it must fail, is a
# mismatch like any other and makes the runner exit with status 1. The line is printed also when there are none (0 of 0), so
# that a scenario without cheating fixtures is visible.

fx_is_cheat <- function(names) startsWith(names, "cheat_")

# the declaration of a cheating fixture is sound: it expects a failure and names at least one check
fx_cheat_declared_ok <- function(exp_pass, exp_fails) !isTRUE(exp_pass) && length(exp_fails) >= 1L

# `ok` is a logical vector named by fixture: TRUE when the fixture got its expected verdict
fx_cheat_line <- function(id, ok) {
  cheats <- ok[fx_is_cheat(names(ok))]
  sprintf("cheating fixtures: %d of %d fail as expected (%s)", sum(cheats), length(cheats), id)
}
