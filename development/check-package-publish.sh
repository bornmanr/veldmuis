#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "${script_dir}/.." && pwd)"
temp_root="$(mktemp -d -t veldmuis-package-publish-check.XXXXXX)"
fake_bin="${temp_root}/bin"
fake_log="${temp_root}/aws.log"
bucket_dir="${temp_root}/bucket"
repos_root="${temp_root}/repos"
build_root="${temp_root}/r2-build"
xdg_cache="${temp_root}/xdg-cache"

cleanup() {
  [[ -n "${temp_root}" && "${temp_root}" == /tmp/veldmuis-package-publish-check.* ]] || return 0
  rm -rf -- "${temp_root}"
}
trap cleanup EXIT

log() {
  printf '[check-package-publish] %s\n' "$*"
}

fail() {
  printf '[check-package-publish] ERROR: %s\n' "$*" >&2
  exit 1
}

mkdir -p "${fake_bin}"

cat > "${fake_bin}/aws" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

printf '%s\n' "$*" >> "${FAKE_AWS_LOG}"

bucket_dir="${FAKE_BUCKET_DIR}"
service="${1:-}"
shift || true
subcommand="${1:-}"
shift || true

bucket_path() {
  local uri="$1"
  local key="${uri#s3://}"
  key="${key#*/}"
  printf '%s/%s' "${bucket_dir}" "${key}"
}

positionals=()
excludes=()
delete_flag=0
prefix=""
key=""

case "${service}:${subcommand}" in
  s3:cp)
    while (($# > 0)); do
      case "$1" in
        --endpoint-url|--cache-control|--exclude|--include)
          shift 2
          ;;
        --only-show-errors|--recursive|--size-only|--delete)
          shift
          ;;
        *)
          positionals+=("$1")
          shift
          ;;
      esac
    done
    source_path="${positionals[0]}"
    destination="${positionals[1]}"
    if [[ -d "${source_path}" ]]; then
      printf 'refusing to copy a directory recursively: %s\n' "${source_path}" >&2
      exit 1
    fi
    target_key="${destination#s3://*/}"
    if [[ -n "${FAKE_AWS_DROP_SUBSTRING:-}" && "${target_key}" == *"${FAKE_AWS_DROP_SUBSTRING}"* ]]; then
      exit 0
    fi
    target_path="${bucket_dir}/${target_key}"
    mkdir -p "$(dirname "${target_path}")"
    cp -f "${source_path}" "${target_path}"
    ;;
  s3:sync)
    while (($# > 0)); do
      case "$1" in
        --endpoint-url|--cache-control|--exclude|--include)
          shift 2
          ;;
        --size-only|--only-show-errors)
          shift
          ;;
        --delete)
          delete_flag=1
          shift
          ;;
        --*)
          if [[ "$1" == --exclude=* ]]; then
            excludes+=("${1#--exclude=}")
          fi
          shift
          ;;
        *)
          positionals+=("$1")
          shift
          ;;
      esac
    done
    source_dir="${positionals[0]}"
    destination="${positionals[1]}"
    target_prefix="${destination#s3://*/}"
    target_root="${bucket_dir}/${target_prefix}"
    mkdir -p "${target_root}"
    declare -A keep=()
    while IFS= read -r -d '' file_path; do
      relative="${file_path#"${source_dir}/"}"
      keep["${relative}"]=1
      excluded=0
      for pattern in "${excludes[@]}"; do
        # shellcheck disable=SC2053
        if [[ "${relative}" == ${pattern} ]]; then
          excluded=1
          break
        fi
      done
      if ((excluded)); then
        continue
      fi
      if [[ "${FAKE_AWS_SYNC_NO_UPLOAD:-0}" == "1" && ! -e "${target_root}/${relative}" ]]; then
        continue
      fi
      mkdir -p "$(dirname "${target_root}/${relative}")"
      cp -f "${file_path}" "${target_root}/${relative}"
    done < <(find "${source_dir}" -type f -print0)
    if ((delete_flag)); then
      while IFS= read -r -d '' remote_path; do
        relative="${remote_path#"${target_root}/"}"
        if [[ -z "${keep["${relative}"]+present}" ]]; then
          rm -f "${remote_path}"
        fi
      done < <(find "${target_root}" -type f -print0)
    fi
    ;;
  s3api:list-objects-v2)
    while (($# > 0)); do
      case "$1" in
        --prefix)
          prefix="$2"
          shift 2
          ;;
        --bucket|--endpoint-url|--query|--output)
          shift 2
          ;;
        *)
          printf 'unexpected list-objects-v2 option: %s\n' "$1" >&2
          exit 1
          ;;
      esac
    done
    if [[ -d "${bucket_dir}/${prefix}" ]]; then
      while IFS= read -r -d '' file_path; do
        relative="${file_path#"${bucket_dir}/${prefix}"}"
        size="$(stat -c %s "${file_path}")"
        printf '%s%s\t%s\n' "${prefix}" "${relative}" "${size}"
      done < <(find "${bucket_dir}/${prefix}" -type f -print0 | sort -z)
    fi
    ;;
  s3api:delete-object)
    while (($# > 0)); do
      case "$1" in
        --key)
          key="$2"
          shift 2
          ;;
        --bucket|--endpoint-url)
          shift 2
          ;;
        *)
          shift
          ;;
      esac
    done
    rm -f "${bucket_dir}/${key}"
    ;;
  s3api:head-object)
    while (($# > 0)); do
      case "$1" in
        --key)
          key="$2"
          shift 2
          ;;
        --bucket|--endpoint-url|--query|--output)
          shift 2
          ;;
        *)
          shift
          ;;
      esac
    done
    if [[ ! -f "${bucket_dir}/${key}" ]]; then
      printf 'An error occurred (404) when calling the HeadObject operation: Not Found\n' >&2
      exit 254
    fi
    stat -c %s "${bucket_dir}/${key}"
    ;;
  *)
    printf 'unexpected fake aws invocation: %s %s\n' "${service}" "${subcommand}" >&2
    exit 1
    ;;
