#!/usr/bin/env bash
# test-policies.sh - run the Rego unit tests, then check the fixture pipelines behave as labelled:
#   tests/fixtures/good/**  must pass     tests/fixtures/bad/**  must fail (and say why)
set -uo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
OPA_IMAGE="${OPA_IMAGE:-openpolicyagent/opa:1.23.0}"
rc=0
echo "== rego unit tests"
if command -v opa >/dev/null 2>&1; then opa test --v0-compatible "${HERE}/policies"; else
  docker run --rm -v "${HERE}/policies:/p:ro" "${OPA_IMAGE}" test --v0-compatible /p; fi || rc=1
echo "== good fixtures must pass"
"${HERE}/scripts/check-pipelines.sh" "${HERE}/tests/fixtures/good" || rc=1
echo "== bad fixtures must fail"
out="$("${HERE}/scripts/check-pipelines.sh" "${HERE}/tests/fixtures/bad" 2>&1)"; printf '%s\n' "${out}"
for want in "inline CI stage" "inline 'Run' step" "not an approved pinned version" "org/project scope"; do
  grep -q "${want}" <<<"${out}" && echo "  ok: reports '${want}'" || { echo "  MISSING expected violation: ${want}"; rc=1; }
done
[[ "$(grep -c '^FAIL' <<<"${out}")" -eq 3 ]] && echo "  ok: all 3 bad fixtures rejected" || { echo "  expected 3 failing fixtures"; rc=1; }
exit ${rc}
