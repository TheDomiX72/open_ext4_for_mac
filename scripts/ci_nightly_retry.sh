#!/usr/bin/env bash
# Try the nightly's jobs again when GitHub had no machine for them. Once.
#
# A macOS job that no runner picks up within fifteen minutes is cancelled
# before its first step. That was six nights of the fifteen from 2026-12-09,
# three of them losing both jobs, and nothing tried again until the next
# night.
#
# Only a job that never started. One that ran and failed is a finding, and
# running it again until it passes is how a finding is lost; one whose runner
# died under it may have died of what we asked of it.
#
# Run by nightly-retry.yml, never by hand (`gh run rerun` is that). Needs:
#   GH_TOKEN, GH_REPO     actions: write
#   RUN_ID                the nightly that went red
#   RETRY_WAIT_SECONDS    default 10800: the shortage is hours long, not
#                         minutes -- GitHub has already tried for fifteen
set -euo pipefail

: "${RUN_ID:?}" "${GH_REPO:?}"
. "$(dirname "$0")/ci_nightly_lib.sh"

jobs="repos/$GH_REPO/actions/runs/$RUN_ID/jobs"
lost=$(gh api "$jobs" --paginate --jq "$NIGHTLY_JQ tested | select(never_started) | .id")
if [ -z "$lost" ]; then
    echo "every job got a machine; whatever is red is for a person"
    exit 0
fi
gh api "$jobs" --paginate \
    --jq "$NIGHTLY_JQ tested | select(never_started) | \"never started: \\(.name)\""

sleep "${RETRY_WAIT_SECONDS:-10800}"

# Three hours is long enough for somebody to have got here first, or for the
# next night to have begun: the nightly's concurrency group would then hold
# this one behind it, on an older commit.
now=$(gh api "repos/$GH_REPO/actions/runs/$RUN_ID" --jq '"\(.run_attempt) \(.status)"')
if [ "$now" != "1 completed" ]; then
    echo "run $RUN_ID was already tried again (attempt and status: $now)"
    exit 0
fi
newest=$(gh api "repos/$GH_REPO/actions/workflows/nightly.yml/runs?per_page=1" \
             --jq '.workflow_runs[0].id')
if [ "$newest" != "$RUN_ID" ]; then
    echo "a newer nightly exists ($newest); leaving this one"
    exit 0
fi

# One lost job is re-run alone, and the report after it; the other's two
# hours stand. With both lost that is the whole run. Not rerun-failed-jobs:
# its documentation speaks of failed jobs, and these are cancelled ones.
if [ "$(wc -l <<<"$lost")" -eq 1 ]; then
    gh api -X POST "repos/$GH_REPO/actions/jobs/$lost/rerun" --silent
    echo "re-running job $lost"
else
    gh api -X POST "repos/$GH_REPO/actions/runs/$RUN_ID/rerun" --silent
    echo "re-running run $RUN_ID"
fi
