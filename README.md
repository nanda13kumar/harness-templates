# harness-templates

The organisation's **approved build standards** for Harness pipelines, kept in one repo owned by the platform
team. App teams do not copy these; they *reference* them, pinned to a version.

What every build gets by using `account.ci_build_scan_stage`:

| Standard | Where it is enforced |
|---|---|
| Policy gate: pipelines may only build through approved, pinned templates | `step/pipeline_policy_gate` (first step) |
| Mandatory unit tests (fail the build) | `step/maven_unit_tests` |
| Mandatory multi-arch image (linux/amd64 + linux/arm64); v3 also records the pushed digest | `step/multiarch_docker_build_push` |
| Mandatory Trivy scan of every image, fails on CRITICAL, no skip switch | `step/trivy_image_scan` |
| The scanned image is signed by digest, with an SBOM and a scan attestation | `step/sign_and_attest_image` |
| CD refuses an image that is unsigned, re-tagged or not the one staging approved | `step/verify_image_signature` |

## Layout

```
templates/<step|stage|pipeline>/<identifier>/<versionLabel>.yaml   the Harness templates (one file per version)
policies/approved_templates.rego   the rules        policies/catalog.json   what is approved + exemptions
policies/approved_templates_test.rego              unit tests for the rules
scripts/check-pipelines.sh         run the rules against pipeline files (CI, Harness gate, by hand)
scripts/validate-templates.rb      repo hygiene checks         scripts/test-policies.sh   all policy tests
scripts/harness-sync.sh            register / refresh the templates in Harness
.github/workflows/                 ci.yml (this repo) and pipeline-policy.yml (reusable, for app repos)
tests/fixtures/{good,bad}/         pipelines the policy must accept / reject
docs/                              ADOPTING.md (app teams), OPERATING.md (platform team), LIMITS.md
```

## How it fits together

```
                 harness-templates (this repo, platform team, CODEOWNERS, PR review)
                 main --(reviewed merge)--> release/v1 --tags--> v1.0.0, v1.1.0 ...
                                                |
        +---------------------------------------+------------------------------+
        | Harness account templates (remote, read from release/v1)               | policy read at release/v1
        v                                                                        v
 app repo pipelines  --templateRef + versionLabel: v1 (pinned)-->      GitHub check  +  in-pipeline gate
 (50 of them)                                                          (both run policies/approved_templates.rego)
```

* **Pinned only.** Pipelines say `versionLabel: v1`; never "stable", never a runtime input. The policy rejects
  anything else. A non-breaking fix is merged into `release/v1` and reaches everyone; a breaking change becomes
  `v2` and teams move when ready. `deprecated_versions` in the catalog turns an old version into a "migrate" error.
* **Two enforcement points, same rules** (Harness Policy Sets need a paid plan; see docs/LIMITS.md):
  1. *GitHub required check* on the app repo: a pipeline that does not use the templates cannot be merged.
  2. *Policy gate step* inside the CI stage template: the Harness run fails if the repo's pipelines bypass them.
* **Exemptions** live in `policies/catalog.json` with a reason and an expiry date, reviewed by the platform team.
  A tag on the pipeline cannot grant one.

## Develop

```
scripts/test-policies.sh        # opa unit tests + good/bad fixture pipelines  (needs Docker or opa+yq)
tests/supply-chain/test-sign-verify.sh   # sign/verify templates vs a local registry (needs Docker, cosign, syft)
ruby scripts/validate-templates.rb
scripts/check-pipelines.sh path/to/repo/.harness
```

Releasing, adding a template, deprecating a version: docs/OPERATING.md. Adopting in an app repo: docs/ADOPTING.md.
