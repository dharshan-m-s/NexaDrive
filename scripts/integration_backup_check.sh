#!/usr/bin/env bash
#
# End-to-end check of the parts of the backup pipeline that this repository can
# run without a phone: a real NexaDrive server, real files on disk, and the real
# HTTP API the Android app uses.
#
# It builds a source tree, uploads every file through the chunk endpoint, then
# compares the stored tree with the source byte for byte. It also proves:
#   * two paths that differ only by case both survive;
#   * a cached manifest checksum is refreshed when a file is rewritten with the
#     same size and its modification time restored;
#   * an interrupted replacement upload is never marked complete and never
#     damages the previous file;
#   * a declared checksum mismatch is refused and leaves the old file intact.
#
# Usage: scripts/integration_backup_check.sh
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
server_bin="${SERVER_BIN:-$repo_root/server/target/debug/nexadrive-server}"
if [[ -z "${SERVER_BIN:-}" ]]; then
  echo "Building the server first..."
  (cd "$repo_root/server" && cargo build --quiet)
fi
if [[ ! -x "$server_bin" ]]; then
  echo "Server binary not found at $server_bin" >&2
  exit 1
fi

if ! command -v jq >/dev/null 2>&1; then
  echo "jq is required" >&2
  exit 1
fi

work="$(mktemp -d)"
# A free port, so a NexaDrive instance that is already running is untouched.
free_port() {
  python3 - <<'PY'
import socket
s = socket.socket()
s.bind(('127.0.0.1', 0))
print(s.getsockname()[1])
s.close()
PY
}
port="${NEXADRIVE_TEST_PORT:-$(free_port)}"
url="http://127.0.0.1:$port"
server_pid=""

cleanup() {
  if [[ -n "$server_pid" ]]; then
    kill "$server_pid" 2>/dev/null || true
    wait "$server_pid" 2>/dev/null || true
  fi
  rm -rf "$work"
}
trap cleanup EXIT

export DATABASE_PATH="$work/data/nexadrive.db"
export STORAGE_ROOT="$work/storage"
export ADMIN_USERNAME="admin"
export ADMIN_PASSWORD="integration-password"
export BIND_ADDR="127.0.0.1:$port"
export PUBLIC_URL="$url"
# The admin console would otherwise take 127.0.0.1:8090, which a running
# NexaDrive instance may hold.
export CONSOLE_BIND_ADDR="127.0.0.1:$(free_port)"
export MAX_UPLOAD_BYTES="$((64 * 1024 * 1024))"
mkdir -p "$work/data" "$work/storage" "$work/source"

start_server() {
  for attempt in 1 2 3; do
    "$server_bin" >"$work/server.log" 2>&1 &
    server_pid=$!
    for _ in $(seq 1 100); do
      if curl -fsS "$url/health" >/dev/null 2>&1; then
        return 0
      fi
      if ! kill -0 "$server_pid" 2>/dev/null; then
        break
      fi
      sleep 0.1
    done
    if grep -q "Address already in use" "$work/server.log" 2>/dev/null; then
      wait "$server_pid" 2>/dev/null || true
      port="$(free_port)"
      url="http://127.0.0.1:$port"
      export BIND_ADDR="127.0.0.1:$port"
      export PUBLIC_URL="$url"
      export CONSOLE_BIND_ADDR="127.0.0.1:$(free_port)"
      continue
    fi
    echo "server did not start; log:" >&2
    cat "$work/server.log" >&2
    exit 1
  done
  echo "server did not start after retries" >&2
  exit 1
}

stop_server() {
  kill "$server_pid" 2>/dev/null || true
  wait "$server_pid" 2>/dev/null || true
  server_pid=""
}

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

urlencode() {
  jq -rn --arg v "$1" '$v|@uri'
}

pass() {
  echo "ok  - $*"
}

start_server

token="$(curl -fsS -X POST "$url/api/auth/login" \
  -H 'content-type: application/json' \
  -d '{"username":"admin","password":"integration-password","device_name":"integration","platform":"linux"}' |
  jq -r .token)"
[[ -n "$token" && "$token" != "null" ]] || fail "login did not return a token"
auth=(-H "Authorization: Bearer $token")

create_folder() {
  curl -fsS -X POST "$url/api/folders" "${auth[@]}" \
    -H 'content-type: application/json' \
    -d "{\"path\":\"$1\"}" >/dev/null
}

