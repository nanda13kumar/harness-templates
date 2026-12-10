#!/usr/bin/env bash
# check-pipelines.sh - evaluate pipeline definitions against policies/approved_templates.rego.
# Exit 0 = every pipeline complies, 1 = at least one violation, 2 = usage/tooling error.
#
# Used in three places, with the same rules each time:
#   1. GitHub Actions (.github/workflows/pipeline-policy.yml)  - blocks the pull request
#   2. the CI stage template (step template pipeline_policy_gate) - fails the Harness run
#   3. by hand while developing a pipeline
#
# Usage: scripts/check-pipelines.sh <pipeline.yaml | directory> [...]
#        a directory is searched for  */pipelines/*.yaml  (the .harness folder layout)
# Tools: uses `opa` and `yq` (mikefarah) if installed, otherwise runs them in Docker.
set -uo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
OPA_IMAGE="${OPA_IMAGE:-openpolicyagent/opa:1.23.0}"     # pinned: policy behaviour must not drift under us
YQ_IMAGE="${YQ_IMAGE:-mikefarah/yq:4.44.3}"

[[ $# -gt 0 ]] || { sed -n '2,12p' "$0"; exit 2; }

# collect files (bash 3 compatible: no mapfile)
files=()
for arg in "$@"; do
  if [[ -d "${arg}" ]]; then
    while IFS= read -r f; do files+=("$f"); done < <(find "${arg}" -path '*/pipelines/*.yaml' -type f | sort)
  elif [[ -f "${arg}" ]]; then files+=("${arg}")
  else echo "not found: ${arg}" >&2; exit 2; fi
done
[[ ${#files[@]} -gt 0 ]] || { echo "No pipeline files found in: $*" >&2; exit 2; }

# yq and opa: native binary if present, else Docker (run as the caller so files stay readable)
have_yq() { command -v yq >/dev/null 2>&1 && yq --version 2>&1 | grep -q mikefarah; }
yq_file() {   # yq_file <file> <yq args...>
  local file=$1; shift
  if have_yq; then yq "$@" "${file}"
  else docker run --rm --user "$(id -u):$(id -g)" -v "$(cd "$(dirname "${file}")" && pwd):/in:ro" "${YQ_IMAGE}" "$@" "/in/$(basename "${file}")"; fi
}
WORK="$(mktemp -d)"; trap 'rm -rf "${WORK}"' EXIT
run_opa() {   # run_opa <input.json> -> prints violations, one per line
  local query='concat("\n", [m | m := data.pipeline.deny[_]])'
  if command -v opa >/dev/null 2>&1; then
    opa eval --v0-compatible --ignore '*_test.rego' -d "${HERE}/policies" -i "$1" --format raw "${query}"
  else
    docker run --rm --user "$(id -u):$(id -g)" -v "${HERE}/policies:/p:ro" -v "$(dirname "$1"):/w:ro" "${OPA_IMAGE}" \
      eval --v0-compatible --ignore '*_test.rego' -d /p -i "/w/$(basename "$1")" --format raw "${query}"
  fi
}

bad=0
for f in "${files[@]}"; do
  if ! yq_file "$f" -o=json '.' > "${WORK}/input.json" 2> "${WORK}/err"; then
    echo "FAIL  ${f}: not valid YAML ($(head -c 200 "${WORK}/err"))"; bad=$((bad+1)); continue
  fi
  # not a pipeline file (e.g. a stray yaml in a pipelines folder)? skip it loudly
  if [[ "$(yq_file "$f" 'has("pipeline")' 2>/dev/null)" != "true" ]]; then
    echo "SKIP  ${f}: no top-level 'pipeline:' key"; continue
  fi
  out="$(run_opa "${WORK}/input.json" 2>"${WORK}/err")" || { echo "ERROR ${f}: opa failed: $(head -c 300 "${WORK}/err")"; exit 2; }
  if [[ -z "${out}" ]]; then echo "PASS  ${f}"
  else echo "FAIL  ${f}"; printf '%s\n' "${out}" | sed 's/^/        - /'; bad=$((bad+1)); fi
done
echo "${#files[@]} pipeline(s) checked, ${bad} failing"
[[ ${bad} -eq 0 ]]
