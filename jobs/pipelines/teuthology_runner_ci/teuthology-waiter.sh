#!/usr/bin/env bash
set -euo pipefail

echo "Waiting for the teuthology runner to complete ..."

: "${TEUTHOLOGY_DIR:?TEUTHOLOGY_DIR must be set}"

VIRTUALENV_PATH="${VIRTUALENV_PATH:-${TEUTHOLOGY_DIR}/virtualenv}"
WAIT_BIN="${VIRTUALENV_PATH}/bin/teuthology-wait"
if [[ ! -x "${WAIT_BIN}" ]]; then
  echo "ERROR: teuthology-wait not found: ${WAIT_BIN}" >&2
  exit 1
fi

if [[ -z "${TEUTHOLOGY_RUN_NAME:-}" ]]; then
  RUN_NAME_FILE="${WORKSPACE}/teuthology_run_name.txt"
  if [[ -f "${RUN_NAME_FILE}" ]]; then
    TEUTHOLOGY_RUN_NAME="$(tr -d '\r\n' < "${RUN_NAME_FILE}")"
  fi
fi
: "${TEUTHOLOGY_RUN_NAME:?TEUTHOLOGY_RUN_NAME must be set}"

echo "Teuthology run name: ${TEUTHOLOGY_RUN_NAME}"

set +e
wait_output="$("${WAIT_BIN}" --run "${TEUTHOLOGY_RUN_NAME}" 2>&1)"
wait_rc=$?
set -e

[[ -n "${wait_output}" ]] && echo "${wait_output}"
if [[ ${wait_rc} -ne 0 ]]; then
  echo "ERROR: teuthology-wait failed for run ${TEUTHOLOGY_RUN_NAME} (exit ${wait_rc})" >&2
  exit ${wait_rc}
fi
