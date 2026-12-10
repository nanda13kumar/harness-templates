# Adopting the standards in an app repo

1. **Use the templates.** Make the pipeline an instance of an approved pipeline template, or assemble approved stage
   templates. Always pin the version:
   ```yaml
   template:
     templateRef: account.main_promotion_pipeline
     versionLabel: v1
   ```
   See `tests/fixtures/good/pipelines/` for a complete example.
2. **Add the GitHub check** (`.github/workflows/pipeline-policy.yml` in the app repo):
   ```yaml
   name: pipeline-policy
   on: [pull_request]
   jobs:
     policy:
       uses: nanda13kumar/harness-templates/.github/workflows/pipeline-policy.yml@release/v1
   ```
3. **Make it required**: branch protection on `main` -> require status check (name shown after the first run, likely
   `policy / check`) and require Code Owner review for `.github/workflows/` and `.harness/`.
4. **Check locally** before pushing: `scripts/check-pipelines.sh .harness` from a checkout of this repo.

What fails, and the fix:

| Message | Fix |
|---|---|
| inline CI stage | replace the stage with `account.ci_build_scan_stage` (or use `account.main_promotion_pipeline`) |
| inline 'Run'/'BuildAndPush...' step | the step belongs in a template; ask the platform team, do not write it in the pipeline |
| not in the approved catalog / org/project scope | use an account-level approved template, or request a new one (PR to this repo) |
| without a versionLabel / not an approved pinned version | set `versionLabel` to an approved version, e.g. `v1` |
| deprecated | migrate to the version the message lists |
