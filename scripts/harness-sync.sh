#!/usr/bin/env bash
# harness-sync.sh - register the templates in this repo with Harness as REMOTE account templates, read from the
# pinned release branch. After registration Harness reads the YAML from Git on every use, so a reviewed merge to
# release/v1 is all it takes to roll out a non-breaking fix: there is no "push to Harness" step to forget.
#
# Usage: scripts/harness-sync.sh register [--replace]   register missing templates (steps, then stages, then pipelines)
#        scripts/harness-sync.sh list                   what Harness has, and whether each is INLINE or REMOTE
#   --replace  first force-delete an existing INLINE template with the same id+version (migration from inline to
#              Git). Needs Account Resources > Default Settings > "Enable Force Delete of Harness Resources".
# Config (env): GIT_CONNECTOR (default account.Github)  GIT_REPO (default nanda13kumar/harness-templates)
#               GIT_REF (default release/v1)            HARNESS_TOKEN_FILE (default ~/.harness/token, never printed)
# Publishing is not a pipeline run: it costs no HSUs.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TOKEN_FILE="${HARNESS_TOKEN_FILE:-$HOME/.harness/token}"
[[ -r "${TOKEN_FILE}" ]] || { echo "No Harness token at ${TOKEN_FILE}" >&2; exit 1; }
ACC=$(cut -d. -f2 "${TOKEN_FILE}")
CONNECTOR="${GIT_CONNECTOR:-account.Github}"; REPO="${GIT_REPO:-nanda13kumar/harness-templates}"; REF="${GIT_REF:-release/v1}"
api() { local m=$1 p=$2; shift 2; curl -sS -X "$m" "https://app.harness.io${p}" -H "x-api-key: $(cat "${TOKEN_FILE}")" "$@"; }
jget() { ruby -rjson -e 'j=JSON.parse(STDIN.read) rescue (puts "?"; exit); puts(eval(ARGV[0]).to_s)' "$1"; }
meta() { ruby -ryaml -e 't=YAML.load_file(ARGV[0])["template"]; puts [t["identifier"],t["versionLabel"],t["name"],t["type"]].join("\t")' "$1"; }

register_one() {
  local f=$1 id ver name typ rel store out
  IFS=$'\t' read -r id ver name typ < <(meta "$f"); rel="${f#${ROOT}/}"
  store=$(api GET "/template/api/templates/${id}?accountIdentifier=${ACC}&versionLabel=${ver}" | jget 'j.dig("data","storeType") || "NONE"')
  if [[ "${store}" == "REMOTE" ]]; then printf '  %-8s %-9s %-30s %s\n' "remote" "${typ}" "${id}" "${ver}"; return 0; fi
  if [[ "${store}" == "INLINE" ]]; then
    if [[ "${REPLACE}" != "1" ]]; then printf '  %-8s %-9s %-30s %s (inline exists; use --replace)\n' "SKIPPED" "${typ}" "${id}" "${ver}"; return 1; fi
    out=$(api DELETE "/template/api/templates/${id}/${ver}?accountIdentifier=${ACC}&forceDelete=true")
    grep -q '"status":"SUCCESS"' <<<"${out}" || { printf '  FAILED   delete inline %s %s: %s\n' "${id}" "${ver}" "$(head -c 300 <<<"${out}")"; return 1; }
  fi
  out=$(api POST "/template/api/templates/import/${id}?accountIdentifier=${ACC}&connectorRef=${CONNECTOR}&repoName=${REPO}&branch=${REF}&filePath=${rel}&isHarnessCodeRepo=false" \
        -H 'Content-Type: application/json' -d "{\"templateName\":\"${name}\",\"templateVersion\":\"${ver}\"}")
  if grep -q '"status":"SUCCESS"' <<<"${out}"; then printf '  %-8s %-9s %-30s %s\n' "imported" "${typ}" "${id}" "${ver}"
  else printf '  FAILED   %-9s %-30s %s\n    %s\n' "${typ}" "${id}" "${ver}" "$(head -c 500 <<<"${out}")"; return 1; fi
}

case "${1:-}" in
  register)
    REPLACE=0; [[ "${2:-}" == "--replace" ]] && REPLACE=1
    rc=0
    for t in step stage pipeline; do
      for f in "${ROOT}"/templates/${t}/*/*.yaml; do register_one "$f" || rc=1; done
    done
    exit ${rc} ;;
  list)
    api POST "/template/api/templates/list?accountIdentifier=${ACC}&templateListType=All&size=100" -H 'Content-Type: application/json' -d '{"filterType":"Template"}' \
      | ruby -rjson -e 'JSON.parse(STDIN.read)["data"]["content"].sort_by{|t|[t["templateEntityType"],t["identifier"],t["versionLabel"]]}.each{|t| puts [t["templateEntityType"],t["identifier"],t["versionLabel"],t["storeType"],t["gitDetails"]&.dig("branch")].join("  ")}' ;;
  *) sed -n '2,13p' "$0"; exit 1 ;;
esac
