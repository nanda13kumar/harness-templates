# Contributing

This repository is the platform team's source of truth for Harness step, stage and pipeline templates and the policy
that decides which of them pipelines may use. Harness reads the templates from the `release/v1` branch.

## Working rules

* **Never edit a published template version.** Pipelines pin `versionLabel`, so an edit changes every pipeline that uses
  it at once and breaks reproducibility. Add `v2` next to `v1` and approve it in `policies/catalog.json`.
* **Test the script, not just the YAML.** A step's logic is extracted and run against fakes or a local registry
  (`tests/supply-chain/`). Test the failure paths, not only the happy one.
* **Pin everything a step downloads** (version and SHA-256), and say in the template header why.
* **Templates take inputs, never secrets.** A secret is an input that the pipeline fills with a secret reference.
* **Review gates:** `.github/CODEOWNERS` applies to `main` and `release/*`.

## Before a pull request

```bash
make help
make test            # hygiene (ruby), policy tests and fixture pipelines (Docker)
make test-supply-chain COSIGN_BIN=... SYFT_BIN=...   # sign/verify templates vs a local registry
```

## Release

1. Merge to `main`.
2. Fast-forward `release/v1` to it: `git push origin main:release/v1`.
3. `scripts/harness-sync.sh register` imports any new template version into Harness (it reads from Git afterwards).

## Style

`.editorconfig` is authoritative (UTF-8, LF, 2 spaces; tabs for Makefiles and Rego). Template headers explain what the
step does, why it exists, and what it deliberately does not do.