# Uploads one file in chunks. Arguments: source file, remote folder, name.
upload_file() {
  local source="$1" folder="$2" name="$3"
  local size checksum upload_id offset chunk
  size="$(stat -c %s "$source")"
  checksum="$(sha256sum "$source" | cut -d' ' -f1)"
  upload_id="$(cat /proc/sys/kernel/random/uuid)"
  offset=0
  while ((offset < size || (size == 0 && offset == 0))); do
    chunk=$((size - offset))
    ((chunk > 7000000)) && chunk=7000000
    head -c "$chunk" < <(tail -c +$((offset + 1)) "$source") >"$work/chunk.bin"
    local answer
    answer="$(curl -fsS -X POST \
      "$url/api/uploads/chunk?upload_id=$upload_id&path=$(urlencode "$folder")&name=$(urlencode "$name")&offset=$offset&total=$size&checksum=$checksum" \
      "${auth[@]}" \
      --data-binary "@$work/chunk.bin")"
    offset=$((offset + chunk))
    if ((offset >= size)); then
      [[ "$(echo "$answer" | jq -r .status)" == "completed" ]] ||
        fail "upload of $folder/$name did not complete"
      [[ "$(echo "$answer" | jq -r .checksum_sha256)" == "$checksum" ]] ||
        fail "upload of $folder/$name reported a different checksum"
    fi
    ((size == 0)) && break
    [[ "$(echo "$answer" | jq -r .status)" == "completed" ]] && break
  done
}

# ---------------------------------------------------------------- source tree
# Three independent folders, nested directories, the same file name in two
# directories, a case pair, an empty directory, and one large file.
mkdir -p "$work/source/Backup A/Nested" "$work/source/Backup B/sub" \
  "$work/source/Backup C" "$work/source/Backup A/Empty"
printf 'alpha one\n' >"$work/source/Backup A/one.txt"
printf 'alpha two\n' >"$work/source/Backup A/Nested/two.txt"
printf 'same name, first\n' >"$work/source/Backup A/Nested/same.txt"
printf 'same name, second\n' >"$work/source/Backup B/sub/same.txt"
printf 'upper case\n' >"$work/source/Backup B/IMG_0001.jpg"
printf 'lower case\n' >"$work/source/Backup B/img_0001.jpg"
printf 'three\n' >"$work/source/Backup C/three.txt"
head -c 20000000 /dev/urandom >"$work/source/Backup C/large.bin"

create_folder "Backup A"
create_folder "Backup A/Nested"
create_folder "Backup A/Empty"
create_folder "Backup B"
create_folder "Backup B/sub"
create_folder "Backup C"

# Every file is pushed through the same API the phone uses.
upload_file "$work/source/Backup A/one.txt" "Backup A" "one.txt"
upload_file "$work/source/Backup A/Nested/two.txt" "Backup A/Nested" "two.txt"
upload_file "$work/source/Backup A/Nested/same.txt" "Backup A/Nested" "same.txt"
upload_file "$work/source/Backup B/sub/same.txt" "Backup B/sub" "same.txt"
upload_file "$work/source/Backup B/IMG_0001.jpg" "Backup B" "IMG_0001.jpg"
upload_file "$work/source/Backup B/img_0001.jpg" "Backup B" "img_0001.jpg"
upload_file "$work/source/Backup C/three.txt" "Backup C" "three.txt"
upload_file "$work/source/Backup C/large.bin" "Backup C" "large.bin"

user_id="$(curl -fsS "$url/api/me" "${auth[@]}" | jq -r .id)"
stored="$work/storage/$user_id"

# The stored tree must match the source tree exactly (empty directory included).
if diff -r "$work/source" "$stored" >"$work/diff.txt" 2>&1; then
  pass "the stored tree matches the source tree byte for byte"
else
  cat "$work/diff.txt" >&2
  fail "the stored tree differs from the source tree"
fi

upper_stored="$(sha256sum "$stored/Backup B/IMG_0001.jpg" | cut -d' ' -f1)"
upper_source="$(sha256sum "$work/source/Backup B/IMG_0001.jpg" | cut -d' ' -f1)"
[[ "$upper_stored" == "$upper_source" ]] || fail "IMG_0001.jpg has the wrong content"
lower_stored="$(sha256sum "$stored/Backup B/img_0001.jpg" | cut -d' ' -f1)"
lower_source="$(sha256sum "$work/source/Backup B/img_0001.jpg" | cut -d' ' -f1)"
[[ "$lower_stored" == "$lower_source" ]] || fail "img_0001.jpg has the wrong content"
pass "both case-distinct paths are stored separately"

# The manifest must report the same checksums as the files on disk.
manifest="$(curl -fsS "$url/api/sync/manifest?device_id=11111111-1111-1111-1111-111111111111" "${auth[@]}")"
echo "$manifest" | jq -e '.entries | length > 0' >/dev/null || fail "empty manifest"
for entry in "Backup A/one.txt" "Backup B/IMG_0001.jpg" "Backup B/img_0001.jpg" "Backup C/large.bin"; do
  reported="$(echo "$manifest" | jq -r --arg p "$entry" '.entries[] | select(.path==$p) | .sha256')"
  actual="$(sha256sum "$stored/$entry" | cut -d' ' -f1)"
  [[ "$reported" == "$actual" ]] || fail "manifest checksum for $entry is $reported, disk is $actual"
