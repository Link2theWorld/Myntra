#!/bin/bash
# One exam vouches for every commit whose block is made of the same files, so
# those files have a name in common, and a pass is an artifact that carries it.
#
#   gate.sh fingerprint <commit>   prints that name
#   gate.sh plan                   decides what a run of concord.yaml sits
#   gate.sh wait                   succeeds once this release's block has passed
#   gate.sh approved               fails unless a person had to agree
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
repo=${GITHUB_REPOSITORY:-}
workflow=concord.yaml
approval=concord-release-override

fingerprint() {
  local paths
  mapfile -t paths < "$here/guard_paths.txt"
  git -C "$here/../.." ls-tree -r "$1" -- "${paths[@]}" | sha256sum | cut -c1-16
}

output() { printf '%s\n' "$1" | tee -a "${GITHUB_OUTPUT:-/dev/null}"; }

note() { printf '%s\n' "$1" | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"; }

# The run that left the pass named $1, or nothing. A fork's run names itself.
passing_run() {
  gh api "repos/$repo/actions/artifacts?name=exam-pass-$1&per_page=50" --jq '
    [.artifacts[]
      | select(.expired | not)
      | .workflow_run
      | select(.head_repository_id == .repository_id)
    ][0].id // ""'
}

plan() {
  local print
  print=$(fingerprint HEAD)
  output "fingerprint=$print"
  if [ "$GITHUB_EVENT_NAME" = schedule ] && [ -n "$(passing_run "nightly-$print")" ]; then
    note '昨晚考过的就是这份代码，今晚不用再考。'
    output 'run=false'
    return
  fi
  output 'run=true'
  # Moments picked by name fit on one machine.
  if [ -n "${MOMENTS:-}" ]; then
    output 'macos=["1/1"]'
    output 'windows=["1/1"]'
  else
    # The account runs five Macs at most, and a release needs one of them.
    output 'macos=["1/2","2/2"]'
    output 'windows=["1/3","2/3","3/3"]'
  fi
}

last_release() {
  gh release list --repo "$repo" --limit 50 --json tagName,isDraft --jq '
    [.[]
      | select(.isDraft | not)
      | .tagName
      | select(startswith("concord-v") and . != env.GITHUB_REF_NAME)
    ][0] // ""'
}

# This commit's own exam of the whole tier. One that failed stands: sitting it
# again until it passes would hide a leak that shows now and then.
own_run() {
  gh run list --repo "$repo" --workflow "$workflow" --commit "$GITHUB_SHA" --limit 20 \
    --json databaseId,event,conclusion,displayTitle --jq '
    [.[]
      | select(.event != "schedule" and .conclusion != "cancelled")
      | select(.displayTitle | startswith("Only ") | not)
    ][0].databaseId // ""'
}

wait_for_pass() {
  local print last changed=true run=''
  print=$(fingerprint HEAD)
  last=$(last_release)
  if [ -n "$last" ]; then
    git -C "$here/../.." fetch --quiet --depth 1 origin "refs/tags/$last:refs/tags/$last"
    [ "$(fingerprint "refs/tags/$last")" != "$print" ] || changed=false
  fi
  output "changed=$changed"

  # A nightly exam can wait for tomorrow; a release cannot wait for a machine.
  gh run list --repo "$repo" --workflow "$workflow" --event schedule --limit 5 \
    --json databaseId,status --jq '.[] | select(.status != "completed") | .databaseId' |
    while read -r id; do gh run cancel --repo "$repo" "$id" || true; done

  # The branch and its tag are pushed together, so the exam may be seconds away.
  for _ in 1 2 3 4 5 6; do
    [ -z "$(passing_run "push-$print")" ] || break
    run=$(own_run || true)
    [ -z "$run" ] || break
    sleep 10
  done
  if [ -z "$run" ] && [ -z "$(passing_run "push-$print")" ]; then
    note '这份代码还没考过，现在补考。'
    gh workflow run "$workflow" --repo "$repo" --ref "$GITHUB_REF_NAME"
    for _ in 1 2 3 4 5 6; do
      sleep 10
      run=$(own_run || true)
      [ -z "$run" ] || break
    done
  fi

  local passed status
  while :; do
    passed=$(passing_run "push-$print" || true)
    if [ -n "$passed" ]; then
      output "run=$passed"
      note "真机考场已通过：https://github.com/$repo/actions/runs/$passed"
      return 0
    fi
    [ -n "$run" ] || run=$(own_run || true)
    status=unknown
    [ -z "$run" ] || status=$(gh run view --repo "$repo" "$run" --json status --jq .status || echo unknown)
    if [ "$status" = completed ]; then
      # The pass may have come in between the two questions.
      [ -z "$(passing_run "push-$print")" ] || continue
      output "run=$run"
      note "真机考场没通过，这一版先不发布。看是哪一刻没过：https://github.com/$repo/actions/runs/$run"
      note '要照发：本页顶上有一条黄色提示，点它右边的按钮，勾上唯一的一项，再点绿色按钮。'
      note '是考场自己出毛病：重跑那次考试，再重跑本任务。'
      return 1
    fi
    sleep 20
  done
}

# GitHub makes up an environment it does not know, without anyone to ask.
approved() {
  local people
  people=$(gh api "repos/$repo/environments/$approval" \
    --jq '[.protection_rules[] | select(.type == "required_reviewers")] | length')
  if [ "$people" = 0 ]; then
    echo "::error::仓库设置里的环境 $approval 还没设审批人，所以不能放行。"
    return 1
  fi
  note '有人看过没通过的成绩单，批准照发。'
}

case "${1:-}" in
  fingerprint) fingerprint "$2" ;;
  plan) plan ;;
  wait) wait_for_pass ;;
  approved) approved ;;
  *) echo "usage: $0 fingerprint <commit> | plan | wait | approved" >&2; exit 64 ;;
esac