esac
EOF
chmod +x "${fake_bin}/aws"

cat > "${fake_bin}/curl" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "${fake_bin}/curl"

create_repo() {
  local repo_name="$1"
  shift
  local repo_dir="${repos_root}/${repo_name}/os/x86_64"
  local name file_name
  mkdir -p "${repo_dir}"

  for name in "$@"; do
    printf 'payload-%s\n' "${name}" > "${repo_dir}/${name}.pkg.tar.zst"
    printf 'signature-%s\n' "${name}" > "${repo_dir}/${name}.pkg.tar.zst.sig"
  done

  for file_name in \
    "${repo_name}.db" \
    "${repo_name}.db.sig" \
    "${repo_name}.db.tar.gz" \
    "${repo_name}.db.tar.gz.sig" \
    "${repo_name}.files" \
    "${repo_name}.files.sig" \
    "${repo_name}.files.tar.gz" \
    "${repo_name}.files.tar.gz.sig"
  do
    printf '%s\n' "${file_name}" > "${repo_dir}/${file_name}"
  done
}

run_publish() {
  local drop_substring="${1:-}"
  local sync_no_upload="${2:-0}"

  (
    export PATH="${fake_bin}:${PATH}"
    export FAKE_AWS_LOG="${fake_log}"
    export FAKE_BUCKET_DIR="${bucket_dir}"
    export FAKE_AWS_DROP_SUBSTRING="${drop_substring}"
    export FAKE_AWS_SYNC_NO_UPLOAD="${sync_no_upload}"
    export CF_R2_PACKAGE_ACCESS_KEY_ID="test-access-key"
    export CF_R2_PACKAGE_SECRET_ACCESS_KEY="test-secret-key"
    export CF_R2_PACKAGE_BUCKET="veldmuis-packages"
    export CF_R2_ENDPOINT_URL="https://r2.example.invalid"
    export PACKAGE_BASE_URL="https://packages.example.invalid"
    export R2_PACKAGE_BUILD_ROOT="${build_root}"
    export REPOS_ROOT="${repos_root}"
    export XDG_CACHE_HOME="${xdg_cache}"
    export R2_RETRY_BASE_DELAY_SECONDS=0
    export R2_RETRY_MAX_DELAY_SECONDS=0
    export R2_VERIFY_ATTEMPTS=1
    export R2_VERIFY_CURL_RETRIES=1
    export R2_VERIFY_CURL_RETRY_DELAY_SECONDS=0
    "${repo_root}/development/publish-r2-package-repo.sh"
  )
}

