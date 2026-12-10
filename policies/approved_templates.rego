# Policy: app pipelines may build ONLY through the approved, version-pinned templates in this repository.
#
# What it denies (each deny message names the offending stage/step so the author can fix it):
#   1. an inline CI stage                      -> the build stage must come from an approved stage template
#   2. an inline CI/build step type            -> Run, BuildAndPush*, Plugin, ... may only appear inside a template
#   3. a template that is not in the catalog   -> only templates listed in policies/catalog.json are approved
#   4. a template from org/project scope       -> teams can author those, so only `account.` is trusted
#   5. an unpinned or unapproved version       -> versionLabel must be present and in the approved list
#   6. a deprecated version                    -> reported separately so the message says "migrate", not "unknown"
#   7. a missing or different gitBranch       -> templates must be read from the pinned release branch (catalog git_ref)
#
# Exemptions live in catalog.json (platform-team owned, CODEOWNERS-reviewed), carry a reason and an expiry
# date, and stop working after it. They are NOT a tag on the pipeline: authors cannot grant themselves one.
#
# Input : the pipeline YAML as JSON  ->  input.pipeline.{identifier, template, stages[]...}
# Data  : policies/catalog.json      ->  data.catalog.{templates, exemptions}
# Use   : Harness Policy Set (entity Pipeline, On Save + On Run)  -- paid plans only
#         scripts/check-pipelines.sh (same rules, any machine)   -- GitHub check and the CI-stage gate
package pipeline

import future.keywords.in

# ---- exemptions ------------------------------------------------------------------------------------------
exemption := data.catalog.exemptions[input.pipeline.identifier]

exempt {
	time.now_ns() < time.parse_rfc3339_ns(exemption.expires)
}

# ---- collect stages, steps and template references -------------------------------------------------------
# A stage can sit at the top level or inside a `parallel` block.
all_stages[s] {
	s := input.pipeline.stages[_].stage
}

all_stages[s] {
	s := input.pipeline.stages[_].parallel[_].stage
}

# Steps live in execution.steps, in `parallel` blocks and in step groups (one level of nesting each).
stage_steps[s] {
	s := all_stages[_].spec.execution.steps[_].step
}

stage_steps[s] {
	s := all_stages[_].spec.execution.steps[_].parallel[_].step
}

stage_steps[s] {
	s := all_stages[_].spec.execution.steps[_].stepGroup.steps[_].step
}

stage_steps[s] {
	s := all_stages[_].spec.execution.steps[_].stepGroup.steps[_].parallel[_].step
}

all_steps := stage_steps

# every template reference: pipeline level, stage level, step level
template_refs[r] {
	r := {"where": "pipeline", "ref": input.pipeline.template}
}

template_refs[r] {
	stage := all_stages[_]
	r := {"where": sprintf("stage '%s'", [stage.identifier]), "ref": stage.template}
}

template_refs[r] {
	step := all_steps[_]
	r := {"where": sprintf("step '%s'", [step.identifier]), "ref": step.template}
}

# ---- 1. inline CI stage ----------------------------------------------------------------------------------
deny[msg] {
	not exempt
	stage := all_stages[_]
	stage.type == "CI"
	msg := sprintf("stage '%s' is an inline CI stage: build stages must use an approved stage template (e.g. account.ci_build_scan_stage)", [stage.identifier])
}

# ---- 2. inline build / CI step types ---------------------------------------------------------------------
# CI-only step types. Inside an approved template they are fine; written directly in an app pipeline they are
# a hand-rolled build. (A ShellScript in a CD stage is allowed; see "Known gaps" in the README.)
inline_build_step_types := {
	"Run", "RunTests", "Background", "Plugin", "Action", "Bitrise",
	"BuildAndPushDockerRegistry", "BuildAndPushECR", "BuildAndPushGCR", "BuildAndPushACR", "BuildAndPushGAR",
	"GCSUpload", "S3Upload", "ArtifactoryUpload", "SaveCacheGCS", "SaveCacheS3", "RestoreCacheGCS", "RestoreCacheS3",
}

deny[msg] {
	not exempt
	step := all_steps[_]
	step.type in inline_build_step_types
	msg := sprintf("step '%s' is an inline '%s' step: build steps may only come from approved templates", [step.identifier, step.type])
}

# ---- 3-6. template references ----------------------------------------------------------------------------
# `ref` is set only when the template is actually used at that place (stages and steps without one are inline).
used_refs[r] {
	r := template_refs[_]
	r.ref.templateRef
}

approved_entry(id) := data.catalog.templates[id]

# 3. unknown template
deny[msg] {
	not exempt
	r := used_refs[_]
	not startswith(r.ref.templateRef, "account.")
	msg := sprintf("%s uses template '%s' from org/project scope: only account-level approved templates are allowed", [r.where, r.ref.templateRef])
}

deny[msg] {
	not exempt
	r := used_refs[_]
	startswith(r.ref.templateRef, "account.")
	not approved_entry(r.ref.templateRef)
	msg := sprintf("%s uses template '%s' which is not in the approved catalog (policies/catalog.json)", [r.where, r.ref.templateRef])
}

# 5. version must be pinned and approved
deny[msg] {
	not exempt
	r := used_refs[_]
	entry := approved_entry(r.ref.templateRef)
	not r.ref.versionLabel
	msg := sprintf("%s uses '%s' without a versionLabel: pin an approved version %v", [r.where, r.ref.templateRef, entry.approved_versions])
}

deny[msg] {
	not exempt
	r := used_refs[_]
	entry := approved_entry(r.ref.templateRef)
	v := r.ref.versionLabel
	not v in entry.approved_versions
	not v in entry.deprecated_versions
	msg := sprintf("%s uses '%s' version '%v', which is not an approved pinned version %v", [r.where, r.ref.templateRef, v, entry.approved_versions])
}

# 6. deprecated
deny[msg] {
	not exempt
	r := used_refs[_]
	entry := approved_entry(r.ref.templateRef)
	r.ref.versionLabel in entry.deprecated_versions
	msg := sprintf("%s uses '%s' version '%s', which is deprecated: migrate to %v", [r.where, r.ref.templateRef, r.ref.versionLabel, entry.approved_versions])
}

# 7. pinned Git ref: templates are read from the templates repo's release branch only. Without this, a reference
#    could follow a different branch (for example an unreviewed feature branch) that happens to hold the same id.
deny[msg] {
	not exempt
	r := used_refs[_]
	approved_entry(r.ref.templateRef)
	want := data.catalog.git_ref
	not r.ref.gitBranch == want
	msg := sprintf("%s uses '%s' without gitBranch '%s': pin the templates repo release branch", [r.where, r.ref.templateRef, want])
}
