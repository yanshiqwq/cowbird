#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
for file in deploy/*.sh; do bash -n "$file"; done
tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT
export HOME=$tmpdir
source deploy/receive.sh
mkdir -p "$state" "$tmpdir/data"
touch "$tmpdir/compose.yml"
revision=$(printf 'a%.0s' {1..40})
new=sha256:$(printf 'b%.0s' {1..64})
old_id=sha256:$(printf 'c%.0s' {1..64})
log=$tmpdir/log
docker() {
  case "$*" in
    *compose.service*) echo "${svc:-daemon}";;
    *'{{.Id}}'*) echo abc;;
    *' ps -aq '*) echo "${selected:-abc}";;
    *project.config_files*) echo "$tmpdir/compose.yml";;
    *compose.project*) echo demo;;
    *Mounts*) echo "$tmpdir/data";;
    *'config --format json') printf '{"services":{"%s":{"container_name":"%s","volumes":[{"target":"/data","type":"bind","source":"%s"}]}}}' "${svc:-daemon}" "${name:-cowbird-daemon}" "${mount:-$tmpdir/data}";;
    'load '*) echo "Loaded image ID: $new";;
    *org.opencontainers*) echo "$revision";;
    'inspect '*) cat "$tmpdir/id";;
    'tag '*) :;;
    *' up '*)
      if grep -q :previous "$state/image.yml"; then
        echo rollback >> "$log"; echo "$old_id" > "$tmpdir/id"
      else
        echo deploy >> "$log"; echo "$new" > "$tmpdir/id"
      fi;;
    'exec '*) [[ $(cat "$tmpdir/id") == "$old_id" || ${fail:-0} == 0 ]];;
    *) echo "unexpected $*" >&2; exit 2;;
  esac
}
export -f docker
export tmpdir new old_id log
receiver=$PWD/deploy/receive.sh
send() { SSH_ORIGINAL_COMMAND="$1" bash "$receiver" <<< payload; }
digest=$(sha256sum <<< payload | cut -d' ' -f1)
cmd="deploy $revision $digest"
echo "$old_id" > "$tmpdir/id"
send status
if selected=other send status; then exit 1; fi
export name=legacy-bird svc=app
echo "$name" > "$state/container"
send status
if send 'invalid'; then exit 1; fi
if mount="$tmpdir" send "$cmd"; then exit 1; fi
if send "deploy $revision $(printf '0%.0s' {1..64})"; then exit 1; fi
[[ ! -e "$log" ]]
if fail=1 send "$cmd"; then exit 1; fi
[[ $(cat "$log") == $'deploy\nrollback' ]]
send "$cmd"
send "$cmd"
[[ $(cat "$log") == $'deploy\nrollback\ndeploy' ]]
grep -q '"app":' "$state/image.yml"
echo 'deploy tests passed'
