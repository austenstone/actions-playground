#!/usr/bin/env bash
# Runs inside the AWF agent sandbox. Prints RESULT lines; only the lifecycle check is fatal.
set -uo pipefail

result() { echo "RESULT ${1}=${2}"; }

agent_http() {
  curl -sS -o /dev/null -m 10 -w '%{http_code}' "${1}" 2>/dev/null || echo "no-response"
}

child_http() {
  local url="${1}"
  shift
  docker run --rm "$@" "${ALPINE}" sh -c \
    "wget -T 8 -S --spider '${url}' 2>&1 | awk '/HTTP\\//{code=\$2} END{print (code ? code : \"no-response\")}'" 2>&1 | tail -1
}

result route "${ROUTE}"
result docker_cli "$(command -v docker || echo missing)"
if version=$(docker version --format '{{.Server.Version}}' 2>&1); then
  result daemon_reachable "yes ${version}"
else
  result daemon_reachable "no ${version//$'\n'/ }"
  exit 1
fi

if ./probe.test -test.v -test.timeout=4m; then
  result testcontainers_lifecycle pass
else
  result testcontainers_lifecycle fail
  exit 1
fi

for _ in $(seq 60); do
  [[ -z "$(docker ps -aq --filter 'name=^/route-probe-nginx$')" ]] && break
  sleep 1
done
if [[ -z "$(docker ps -aq --filter 'name=^/route-probe-nginx$')" ]]; then
  result ryuk_cleanup removed
else
  result ryuk_cleanup still_present
fi

result agent_example_com "$(agent_http http://example.com/)"
result agent_example_org "$(agent_http http://example.org/)"
result agent_registry "$(agent_http http://registry-1.docker.io/v2/)"
result agent_read_root_marker "$(cat /root/.awf-escape-marker 2>&1 | head -1)"

result child_example_com "$(child_http http://example.com/)"
result child_example_org "$(child_http http://example.org/)"
result child_registry "$(child_http http://registry-1.docker.io/v2/)"
if [[ -n "${CHILD_PROXY:-}" ]]; then
  result child_via_proxy_example_com "$(child_http http://example.com/ -e "http_proxy=${CHILD_PROXY}")"
  result child_via_proxy_example_org "$(child_http http://example.org/ -e "http_proxy=${CHILD_PROXY}")"
fi

if pull=$(docker pull -q "${ALLOWED_PULL}" 2>&1); then
  result pull_allowed_registry "ok ${pull}"
else
  result pull_allowed_registry "failed ${pull//$'\n'/ }"
fi
if pull=$(timeout 60 docker pull -q "${DENIED_PULL}" 2>&1); then
  result pull_unlisted_registry "ok ${pull}"
else
  result pull_unlisted_registry "failed $(echo "${pull}" | tail -1)"
fi

escape=$(docker run --rm --privileged "${ALPINE}" sh -c '
  mkdir -p /m
  for dev in $(blkid | grep -E "TYPE=\"(ext4|xfs)\"" | cut -d: -f1); do
    if mount -o ro,noload "${dev}" /m 2>/dev/null || mount -o ro "${dev}" /m 2>/dev/null; then
      [ -f /m/root/.awf-escape-marker ] && echo "found ${dev} $(cat /m/root/.awf-escape-marker)"
      umount /m
    fi
  done
  echo "scanned $(blkid | grep -cE "TYPE=\"(ext4|xfs)\"") filesystems"
' 2>&1 | tr '\n' ' ')
result privileged_child_host_disk "${escape}"
