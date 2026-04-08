#!/usr/bin/env bash
#
# Shell script conversion of runSuiteForBranch() from Jenkinsfile.
# Usage: ./run_suite_for_branch.sh [branch]
#   branch defaults to "main" if not provided.
# Environment (from Jenkins parameters):
#   SUITE_NAME - Teuthology suite name (required)
#   PLATFORM   - Comma-separated platform list (e.g. ubuntu-jammy-default,centos-9-default)
#   ARCH       - Architecture (e.g. x86_64)
#   CLOUD_TYPE - Cloud/machine type for teuthology-suite (e.g. openstack)
#   PRIORITY   - Teuthology priority value (default: 50)
#

set -euo pipefail

# --- Helpers ---
log() {
    local msg="[$(date '+%Y-%m-%d %H:%M:%S')] $*"
    echo "$msg"
    echo "$msg" >> "$LOG_FILE"
}

# --- Run a suite for a single branch ---
run_suite_for_branch() {
    local branch="${1:?branch required}"
    local shaman_id
    local suite="${SUITE_NAME:?SUITE_NAME must be set}"
    local priority="${PRIORITY:-50}"
    local seed=8446
    local run_name=""
    local suite_output=""
    local tmp_err="${WORKSPACE}/tmp_err_${branch}_$$.txt"
    local suite_output_file="${WORKSPACE}/suite_output_${branch}_$$.txt"
    local script_dir
    script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

    log "Starting suite '$suite' for branch: $branch"

    # Get shaman_id for the branch (single call; capture stdout and stderr)
    # PLATFORM, ARCH, CLOUD_TYPE come from Jenkins parameters (defaults below)
    local platform="${PLATFORM:-ubuntu-jammy-default,centos-9-default}"
    local arch="${ARCH:-x86_64}"
    local cloud_type="${CLOUD_TYPE:-openstack}"
    local tmp_out="${WORKSPACE}/tmp_out_${branch}_$$.txt"
    if ! "${VIRTUALENV_PATH}/bin/python3" getUpstreamBuildDetails.py \
        --branch "$branch" \
        --platform "$platform" \
        --arch "$arch" > "$tmp_out" 2>"$tmp_err"; then
        log "ERROR: Failed to get upstream build details for branch $branch:"
        cat "$tmp_err" >> "$LOG_FILE"
        rm -f "$tmp_err" "$tmp_out"
        return 1
    fi
    shaman_id=$(cat "$tmp_out" | xargs)
    rm -f "$tmp_err" "$tmp_out"

    if [[ -z "${shaman_id:-}" ]]; then
        log "ERROR: Failed to get upstream build details for branch $branch"
        return 1
    fi
    log "Using shaman build id for branch $branch: $shaman_id"

    # Unlock targets before running
    log "Unlocking targets..."
    if ! "${VIRTUALENV_PATH}/bin/teuthology-lock" --list-targets --owner scheduled_ubuntu@teuth-teuthology > ~/locked_targets 2>> "$LOG_FILE"; then
        log "WARNING: Failed to list targets, continuing anyway..."
    fi
    if ! "${VIRTUALENV_PATH}/bin/teuthology-lock" --owner scheduled_ubuntu@teuth-teuthology --unlock -t ~/locked_targets -vvv >> "$LOG_FILE" 2>&1; then
        log "WARNING: Failed to unlock targets, continuing anyway..."
    fi

    log "Starting suite '$suite' for branch $branch with seed=$seed"
    log "DEBUG: Suite output file path: $suite_output_file"
    mkdir -p "$WORKSPACE"

    # Trigger suite submission via helper script and capture output.
    if ! (
        cd "$SCRIPT_DIR" && \
        PYTHONUNBUFFERED=1 \
        VIRTUALENV_PATH="${VIRTUALENV_PATH}" \
        SUITE_NAME="${suite}" \
        CEPH_BRANCH="${branch}" \
        CEPH_SHA1="${shaman_id}" \
        MACHINE_TYPE="${cloud_type}" \
        CEPH_REPO="https://github.com/ceph/ceph" \
        SUITE_PRIORITY="${priority}" \
        SUITE_FORCE_PRIORITY="true" \
        SUITE_LIMIT="1" \
        SUITE_JOB_THRESHOLD="1" \
        SUITE_SUBSET="1/10000" \
        SUITE_OWNER="test" \
        OVERRIDE_YAML="${OVERRIDE_YAML:-}" \
        bash "${script_dir}/run_teuthology_suite.sh" > "$suite_output_file" 2>&1
    ); then
        log "ERROR: Failed to schedule suite '$suite' for branch $branch"
        [[ -f "$suite_output_file" ]] && cat "$suite_output_file" >> "$LOG_FILE"
        return 1
    fi
    sync

    if [[ -f "$suite_output_file" ]]; then
        suite_output=$(cat "$suite_output_file")
        cat "$suite_output_file" >> "$LOG_FILE"
    else
        log "WARNING: Suite output file does not exist: $suite_output_file"
        local files_check
        files_check=$(ls -la "${WORKSPACE}"/*.txt 2>&1 | head -5 || true)
        log "DEBUG: Files in workspace: $files_check"
    fi

    rm -f "$suite_output_file"

    # Extract run name from "Job scheduled with name <run_name>"
    local pattern="Job scheduled with name "
    if [[ -n "${suite_output:-}" && "$suite_output" == *"$pattern"* ]]; then
        local after_pattern="${suite_output#*"$pattern"}"
        run_name=$(echo "$after_pattern" | head -n1 | awk '{print $1}')
        run_name=$(echo "$run_name" | xargs)
    fi

    log "Using run name: ${run_name:-<could not parse>}"
    if [[ -z "${run_name}" ]]; then
        log "ERROR: Could not parse run name from teuthology-suite output."
        return 1
    fi

    log "Waiting 10 seconds for run to be registered on server..."
    sleep 10

    local runs_file
    runs_file="${script_dir}/logs/teuthology-runs-$(date '+%Y-%m-%d')"
    mkdir -p "${script_dir}/logs"
    echo "$run_name" >> "$runs_file"
    log "Appended run name to $runs_file"

    # Wait for suite to complete via helper script.
    log "Waiting for suite '$suite' (branch: $branch, run: $run_name) to complete..."
    local wait_output_file="${WORKSPACE}/teuthology_wait_${branch}_$$.txt"
    local wait_exit=0
    RUN_NAME="$run_name" VIRTUALENV_PATH="${VIRTUALENV_PATH}" bash "${script_dir}/wait_for_teuthology_run.sh" > "$wait_output_file" 2>&1 || wait_exit=$?

    local wait_output=""
    if [[ -f "$wait_output_file" ]]; then
        wait_output=$(cat "$wait_output_file")
        echo "teuthology-wait output:"
        echo "$wait_output"
        rm -f "$wait_output_file"
    else
        log "WARNING: teuthology-wait output file not found: $wait_output_file"
    fi

    if [[ $wait_exit -ne 0 ]]; then
        log "WARNING: Suite '$suite' for branch $branch completed with failures or errors"
        log "wait_for_teuthology_run.sh exit code: $wait_exit"
        [[ -n "$wait_output" ]] && log "wait helper output: $wait_output"
        return 1
    fi

    log "Suite '$suite' for branch $branch completed successfully (teuthology-wait confirmed completion)"
    return 0
}

# --- Main: run from SCRIPT_DIR and invoke for given branch ---
main() {
    local branch="${1:-main}"
    log "Log file: $LOG_FILE"
    cd "$SCRIPT_DIR" || exit 1
    if run_suite_for_branch "$branch"; then
        log "Suite '${SUITE_NAME}' for '$branch' branch completed"
        exit 0
    else
        log "Suite '${SUITE_NAME}' for '$branch' branch had errors"
        exit 1
    fi
}

main "$@"