test_uploads_each_payload_and_verifies_it() {
  local legacy_pkg="veldmuis-nvidia-legacy-20260619-5-any+build20261228015933"
  local stale_key="veldmuis-extra/os/x86_64/veldmuis-stale-1-x86_64+build1.pkg.tar.zst"

  : > "${fake_log}"
  mkdir -p "${bucket_dir}/veldmuis-extra/os/x86_64"
  printf 'stale\n' > "${bucket_dir}/${stale_key}"
  run_publish >/dev/null || fail "publish failed for a complete payload set"

  grep -qF "s3 cp ${build_root}/staging/veldmuis-extra/os/x86_64/${legacy_pkg}.pkg.tar.zst s3://veldmuis-packages/veldmuis-extra/os/x86_64/${legacy_pkg}.pkg.tar.zst" "${fake_log}" \
    || fail "payload was not uploaded with an explicit per-file s3 cp"
  [[ -f "${bucket_dir}/veldmuis-extra/os/x86_64/${legacy_pkg}.pkg.tar.zst" ]] \
    || fail "uploaded payload is missing from the bucket"
  [[ ! -e "${bucket_dir}/${stale_key}" ]] \
    || fail "superseded payload was not pruned"
  grep -qF "s3api delete-object --bucket veldmuis-packages --key ${stale_key}" "${fake_log}" \
    || fail "superseded payload was not deleted explicitly"
  if grep -q '^s3 sync ' "${fake_log}"; then
    fail "publish should not use s3 sync for pruning"
  fi
  [[ ! -e "${bucket_dir}/veldmuis-extra/os/x86_64/${legacy_pkg}.pkg.tar.zst.part" ]] \
    || fail "unexpected partial file in the bucket"
  log "Uploads payloads explicitly, prunes superseded objects, and verifies the bucket"
}

test_missing_payload_fails_before_metadata() {
  local legacy_pkg="veldmuis-nvidia-legacy-20260619-5-any+build20261228015933"
  local output="${temp_root}/missing-payload.err"
  local exit_code=0

  rm -rf "${bucket_dir}" "${build_root}"
  : > "${fake_log}"
  exit_code=0
  run_publish "${legacy_pkg}.pkg.tar.zst" 1 >"${output}" 2>&1 || exit_code=$?
  ((exit_code != 0)) || fail "publish succeeded even though a payload never reached the bucket"
  grep -qF "Published payload missing from bucket: veldmuis-extra/os/x86_64/${legacy_pkg}.pkg.tar.zst" "${output}" \
    || fail "missing payload failure did not name the missing object"
  [[ ! -f "${bucket_dir}/veldmuis-extra/os/x86_64/veldmuis-extra.db" ]] \
    || fail "extra metadata was published despite the missing payload"
  log "Fails publish before metadata when a payload is missing from the bucket"
}

create_repo veldmuis-core "veldmuis-base-20260305-6-any+build20261228015933" "veldmuis-skemer-0.2.11-4-x86_64+build20261228015933"
create_repo veldmuis-extra "veldmuis-nvidia-legacy-20260619-5-any+build20261228015933" "veldmuis-proton-11.0.20261221-1-x86_64+build20261228015933"

test_uploads_each_payload_and_verifies_it
test_missing_payload_fails_before_metadata

printf '[check-package-publish] Package repo publishing uploads and verifies every payload object.\n'
