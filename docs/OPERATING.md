# Operating the templates repo (platform team)

**Branches.** `main` = development. `release/v1` = what pipelines and the policy read; only reviewed merges from
`main` (non-breaking changes). Tags `v1.0.0`, `v1.1.0`... mark each release for audit and rollback.
Protect `main` and `release/*`: PR required, Code Owner review, status check `validate`.

**Change a template without breaking people.** Edit the file under `templates/`, keep the same `versionLabel`,
merge to `main`, run `scripts/test-policies.sh`, fast-forward `release/v1`, tag, run `scripts/harness-sync.sh`.
**Breaking change?** Add `v2.yaml` next to `v1.yaml`, add `v2` to `approved_versions` in the catalog, announce it.

**Deprecate.** Move `v1` from `approved_versions` to `deprecated_versions`: every pipeline still on it now fails the
check with "migrate to v2". Remove `v1` only when nothing uses it.

**Add a template.** File under `templates/`, entry in `policies/catalog.json`, `ruby scripts/validate-templates.rb`.

**Exempt a pipeline.** Add it to `exemptions` in the catalog with a reason and an expiry (RFC 3339). It stops
working on that date. Review exemptions monthly.
