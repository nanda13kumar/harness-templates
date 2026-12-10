# Unit tests for approved_templates.rego. Run:  scripts/test-policies.sh   (uses OPA, locally or via Docker)
package pipeline

import future.keywords.in

# A compliant pipeline: the whole build comes from an approved pipeline template, pinned to v1.
good_instance := {"pipeline": {"identifier": "app_one", "template": {"templateRef": "account.main_promotion_pipeline", "versionLabel": "v1", "gitBranch": "release/v1"}}}

# A compliant pipeline that assembles approved stage templates itself.
good_stages := {"pipeline": {"identifier": "app_two", "stages": [
	{"stage": {"identifier": "Build", "template": {"templateRef": "account.ci_build_scan_stage", "versionLabel": "v1", "gitBranch": "release/v1"}}},
	{"stage": {"identifier": "Deploy", "template": {"templateRef": "account.deploy_k8s_stage", "versionLabel": "v1", "gitBranch": "release/v1"}}},
]}}

cat := {
	"git_ref": "release/v1",
	"templates": {
		"account.main_promotion_pipeline": {"approved_versions": ["v1"], "deprecated_versions": []},
		"account.ci_build_scan_stage": {"approved_versions": ["v2"], "deprecated_versions": ["v1"]},
		"account.deploy_k8s_stage": {"approved_versions": ["v1"], "deprecated_versions": []},
	},
	"exemptions": {
		"old_pipe": {"reason": "legacy", "expires": "2100-01-01T00:00:00Z"},
		"expired_pipe": {"reason": "legacy", "expires": "2001-01-01T00:00:00Z"},
	},
}

# NB: the catalog fixture makes ci_build_scan_stage v1 deprecated and v2 approved on purpose.
test_pipeline_template_approved {
	count(deny) == 0 with input as good_instance with data.catalog as cat
}

test_inline_ci_stage_denied {
	inp := {"pipeline": {"identifier": "x", "stages": [{"stage": {"identifier": "Build", "type": "CI", "spec": {}}}]}}
	some m in deny with input as inp with data.catalog as cat
	contains(m, "inline CI stage")
}

test_inline_ci_stage_inside_parallel_denied {
	inp := {"pipeline": {"identifier": "x", "stages": [{"parallel": [{"stage": {"identifier": "Build", "type": "CI"}}]}]}}
	some m in deny with input as inp with data.catalog as cat
	contains(m, "inline CI stage")
}

test_inline_run_step_denied {
	inp := {"pipeline": {"identifier": "x", "stages": [{"stage": {"identifier": "Odd", "type": "Custom", "spec": {"execution": {"steps": [
		{"step": {"identifier": "mvn", "type": "Run"}},
	]}}}}]}}
	some m in deny with input as inp with data.catalog as cat
	contains(m, "inline 'Run' step")
}

test_inline_build_step_in_parallel_and_step_group_denied {
	inp := {"pipeline": {"identifier": "x", "stages": [{"stage": {"identifier": "Odd", "type": "Custom", "spec": {"execution": {"steps": [
		{"parallel": [{"step": {"identifier": "push1", "type": "BuildAndPushDockerRegistry"}}]},
		{"stepGroup": {"steps": [{"step": {"identifier": "push2", "type": "BuildAndPushECR"}}]}},
	]}}}}]}}
	msgs := {m | some m in deny with input as inp with data.catalog as cat}
	count(msgs) == 2
}

test_non_build_step_allowed {
	inp := {"pipeline": {"identifier": "x", "stages": [{"stage": {"identifier": "Odd", "type": "Custom", "spec": {"execution": {"steps": [
		{"step": {"identifier": "wait", "type": "ShellScript"}},
	]}}}}]}}
	count(deny) == 0 with input as inp with data.catalog as cat
}

test_project_scope_template_denied {
	inp := {"pipeline": {"identifier": "x", "template": {"templateRef": "my_own_build", "versionLabel": "v1", "gitBranch": "release/v1"}}}
	some m in deny with input as inp with data.catalog as cat
	contains(m, "org/project scope")
}

test_org_scope_template_denied {
	inp := {"pipeline": {"identifier": "x", "template": {"templateRef": "org.my_build", "versionLabel": "v1", "gitBranch": "release/v1"}}}
	some m in deny with input as inp with data.catalog as cat
	contains(m, "org/project scope")
}

