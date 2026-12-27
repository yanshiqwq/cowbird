#!/usr/bin/env bash
set -euo pipefail
umask 077
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
printf '%s\n' "${DEPLOY_KEY:?}" > "$tmp/key"
printf 'cowbird-host %s\n' "${HOST_KEY:?}" > "$tmp/hosts"
unset DEPLOY_KEY HOST_KEY
ssh_args=(-T -o BatchMode=yes -o IdentitiesOnly=yes -o ConnectTimeout=15
  -o ServerAliveInterval=15 -o ServerAliveCountMax=4 -o HostKeyAlias=cowbird-host
  -o StrictHostKeyChecking=yes -o UserKnownHostsFile="$tmp/hosts"
  -i "$tmp/key" -p "${PORT:?}" -- "${TARGET:?}")
ssh "${ssh_args[@]}" status
id=$(docker image inspect "cowbird:$GITHUB_SHA" --format '{{.Id}}')
docker save "$id" | gzip -1 > "$tmp/image.gz"
digest=$(sha256sum "$tmp/image.gz" | cut -d' ' -f1)
head=$(gh api "repos/$GITHUB_REPOSITORY/commits/main" --jq .sha)
if [[ "$head" != "$GITHUB_SHA" ]]; then echo 'main 已更新，跳过旧提交'; exit 0; fi
ssh "${ssh_args[@]}" "deploy $GITHUB_SHA $digest" < "$tmp/image.gz"
