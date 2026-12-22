#!/bin/bash

if [ -f test_output.txt ]; then
  rm test_output.txt
fi

flutter test --exclude-tags=golden 2>&1 | tee test_output.txt
EXIT_CODE=${PIPESTATUS[0]}

if [ $EXIT_CODE -ne 0 ] && ! grep -q "Some tests failed" test_output.txt; then
  echo "ERROR: Tests did not run (exit code $EXIT_CODE)."
  exit $EXIT_CODE
fi

if grep -qE "Some tests failed|[0-9]+ tests? failed" test_output.txt || grep -q '\[E\]' test_output.txt; then
  FIRST_FAILING_TEST=$(grep -P '\[E\]$' test_output.txt | head -1)
  FIRST_FAILING_FILE=$(echo "$FIRST_FAILING_TEST" | grep -oP '\S+\.dart' | head -1)
  echo "Tests failed. First failing test: $FIRST_FAILING_TEST"
  env -u ANTHROPIC_API_KEY claude "The following is the full output from a Flutter test run. The first failing test is:

$FIRST_FAILING_TEST

Read $FIRST_FAILING_FILE, diagnose the cause of this specific test failure using the output below, and fix only this one test. Do not investigate or fix any other failures.

$(cat test_output.txt)"
else
  echo "All tests passed."
  exit 0
fi
