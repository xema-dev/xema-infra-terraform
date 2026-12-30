#!/usr/bin/env bash
# Plans every sample tfvars of every example with mock providers, against this
# checkout: a sample that does not plan fails.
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
