#!/usr/bin/env bash
# Plans every sample tfvars of every example with mock providers, against this
# checkout: a sample that does not plan fails.
#
# What it shows, and no more. The first run of an example shows that the root
# loads and takes the sample's values; nothing of the called stack is planned.
# The UpCloud first run uses -target, so it does not evaluate the root's variable
# validations (the stack cannot be overridden whole: its locals are still read).
# The second plans the stack with those values and so bypasses the root's wiring
# (its defaults and what main.tf passes). The Azure and UpCloud second runs each
# override one sample value (their test files say which and why).
#
#   tooling/ci/test-examples.sh <tofu|terraform>
set -euo pipefail

bin="${1:?usage: test-examples.sh <tofu|terraform>}"
cd "$(dirname "$0")/../.."

for tests in examples/*/tests-mock; do
  dir="${tests%/tests-mock}"
  cp "$dir/ci/source_override.tf.ci" "$dir/source_override.tf"
  "$bin" -chdir="$dir" init -backend=false -input=false -test-directory=tests-mock -no-color >/dev/null
  for sample in "$dir"/*.tfvars.example; do
    echo "== $sample"
    "$bin" -chdir="$dir" test -test-directory=tests-mock -var-file="${sample##*/}" -no-color
  done
done
