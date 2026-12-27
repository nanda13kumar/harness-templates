## What and why

<!-- Which template, policy or script changes, and why. -->

## Checklist

- [ ] **Published template versions are not edited.** A behaviour change is a new `vN` file; pipelines move deliberately.
- [ ] `policies/catalog.json` lists every new version under the right template
- [ ] `make test` passes (template hygiene, policy tests, fixture pipelines)
- [ ] A template with logic in its script has a test that runs that script (`tests/`), including how it FAILS
- [ ] Tools downloaded by a step are pinned to a version and a SHA-256
- [ ] No secrets; secrets arrive as `<+input>` and are passed as secret references
- [ ] CHANGELOG.md updated
- [ ] After merge: fast-forward `release/v1`, then `scripts/harness-sync.sh register`

## How it was verified

<!-- Commands and results. Say what was NOT verified in a real pipeline run. -->
