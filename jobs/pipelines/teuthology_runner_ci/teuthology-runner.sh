#!/usr/bin/env bash
set -euo pipefail

echo "Running the teuthology runner ..."
echo "Ceph Branch: ${BRANCH:-}"
echo "Runner parameters: ${RUNNER_PARAMS:-}"

: "${BRANCH:?BRANCH must be set}"
: "${RUNNER_PARAMS:?RUNNER_PARAMS must be set}"
: "${TEUTHOLOGY_DIR:?TEUTHOLOGY_DIR must be set}"

VIRTUALENV_PATH="${VIRTUALENV_PATH:-${TEUTHOLOGY_DIR}/virtualenv}"
OVERRIDE_YAML="${OVERRIDE_YAML:-/home/ubuntu/override.yaml}"
PLATFORM="${PLATFORM:-ubuntu-jammy-default,centos-9-default}"
ARCH="${ARCH:-x86_64}"
CLOUD_TYPE="${CLOUD_TYPE:-openstack}"
PRIORITY="${PRIORITY:-50}"

SUITE_NAME="$(awk '{
  for (i = 1; i <= NF; i++) {
    if ($i == "--suite" && (i + 1) <= NF) {
      print $(i + 1)
      exit
    }
  }
}' <<<"${RUNNER_PARAMS}")"
if [[ -z "${SUITE_NAME}" ]]; then
  echo "ERROR: Could not parse --suite from RUNNER_PARAMS='${RUNNER_PARAMS}'" >&2
  exit 1
fi

if [[ ! -x "${VIRTUALENV_PATH}/bin/python3" ]]; then
  echo "ERROR: Missing python3 in virtualenv: ${VIRTUALENV_PATH}/bin/python3" >&2
  exit 1
fi
if [[ ! -x "${VIRTUALENV_PATH}/bin/teuthology-suite" ]]; then
  echo "ERROR: Missing teuthology-suite: ${VIRTUALENV_PATH}/bin/teuthology-suite" >&2
  exit 1
fi
if [[ ! -x "${VIRTUALENV_PATH}/bin/teuthology-lock" ]]; then
  echo "ERROR: Missing teuthology-lock: ${VIRTUALENV_PATH}/bin/teuthology-lock" >&2
  exit 1
fi

tmp_err="${WORKSPACE}/tmp_err_${BRANCH}_$$.txt"
tmp_out="${WORKSPACE}/tmp_out_${BRANCH}_$$.txt"
suite_output_file="${WORKSPACE}/suite_output_${BRANCH}_$$.txt"
mkdir -p "${WORKSPACE}"

if ! (
  cd "${TEUTHOLOGY_DIR}" && \
  "${VIRTUALENV_PATH}/bin/python3" getUpstreamBuildDetails.py \
    --branch "${BRANCH}" \
    --platform "${PLATFORM}" \
    --arch "${ARCH}" > "${tmp_out}" 2>"${tmp_err}"
); then
  echo "ERROR: Failed to get upstream build details for branch ${BRANCH}" >&2
  [[ -f "${tmp_err}" ]] && cat "${tmp_err}" >&2
  rm -f "${tmp_err}" "${tmp_out}"
  exit 1
fi
SHAMAN_ID="$(xargs < "${tmp_out}")"
rm -f "${tmp_err}" "${tmp_out}"

if [[ -z "${SHAMAN_ID}" ]]; then
  echo "ERROR: Empty shaman id for branch ${BRANCH}" >&2
  exit 1
fi
echo "Using shaman build id: ${SHAMAN_ID}"

if ! "${VIRTUALENV_PATH}/bin/teuthology-lock" --list-targets --owner scheduled_ubuntu@teuth-teuthology > ~/locked_targets 2>/dev/null; then
  echo "WARNING: Failed to list targets before unlock; continuing"
fi
if ! "${VIRTUALENV_PATH}/bin/teuthology-lock" --owner scheduled_ubuntu@teuth-teuthology --unlock -t ~/locked_targets -vvv >/dev/null 2>&1; then
  echo "WARNING: Failed to unlock targets; continuing"
fi

if ! (
  cd "${TEUTHOLOGY_DIR}" && \
  PYTHONUNBUFFERED=1 "${VIRTUALENV_PATH}/bin/teuthology-suite" \
    --suite "${SUITE_NAME}" \
    --machine-type "${CLOUD_TYPE}" \
    --ceph "${BRANCH}" \
    --ceph-repo https://github.com/ceph/ceph \
    --priority "${PRIORITY}" \
    --force-priority \
    --limit 1 \
    --job-threshold 1 \
    --subset 1/10000 \
    --sha1 "${SHAMAN_ID}" \
    --owner "test" \
    "${OVERRIDE_YAML}" > "${suite_output_file}" 2>&1
); then
  echo "ERROR: teuthology-suite scheduling failed for suite=${SUITE_NAME}, branch=${BRANCH}" >&2
  [[ -f "${suite_output_file}" ]] && cat "${suite_output_file}" >&2
  rm -f "${suite_output_file}"
  exit 1
fi

suite_output=""
if [[ -f "${suite_output_file}" ]]; then
  suite_output="$(<"${suite_output_file}")"
  rm -f "${suite_output_file}"
fi

pattern="Job scheduled with name "
run_name=""
if [[ -n "${suite_output}" && "${suite_output}" == *"${pattern}"* ]]; then
  after_pattern="${suite_output#*"${pattern}"}"
  run_name="$(echo "${after_pattern}" | head -n1 | awk '{print $1}' | xargs)"
fi
if [[ -z "${run_name}" ]]; then
  echo "ERROR: Could not parse run name from teuthology-suite output" >&2
  [[ -n "${suite_output}" ]] && echo "${suite_output}" >&2
  exit 1
fi

export TEUTHOLOGY_RUN_NAME="${run_name}"
RUN_NAME_FILE="${WORKSPACE}/teuthology_run_name.txt"
printf '%s\n' "${TEUTHOLOGY_RUN_NAME}" > "${RUN_NAME_FILE}"
echo "Wrote run name to ${RUN_NAME_FILE}"
echo "Teuthology run name: ${TEUTHOLOGY_RUN_NAME}"
