# shellcheck shell=bash
# What the nightly's report and its retry must agree on. Sourced by both.
#
# A job GitHub had no machine for: cancelled after fifteen minutes in the
# queue, with no step run and no runner named. All three are asked. A runner
# lost mid-job (four in September) also reports no steps, but it is a
# `failure` and names its runner, and that one may be our memory use rather
# than their shortage. A job cut short by its own time limit has steps.
#
# jq definitions, to be put in front of a filter over the jobs API's answer.
# shellcheck disable=SC2034  # used by the scripts that source this
NIGHTLY_JQ='
def never_started: .conclusion == "cancelled"
                   and (.runner_name // "") == ""
                   and ((.steps // []) | length) == 0;
def tested: .jobs[] | select(.name != "file the night");
'
