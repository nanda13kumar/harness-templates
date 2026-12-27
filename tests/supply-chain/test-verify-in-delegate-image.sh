#!/usr/bin/env bash
# test-verify-in-delegate-image.sh - run the verify_image_signature v2 script INSIDE the custom delegate image
# (harness-demo/delegate/image) and prove three things the host-side test cannot:
#   1. the script finds and uses the cosign baked into the image ("using cosign ... from the delegate image")
#   2. every tool the script needs exists in the delegate's userland (bash, grep, sed, base64, ...), as uid 1001
#   3. a delegate that has a DIFFERENT cosign version does not trust it and falls back to the pinned download
# A throwaway registry runs in Docker; the delegate container joins the registry's network namespace so that
# `localhost:5000` inside the container is the registry (cosign treats localhost as plain HTTP).
#
# Usage: IMAGE=<delegate image> COSIGN_BIN=<host cosign> SYFT_BIN=<host syft> tests/supply-chain/test-verify-in-delegate-image.sh
#        (build the image first: harness-demo/scripts/build-delegate-image.sh)
set -uo pipefail
HERE="$(cd "$(dirname "$0")/../.." && pwd)"
IMAGE="${IMAGE:-harness-delegate-cosign:26.11.90603-cosign2.6.6}"
COSIGN_BIN="${COSIGN_BIN:-$(command -v cosign || true)}"; SYFT_BIN="${SYFT_BIN:-$(command -v syft || true)}"
[[ -x "${COSIGN_BIN}" && -x "${SYFT_BIN}" ]] || { echo "need host cosign and syft (COSIGN_BIN / SYFT_BIN)"; exit 2; }
docker image inspect "${IMAGE}" >/dev/null 2>&1 || { echo "image ${IMAGE} not found: run harness-demo/scripts/build-delegate-image.sh"; exit 2; }
PORT="${REGISTRY_PORT:-5057}"; HOSTREF="localhost:${PORT}/demo-service"; INREF="localhost:5000/demo-service"
WORK="$(mktemp -d)"; CID=""
cleanup() { [[ -n "${CID}" ]] && docker rm -f "${CID}" >/dev/null 2>&1; rm -rf "${WORK}"; }; trap cleanup EXIT
pass=0; failn=0
ok()   { echo "  ok   $1"; pass=$((pass+1)); }
bad()  { echo "  FAIL $1"; failn=$((failn+1)); [[ -n "${2:-}" ]] && echo "${2}" | tail -6 | sed 's/^/       /'; }

CID="$(docker run -d --rm -p "${PORT}:5000" registry:2)" || exit 2
for _ in $(seq 1 20); do curl -fsS "http://localhost:${PORT}/v2/" >/dev/null 2>&1 && break; sleep 0.5; done
( cd "${WORK}" && COSIGN_PASSWORD=pw "${COSIGN_BIN}" generate-key-pair >/dev/null 2>&1 )
"${COSIGN_BIN}" copy busybox:1.36 "${HOSTREF}:1.0.0-1-ubuntu" >/dev/null 2>&1
DIGEST="$(curl -sI -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.list.v2+json, application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json' "http://localhost:${PORT}/v2/demo-service/manifests/1.0.0-1-ubuntu" | awk -F': ' 'tolower($1)=="docker-content-digest"{print $2}' | tr -d '\r')"
[[ "${DIGEST}" == sha256:* ]] || { echo "could not read the test image digest"; exit 2; }
REF="${HOSTREF}@${DIGEST}"
export COSIGN_PASSWORD=pw
"${COSIGN_BIN}" sign --yes --key "${WORK}/cosign.key" "${REF}" >/dev/null 2>&1
"${SYFT_BIN}" "${REF}" -o "spdx-json=${WORK}/sbom.json" -q 2>/dev/null
"${COSIGN_BIN}" attest --yes --key "${WORK}/cosign.key" --type spdxjson --predicate "${WORK}/sbom.json" "${REF}" >/dev/null 2>&1
echo "{\"result\":\"passed\",\"digest\":\"${DIGEST}\"}" > "${WORK}/scan.json"
"${COSIGN_BIN}" attest --yes --key "${WORK}/cosign.key" --type "https://harness-demo.dev/attestations/scan-passed/v1" --predicate "${WORK}/scan.json" "${REF}" >/dev/null 2>&1

ruby -ryaml -e 'puts YAML.load_file(ARGV[0])["template"]["spec"]["spec"]["source"]["spec"]["script"]' "${HERE}/templates/step/verify_image_signature/v2.yaml" > "${WORK}/verify.sh"
PUB="$(cat "${WORK}/cosign.pub")"

in_delegate() {   # in_delegate <extra docker args...> -- runs verify.sh as the delegate user
  docker run --rm --network "container:${CID}" -v "${WORK}/verify.sh:/verify.sh:ro" \
    -e IMAGE="${INREF}" -e TAG="1.0.0-1-ubuntu" -e COSIGN_PUBLIC_KEY="${PUB}" -e EXPECTED_DIGEST="${DIGEST}" \
    "$@" --entrypoint bash "${IMAGE}" /verify.sh 2>&1
}

echo "== verify v2 inside ${IMAGE}"
OUT="$(in_delegate)"; RC=$?
[[ ${RC} -eq 0 ]] && ok "verify succeeds inside the delegate image (as uid 1001)" || bad "verify failed inside the delegate image (exit ${RC})" "${OUT}"
grep -q "using cosign v.* from the delegate image" <<<"${OUT}" && ok "it used the cosign baked into the image (no download)" || bad "it did not report using the baked-in cosign" "${OUT}"
grep -q "VERIFIED. Deploying ${INREF}@${DIGEST}" <<<"${OUT}" && ok "it resolved the digest and printed the pinned reference" || bad "no pinned reference in output" "${OUT}"

echo "== a delegate with another cosign version must not be trusted"
mkdir -p "${WORK}/fake" && printf '#!/bin/sh\necho "GitVersion:    v0.0.1-fake"\n' > "${WORK}/fake/cosign" && chmod +x "${WORK}/fake/cosign"
OUT2="$(docker run --rm --network "container:${CID}" -v "${WORK}/verify.sh:/verify.sh:ro" -v "${WORK}/fake/cosign:/usr/local/bin/cosign:ro" \
  -e IMAGE="${INREF}" -e TAG="1.0.0-1-ubuntu" -e COSIGN_PUBLIC_KEY="${PUB}" -e EXPECTED_DIGEST= --entrypoint bash "${IMAGE}" /verify.sh 2>&1)"
grep -q "wanted v.*: downloading the pinned version" <<<"${OUT2}" && ok "wrong cosign version -> falls back to the pinned, checksum-verified download" || bad "no fallback message" "${OUT2}"
grep -q "from the delegate image" <<<"${OUT2}" && bad "it trusted the wrong-version cosign" "${OUT2}" || ok "the fake cosign was not used"

echo; echo "passed: ${pass}  failed: ${failn}"; [[ ${failn} -eq 0 ]]
