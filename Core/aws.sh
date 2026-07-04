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
    aws "$@"
}
