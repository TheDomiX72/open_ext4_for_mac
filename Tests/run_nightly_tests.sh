#!/usr/bin/env bash
# What the nightly says and does about a night that never got a machine.
#
# Six of the fifteen nights from 2026-12-09 were red because GitHub had no
# macOS runner: each job waited fifteen minutes and was cancelled before its
# first step. The issue said "runner lost, timed out or cancelled", which is
# also what it says of a night worth looking at, and nothing tried again.
#
# The two scripts talk to GitHub through `gh` alone, so a stand-in for it on
# PATH is the whole harness: it answers from files, applies --jq with jq, and
# writes down every request that would have changed something. The job shapes
# are the API's own, from runs 51308235265 (neither job started), 49374165450
# (one), 47518390953 (a fuzzer finding) and 36548988936 (a runner lost
# mid-job, which also reports no steps -- but was given a machine, and named
# it).
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/Tests/lib.sh"

command -v jq >/dev/null 2>&1 || { echo "jq is not here, and the stand-in for gh needs it"; exit 77; }

REPORT="$ROOT/scripts/ci_nightly_report.sh"
RETRY="$ROOT/scripts/ci_nightly_retry.sh"
WORK="$ROOT/build/nightly"
rm -rf "$WORK"; mkdir -p "$WORK/bin"

cat > "$WORK/bin/gh" <<'GH'
#!/usr/bin/env bash
# gh, as far as the nightly scripts use it. State is in $FAKE.
set -u
jqexpr="" method=GET path="" bodyfile="" args=()
while [ $# -gt 0 ]; do
  case "$1" in
    --jq) jqexpr="$2"; shift 2 ;;
    -X|--method) method="$2"; shift 2 ;;
    --body-file) bodyfile="$2"; shift 2 ;;
    --paginate|--allow-escape-sequences|--silent) shift ;;
    *) args+=("$1"); shift ;;
  esac
done
answer() { if [ -n "$jqexpr" ]; then jq -r "$jqexpr" "$1"; else cat "$1"; fi; }
case "${args[0]} ${args[1]:-}" in
  "issue list")    cat "$FAKE/open_issue" 2>/dev/null; exit 0 ;;
  "issue create"|"issue comment"|"issue close")
    echo "${args[*]}" >> "$FAKE/did"
    [ -n "$bodyfile" ] && cat "$bodyfile" > "$FAKE/body"
    exit 0 ;;
  "label create")  exit 0 ;;
  api\ *) path="${args[1]}" ;;
  *) echo "fake gh: ${args[*]}" >&2; exit 9 ;;
