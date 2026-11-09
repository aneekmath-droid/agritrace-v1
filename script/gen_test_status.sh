#!/bin/sh
# Regenerates TEST_STATUS.md from an actual `forge test` run. Usage: script/gen_test_status.sh "<milestone label>"
set -u
LABEL="${1:-unlabelled}"
OUT=$(forge test 2>&1)
RC=$?
{
  echo "# Test Status"
  echo
  echo "- Milestone: $LABEL"
  echo "- Generated: $(date -u +%Y-%m-%dT%H:%M:%SZ) by script/gen_test_status.sh (raw output of \`forge test\`)"
  echo "- forge: $(forge --version | head -1) | solc 0.8.28 | evm cancun | optimizer 200 runs | fuzz runs 256"
  echo "- Exit code of forge test: $RC"
  echo
  echo "## Per-suite results"
  echo '```'
  echo "$OUT" | grep -E "^Ran [0-9]+ tests? for|^Suite result|^Ran [0-9]+ test suites?"
  echo '```'
  echo
  echo "## Failing or skipped tests"
  echo '```'
  echo "$OUT" | grep -E "\[FAIL|\[SKIP" || echo "none"
  echo '```'
} > TEST_STATUS.md
echo "$OUT" | grep -E "Ran [0-9]+ test suites?"
exit $RC
