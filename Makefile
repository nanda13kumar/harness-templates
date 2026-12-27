# Developer entry points. Run `make help`.
SHELL := /bin/bash

.PHONY: help test validate test-policies test-supply-chain test-delegate-image

help: ## list the targets
	@grep -E '^[a-z-]+:.*##' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  %-24s %s\n", $$1, $$2}'

test: validate test-policies ## hygiene + policy tests + fixture pipelines (Docker)

validate: ## template hygiene: paths, catalog, pinned nested references
	ruby scripts/validate-templates.rb

test-policies: ## rego unit tests and good/bad fixture pipelines
	scripts/test-policies.sh

test-supply-chain: ## sign/verify templates against a local registry, verify v1 and v2 (Docker, COSIGN_BIN, SYFT_BIN)
	VERIFY_VERSION=v1 tests/supply-chain/test-sign-verify.sh
	VERIFY_VERSION=v2 tests/supply-chain/test-sign-verify.sh

test-delegate-image: ## run verify v2 inside the custom delegate image (build it first in harness-demo: make delegate-image)
	tests/supply-chain/test-verify-in-delegate-image.sh
