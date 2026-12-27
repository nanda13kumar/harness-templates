#!/usr/bin/env bash
# test-sign-verify.sh - run the REAL commands of the sign_and_attest_image and verify_image_signature templates
# against a throwaway local registry, with real cosign and syft, and check the failure cases that matter:
#   happy path | tag moved before signing | unsigned image | tag moved after signing | wrong key
#   | production digest mismatch | scan attestation says failed
# Nothing leaves this machine and no Harness run is started.
#
# Tools: COSIGN_BIN and SYFT_BIN (paths) or cosign/syft on PATH. Docker is needed for the registry.
# Usage: tests/supply-chain/test-sign-verify.sh        (VERIFY_VERSION=v1|v2 picks the verify template, default v2)
set -uo pipefail
HERE="$(cd "$(dirname "$0")/../.." && pwd)"
COSIGN_BIN="${COSIGN_BIN:-$(command -v cosign || true)}"; SYFT_BIN="${SYFT_BIN:-$(command -v syft || true)}"
[[ -x "${COSIGN_BIN}" && -x "${SYFT_BIN}" ]] || { echo "need cosign and syft (set COSIGN_BIN / SYFT_BIN)"; exit 2; }
export COSIGN_BIN SYFT_BIN
PORT="${REGISTRY_PORT:-5055}"; REG="localhost:${PORT}"; IMAGE="${REG}/demo-service"
WORK="$(mktemp -d)"; CID=""
cleanup() { [[ -n "${CID}" ]] && docker rm -f "${CID}" >/dev/null 2>&1; rm -rf "${WORK}"; }; trap cleanup EXIT

# --- pull a template's script out of its YAML (the SAME text Harness would run)
sign_cmd()   { ruby -ryaml -e 'puts YAML.load_file(ARGV[0])["template"]["spec"]["spec"]["command"]' "$HERE/templates/step/sign_and_attest_image/v1.yaml" > "$WORK/sign.sh"; }
VERIFY_VERSION="${VERIFY_VERSION:-v2}"
verify_cmd() { ruby -ryaml -e 'puts YAML.load_file(ARGV[0])["template"]["spec"]["spec"]["source"]["spec"]["script"]' "$HERE/templates/step/verify_image_signature/${VERIFY_VERSION}.yaml" > "$WORK/verify.sh"; }
sign_cmd; verify_cmd

pass=0; failn=0
check() {   # check <name> <expect: pass|fail> <command...>
  local name=$1 want=$2; shift 2
  local out rc; out="$("$@" 2>&1)"; rc=$?
  if { [[ $want == pass && $rc -eq 0 ]] || [[ $want == fail && $rc -ne 0 ]]; }; then
    echo "  ok   ${name}"; pass=$((pass+1))
    # show WHY a refusal happened, so a crash cannot pass for a policy decision
    [[ $want == fail ]] && echo "${out}" | grep -E "REFUSING|NOT VERIFIED|MISMATCH" | head -1 | sed 's/^/         -> /' 
  else echo "  FAIL ${name} (wanted ${want}, exit ${rc})"; echo "${out}" | tail -8 | sed 's/^/       /'; failn=$((failn+1)); fi
}

CID="$(docker run -d --rm -p "${PORT}:5000" registry:2)" || exit 2
for _ in $(seq 1 20); do curl -fsS "http://${REG}/v2/" >/dev/null 2>&1 && break; sleep 0.5; done

# keys: a good pair and an unrelated pair
( cd "$WORK" && COSIGN_PASSWORD=pw "$COSIGN_BIN" generate-key-pair >/dev/null 2>&1 && mkdir k2 && cd k2 && COSIGN_PASSWORD=pw "$COSIGN_BIN" generate-key-pair >/dev/null 2>&1 )
PRIV="$(cat "$WORK/cosign.key")"; PUB="$(cat "$WORK/cosign.pub")"; PUB2="$(cat "$WORK/k2/cosign.pub")"