test_unknown_account_template_denied {
	inp := {"pipeline": {"identifier": "x", "template": {"templateRef": "account.shiny_new_build", "versionLabel": "v1", "gitBranch": "release/v1"}}}
	some m in deny with input as inp with data.catalog as cat
	contains(m, "not in the approved catalog")
}

test_missing_version_denied {
	inp := {"pipeline": {"identifier": "x", "template": {"templateRef": "account.main_promotion_pipeline"}}}
	some m in deny with input as inp with data.catalog as cat
	contains(m, "without a versionLabel")
}

test_floating_version_denied {
	inp := {"pipeline": {"identifier": "x", "template": {"templateRef": "account.main_promotion_pipeline", "versionLabel": "Stable", "gitBranch": "release/v1"}}}
	some m in deny with input as inp with data.catalog as cat
	contains(m, "not an approved pinned version")
}

test_runtime_input_version_denied {
	inp := {"pipeline": {"identifier": "x", "template": {"templateRef": "account.main_promotion_pipeline", "versionLabel": "<+input>", "gitBranch": "release/v1"}}}
	some m in deny with input as inp with data.catalog as cat
	contains(m, "not an approved pinned version")
}

test_deprecated_version_denied_with_migrate_hint {
	inp := {"pipeline": {"identifier": "x", "stages": [{"stage": {"identifier": "Build", "template": {"templateRef": "account.ci_build_scan_stage", "versionLabel": "v1", "gitBranch": "release/v1"}}}]}}
	msgs := {m | some m in deny with input as inp with data.catalog as cat}
	count(msgs) == 1
	some m in msgs
	contains(m, "deprecated")
}

test_stage_templates_pinned_to_approved_pass {
	inp := {"pipeline": {"identifier": "x", "stages": [
		{"stage": {"identifier": "Build", "template": {"templateRef": "account.ci_build_scan_stage", "versionLabel": "v2", "gitBranch": "release/v1"}}},
		{"stage": {"identifier": "Deploy", "template": {"templateRef": "account.deploy_k8s_stage", "versionLabel": "v1", "gitBranch": "release/v1"}}},
	]}}
	count(deny) == 0 with input as inp with data.catalog as cat
}

test_unapproved_step_template_inside_stage_denied {
	inp := {"pipeline": {"identifier": "x", "stages": [{"stage": {"identifier": "Odd", "type": "Custom", "spec": {"execution": {"steps": [
		{"step": {"identifier": "s", "template": {"templateRef": "account.curl_pipe_bash", "versionLabel": "v1", "gitBranch": "release/v1"}}},
	]}}}}]}}
	some m in deny with input as inp with data.catalog as cat
	contains(m, "step 's'")
}

test_exemption_skips_checks {
	inp := {"pipeline": {"identifier": "old_pipe", "stages": [{"stage": {"identifier": "Build", "type": "CI"}}]}}
	count(deny) == 0 with input as inp with data.catalog as cat
}

test_expired_exemption_does_not_apply {
	inp := {"pipeline": {"identifier": "expired_pipe", "stages": [{"stage": {"identifier": "Build", "type": "CI"}}]}}
	some m in deny with input as inp with data.catalog as cat
	contains(m, "inline CI stage")
}

test_exemption_is_per_pipeline {
	inp := {"pipeline": {"identifier": "someone_else", "stages": [{"stage": {"identifier": "Build", "type": "CI"}}]}}
	some m in deny with input as inp with data.catalog as cat
	contains(m, "inline CI stage")
}

test_pipeline_tag_cannot_grant_exemption {
	inp := {"pipeline": {"identifier": "sneaky", "tags": {"policy-exempt": "true"}, "stages": [{"stage": {"identifier": "Build", "type": "CI"}}]}}
	some m in deny with input as inp with data.catalog as cat
	contains(m, "inline CI stage")
}

test_missing_git_branch_denied {
	inp := {"pipeline": {"identifier": "x", "template": {"templateRef": "account.main_promotion_pipeline", "versionLabel": "v1"}}}
	some m in deny with input as inp with data.catalog as cat
	contains(m, "without gitBranch")
}

test_other_git_branch_denied {
	inp := {"pipeline": {"identifier": "x", "template": {"templateRef": "account.main_promotion_pipeline", "versionLabel": "v1", "gitBranch": "feature/my-hack"}}}
	some m in deny with input as inp with data.catalog as cat
	contains(m, "without gitBranch")
}