done
pass "the manifest reports the real checksum of every checked file"

# --------------------------------------------- cached checksum must refresh
# Rewrite a file with the same size, then restore its modification time. Only
# the file identity can show that the content changed.
ref="$work/source/Backup A/one.txt"
printf 'omega one\n' >"$stored/Backup A/one.txt" # same length as "alpha one\n"
touch -r "$ref" "$stored/Backup A/one.txt"
refreshed="$(curl -fsS "$url/api/sync/manifest?device_id=11111111-1111-1111-1111-111111111111" "${auth[@]}" |
  jq -r '.entries[] | select(.path=="Backup A/one.txt") | .sha256')"
expected="$(sha256sum "$stored/Backup A/one.txt" | cut -d' ' -f1)"
[[ "$refreshed" == "$expected" ]] ||
  fail "the manifest reused a stale checksum after a same-size rewrite"
[[ "$refreshed" != "$(sha256sum "$ref" | cut -d' ' -f1)" ]] ||
  fail "the rewrite test did not change the file"
pass "a same-size rewrite with a restored timestamp is rehashed"

# ------------------------------------- interrupted replacement must not pass
v1="$work/source/Backup C/three.txt"
printf 'old-version' >"$stored/Backup C/replaced.txt"
replacement="$work/replace.txt"
printf 'new-version' >"$replacement"
new_sum="$(sha256sum "$replacement" | cut -d' ' -f1)"
replace_id="$(cat /proc/sys/kernel/random/uuid)"
head -c 6 "$replacement" >"$work/part.bin"
curl -fsS -X POST \
  "$url/api/uploads/chunk?upload_id=$replace_id&path=Backup%20C&name=replaced.txt&offset=0&total=11&checksum=$new_sum" \
  "${auth[@]}" --data-binary "@$work/part.bin" >/dev/null

# Crash while the replacement is still in staging.
stop_server
start_server
token="$(curl -fsS -X POST "$url/api/auth/login" \
  -H 'content-type: application/json' \
  -d '{"username":"admin","password":"integration-password"}' | jq -r .token)"
auth=(-H "Authorization: Bearer $token")

status="$(curl -fsS "$url/api/uploads/status?upload_id=$replace_id" "${auth[@]}" | jq -r .status)"
[[ "$status" != "completed" ]] ||
  fail "an interrupted replacement was marked completed"
[[ "$(cat "$stored/Backup C/replaced.txt")" == "old-version" ]] ||
  fail "the interrupted replacement damaged the previous file"
pass "an interrupted replacement is not completed and the old file survives"

# Resume the replacement and let it finish.
tail -c +7 "$replacement" >"$work/rest.bin"
answer="$(curl -fsS -X POST \
  "$url/api/uploads/chunk?upload_id=$replace_id&path=Backup%20C&name=replaced.txt&offset=6&total=11&checksum=$new_sum" \
  "${auth[@]}" --data-binary "@$work/rest.bin")"
[[ "$(echo "$answer" | jq -r .status)" == "completed" ]] ||
  fail "the resumed replacement did not complete"
[[ "$(sha256sum "$stored/Backup C/replaced.txt" | cut -d' ' -f1)" == "$new_sum" ]] ||
  fail "the resumed replacement stored the wrong content"
pass "the resumed replacement completes with the right checksum"

# ------------------------------------------- a wrong declared checksum is refused
wrong_id="$(cat /proc/sys/kernel/random/uuid)"
before="$(sha256sum "$stored/Backup C/replaced.txt" | cut -d' ' -f1)"
printf 'corrupt' >"$work/bad.bin"
code="$(curl -s -o "$work/bad-answer.json" -w '%{http_code}' -X POST \
  "$url/api/uploads/chunk?upload_id=$wrong_id&path=Backup%20C&name=replaced.txt&offset=0&total=7&checksum=0000000000000000000000000000000000000000000000000000000000000000" \
  "${auth[@]}" --data-binary "@$work/bad.bin")"
[[ "$code" == "409" ]] || fail "a wrong checksum was accepted (HTTP $code)"
[[ "$(sha256sum "$stored/Backup C/replaced.txt" | cut -d' ' -f1)" == "$before" ]] ||
  fail "a refused upload damaged the existing file"
pass "a mismatched declared checksum is refused and the old file survives"

echo
echo "All integration checks passed."