push_image() {   # push_image <tag> <label>: a tiny, distinct image; prints its digest
  local d; d="$(mktemp -d)"; printf 'FROM busybox:1.36\nRUN echo %s > /label\n' "$2" > "$d/Dockerfile"
  docker build -q -t "${IMAGE}:$1" "$d" >/dev/null && docker push -q "${IMAGE}:$1" >/dev/null
  docker buildx imagetools inspect "${IMAGE}:$1" --format '{{.Manifest.Digest}}' 2>/dev/null || docker inspect --format '{{index .RepoDigests 0}}' "${IMAGE}:$1" | cut -d@ -f2
}

run_sign() {   # run_sign <tag-without-target> <target>
  ( cd "$WORK" && env IMAGE="$IMAGE" TAG="$1" TARGET="$2" COSIGN_PRIVATE_KEY="$PRIV" COSIGN_PASSWORD=pw \
      SCAN_TOOL=aqua-trivy SCAN_FAIL_ON=critical RUN_ID=run1 RUN_NUMBER=1 PIPELINE_ID=p bash "$WORK/sign.sh" )
}
run_verify() {   # run_verify <full tag> <public key> [expected digest]
  env IMAGE="$IMAGE" TAG="$1" COSIGN_PUBLIC_KEY="$2" EXPECTED_DIGEST="${3:-}" bash "$WORK/verify.sh"
}

echo "(verify template ${VERIFY_VERSION})"
echo "== happy path"
D1="$(push_image 1.0.0-1-ubuntu one)"; mkdir -p "$WORK/.supply-chain"; echo "$D1" > "$WORK/.supply-chain/ubuntu.digest"
check "sign a freshly built image"                 pass run_sign 1.0.0-1 ubuntu
check "verify the signed image"                    pass run_verify 1.0.0-1-ubuntu "$PUB"
check "verify with the matching EXPECTED_DIGEST"   pass run_verify 1.0.0-1-ubuntu "$PUB" "$D1"

echo "== attacks and mistakes"
D2="$(push_image 1.0.0-2-ubuntu two)"; echo "$D1" > "$WORK/.supply-chain/ubuntu.digest"   # tag now points at D2, build recorded D1
check "refuse to sign when the tag moved after the build"  fail run_sign 1.0.0-2 ubuntu
check "refuse to deploy an unsigned image"                 fail run_verify 1.0.0-2-ubuntu "$PUB"
push_image 1.0.0-1-ubuntu hijacked >/dev/null           # someone re-pushes the signed tag
check "refuse a tag re-pushed after signing"               fail run_verify 1.0.0-1-ubuntu "$PUB"
D3="$(push_image 1.0.0-3-ubuntu three)"; echo "$D3" > "$WORK/.supply-chain/ubuntu.digest"; run_sign 1.0.0-3 ubuntu >/dev/null 2>&1
check "refuse a signature from a different key"            fail run_verify 1.0.0-3-ubuntu "$PUB2"
check "refuse when production digest differs from staging" fail run_verify 1.0.0-3-ubuntu "$PUB" "$D1"
check "accept when production digest equals staging"       pass run_verify 1.0.0-3-ubuntu "$PUB" "$D3"

echo "== scan attestation that says failed"
D4="$(push_image 1.0.0-4-ubuntu four)"; REF="${IMAGE}@${D4}"
echo '{"result":"failed"}' > "$WORK/bad.json"
COSIGN_PASSWORD=pw "$COSIGN_BIN" sign --yes --key "$WORK/cosign.key" "$REF" >/dev/null 2>&1
"$SYFT_BIN" "$REF" -o "spdx-json=$WORK/s.json" -q 2>/dev/null
COSIGN_PASSWORD=pw "$COSIGN_BIN" attest --yes --key "$WORK/cosign.key" --type spdxjson --predicate "$WORK/s.json" "$REF" >/dev/null 2>&1
COSIGN_PASSWORD=pw "$COSIGN_BIN" attest --yes --key "$WORK/cosign.key" --type "https://harness-demo.dev/attestations/scan-passed/v1" --predicate "$WORK/bad.json" "$REF" >/dev/null 2>&1
check "refuse when the scan attestation is not 'passed'"   fail run_verify 1.0.0-4-ubuntu "$PUB"

echo; echo "passed: ${pass}  failed: ${failn}"; [[ ${failn} -eq 0 ]]
