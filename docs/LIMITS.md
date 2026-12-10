# Limits and what is not enforced here

Be explicit about what is real, what is a stand-in, and what needs a paid licence.

| Control | Status on the Free plan |
|---|---|
| Templates in a separate Git repo, pinned versions | Works (remote templates through a Git connector) |
| Policy rules (Rego) + unit tests + fixtures | Works, tested locally and in CI |
| GitHub required check on app repos | Works on public repos; the check name must be copied into branch protection after its first run |
| In-pipeline policy gate (first step of the CI stage) | Works for pipelines that use the stage template; cannot see a pipeline that skips it, which is why the GitHub check exists |
| **Harness Policy Sets** (block on pipeline save / run, cannot be bypassed) | **Not available**: Policy as Code returns HTTP 403 on Free. Same Rego loads unchanged into a Policy Set (package `pipeline`, entity Pipeline, On Save + On Run) on a paid plan |
| Only the platform team can edit account templates | **Not available**: custom roles/RBAC are paid. Today this is Git-side: CODEOWNERS + protected branches on this repo |
| Per-team permissions to read templates | Not available on Free |

Known gaps in the rules themselves:
* A `ShellScript` step in a CD stage could still run `docker build`. The policy blocks CI step types and CI stages,
  not arbitrary shell. Close it on a paid plan by denying inline ShellScript in app pipelines too.
* The policy reads the pipeline YAML as written (not the template-expanded form), so it checks *which* template is
  used, not *what is inside* it. That is intentional: the templates repo is the control for the inside.
* The in-pipeline gate fetches the policy over the network at run time; GitHub down means the gate fails closed.