esac
if [ "$method" = POST ]; then echo "POST $path" >> "$FAKE/did"; exit 0; fi
case "$path" in
  */actions/runs/*/jobs)            answer "$FAKE/jobs.json" ;;
  */actions/runs/*)                 answer "$FAKE/run.json" ;;
  */workflows/nightly.yml/runs*)    answer "$FAKE/newest.json" ;;
  */actions/jobs/*/logs)            cat "$FAKE/log" 2>/dev/null || exit 1 ;;
  *) echo "fake gh: $method $path" >&2; exit 9 ;;
esac
GH
chmod +x "$WORK/bin/gh"

job() {  # job <id> <name> <conclusion> <runner> <steps-json>
  printf '{"id":%s,"name":"%s","status":"completed","conclusion":"%s","runner_name":"%s","steps":%s}' "$@"
}
RAN='[{"name":"Set up job","conclusion":"success"}]'
BROKE='[{"name":"Set up job","conclusion":"success"},{"name":"any artifact with an input is a failure","conclusion":"failure"}]'
FILED=$(job 9 "file the night" success "GitHub Actions 9" "$RAN")

night() {  # night <name> <fuzz-job> <soak-job>: the state gh answers from
  FAKE="$WORK/$1"; export FAKE; mkdir -p "$FAKE"
  printf '{"jobs":[%s,%s,%s]}' "$2" "$3" "$FILED" > "$FAKE/jobs.json"
  echo '{"id":77,"run_attempt":1,"status":"completed"}' > "$FAKE/run.json"
  echo '{"workflow_runs":[{"id":77}]}' > "$FAKE/newest.json"
}
report() {  # report <fuzz-result> <soak-result> [attempt]
  PATH="$WORK/bin:$PATH" GH_TOKEN=x GH_REPO=o/r RUN_ID=77 RUN_URL=https://run/77 \
    RUN_ATTEMPT="${3:-1}" FUZZ_RESULT="$1" SOAK_RESULT="$2" \
    bash "$REPORT" > "$FAKE/out" 2>&1
}
retry() {
  PATH="$WORK/bin:$PATH" GH_TOKEN=x GH_REPO=o/r RUN_ID=77 RETRY_WAIT_SECONDS=0 \
    bash "$RETRY" > "$FAKE/out" 2>&1
}
says() {  # says <label> <file> <text>
  if grep -qF -- "$3" "$FAKE/$2" 2>/dev/null; then ok "$1"
  else bad "$1" "$(tr '\n' '|' < "$FAKE/$2" 2>/dev/null | cut -c1-600) / $(tail -1 "$FAKE/out" 2>/dev/null)"; fi
}
silent() {  # silent <label> <file> <text>: the file is there and lacks it
  if [ -s "$FAKE/$2" ] && ! grep -qF -- "$3" "$FAKE/$2"; then ok "$1"
  else bad "$1" "$(tr '\n' '|' < "$FAKE/$2" 2>/dev/null | cut -c1-600)"; fi
}
did() {  # did <label> <rc> <exactly what was asked of GitHub>
  local got; got=$(cat "$FAKE/did" 2>/dev/null)
  if [ "$2" = 0 ] && [ "$got" = "$3" ]; then ok "$1"
  else bad "$1" "rc=$2 did=[$got] $(tail -2 "$FAKE/out" | tr '\n' '|')"; fi
}

LOST_FUZZ=$(job 1 "two hours of fuzzing" cancelled "" '[]')
LOST_SOAK=$(job 2 "offline soak" cancelled "" '[]')
OK_FUZZ=$(job 1 "two hours of fuzzing" success "GitHub Actions 1" "$RAN")
OK_SOAK=$(job 2 "offline soak" success "GitHub Actions 2" "$RAN")
BAD_FUZZ=$(job 1 "two hours of fuzzing" failure "GitHub Actions 1" "$BROKE")
DEAD_FUZZ=$(job 1 "two hours of fuzzing" failure "GitHub Actions 1" '[]')
CUT_SOAK=$(job 2 "offline soak" cancelled "GitHub Actions 2" "$RAN")
NEVER="never started: no macOS runner available"

echo "########## NIGHTLY ##########"
echo ""
echo "what the issue says"
echo ""

night both-lost "$LOST_FUZZ" "$LOST_SOAK"; report cancelled cancelled
says   "a job that never got a machine is said to have never started" body \
       "| two hours of fuzzing | cancelled | ($NEVER) |"
says   "a night when nothing ran says so above the table" body "Nothing ran"
says   "and says it will be tried again" body "tried once more"

night both-lost-twice "$LOST_FUZZ" "$LOST_SOAK"; report cancelled cancelled 2
says   "the second time, it says that was the retry" body "This was the retry"
silent "and promises no third" body "tried once more"

night one-lost "$OK_FUZZ" "$LOST_SOAK"; report success cancelled
says   "one lost job of two is named" body "| offline soak | cancelled | ($NEVER) |"
silent "and the night is not said to have run nothing" body "Nothing ran"
says   "but what did run is said to have passed" body "Every job that got a machine passed"

night found "$BAD_FUZZ" "$OK_SOAK"; report failure success
says   "a finding still names its failed step" body \
       "| two hours of fuzzing | failure | any artifact with an input is a failure |"
silent "and is not called a night without a machine" body "never started"

night found-and-lost "$BAD_FUZZ" "$LOST_SOAK"; report failure cancelled
says   "a finding beside a lost job names both" body "| offline soak | cancelled | ($NEVER) |"
silent "and nothing excuses the finding" body "Every job that got a machine passed"

night runner-died "$DEAD_FUZZ" "$CUT_SOAK"; report failure cancelled
says   "a runner lost mid-job, or a job cut short, keeps the old words" body \
       "(none: runner lost, timed out or cancelled)"
silent "and is not said to have never started" body "never started"

echo ""
echo "what is tried again"
echo ""

night r-both "$LOST_FUZZ" "$LOST_SOAK"; retry
did "neither job started: the whole night is re-run, once" $? \
    "POST repos/o/r/actions/runs/77/rerun"
night r-one "$OK_FUZZ" "$LOST_SOAK"; retry
did "one job never started: that job alone, not two hours of fuzzing again" $? \
    "POST repos/o/r/actions/jobs/2/rerun"
night r-found "$BAD_FUZZ" "$OK_SOAK"; retry
did "a finding is not re-run: it would only hide" $? ""
night r-died "$DEAD_FUZZ" "$OK_SOAK"; retry
did "nor is a job whose runner died under it" $? ""
night r-found-lost "$BAD_FUZZ" "$LOST_SOAK"; retry
did "a finding beside a lost job: the lost job only" $? \
    "POST repos/o/r/actions/jobs/2/rerun"

night r-again "$LOST_FUZZ" "$LOST_SOAK"
echo '{"id":77,"run_attempt":2,"status":"in_progress"}' > "$FAKE/run.json"; retry
did "somebody re-ran it by hand during the wait: left alone" $? ""
night r-newer "$LOST_FUZZ" "$LOST_SOAK"
echo '{"workflow_runs":[{"id":78}]}' > "$FAKE/newest.json"; retry
did "a newer nightly exists: left alone" $? ""

echo ""
echo "─────────────────────────────────"
finish
