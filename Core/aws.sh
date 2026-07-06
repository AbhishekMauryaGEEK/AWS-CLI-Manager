#!/bin/bash

#
# Centralized AWS CLI execution helper.
#
# All AWS CLI commands should be routed through run_aws so that
# execution, exit-code handling and output remain consistent across
# the project. Future enhancements (logging, retries, timing) belong
# here in a single place.
#
# Behavior is intentionally a transparent pass-through: stdout, stderr
# and the original exit status are preserved exactly.
#
run_aws() {

    #
    # Default: transparent pass-through. When no logging mode is
    # enabled the behavior is byte-for-byte identical to a bare
    # "aws" call (stdout, stderr and exit status preserved).
    #
    if [ "$VERBOSE_MODE" != "true" ] && [ "$DEBUG_MODE" != "true" ]; then
        aws "$@"
        return
    fi

    #
    # All logging goes to stderr so that callers capturing stdout
    # via $(run_aws ...) receive only the AWS CLI output.
    #
    if [ "$DEBUG_MODE" = "true" ]; then
        echo "[DEBUG] Command:" >&2
    else
        echo "[VERBOSE]" >&2
    fi
    echo "aws $*" >&2

    #
    # Verbose only: run normally, preserving all streams.
    #
    if [ "$DEBUG_MODE" != "true" ]; then
        aws "$@"
        return
    fi

    #
    # Debug: capture stdout, exit status and duration. stderr is left
    # untouched (flows through to the terminal). The captured stdout is
    # re-emitted afterwards so callers still receive the response.
    #
    local start end status output
    start=$(date +%s%3N)
    output=$(aws "$@")
    status=$?
    end=$(date +%s%3N)

    echo "[DEBUG] Exit Status:" >&2
    echo "$status" >&2
    echo "[DEBUG] Duration:" >&2
    echo "$((end - start)) ms" >&2
    echo "[DEBUG] Response:" >&2
    echo "$output" >&2

    printf '%s\n' "$output"
    return "$status"
}
