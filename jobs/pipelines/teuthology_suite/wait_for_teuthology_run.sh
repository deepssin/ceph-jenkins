#!/usr/bin/env bash
# Wait for teuthology run completion.
# Required env - VIRTUALENV_PATH, RUN_NAME
set -euo pipefail

: "${VIRTUALENV_PATH:?VIRTUALENV_PATH must be set}"
: "${RUN_NAME:?RUN_NAME must be set}"

if [[ ! "${RUN_NAME}" =~ ^[a-zA-Z0-9._/@:-]+$ ]]; then
  echo "wait_for_teuthology_run.sh: invalid RUN_NAME: ${RUN_NAME}" >&2
  exit 1
fi

WAIT_BIN="${VIRTUALENV_PATH}/bin/teuthology-wait"
if [[ ! -x "${WAIT_BIN}" ]]; then
  echo "wait_for_teuthology_run.sh: teuthology-wait not found: ${WAIT_BIN}" >&2
  exit 1
fi

set +e
wait_output="$("${WAIT_BIN}" --run "${RUN_NAME}" 2>&1)"
wait_rc=$?
set -e

if [[ -n "${wait_output}" ]]; then
  echo "teuthology-wait output:"
  echo "${wait_output}"
fi

if [[ ${wait_rc} -ne 0 ]]; then
  echo "ERROR: teuthology-wait failed for run '${RUN_NAME}' (exit ${wait_rc})" >&2
  exit ${wait_rc}
fi

echo "Run ${RUN_NAME} completed successfully."
