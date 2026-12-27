# Changelog

Format: [Keep a Changelog](https://keepachangelog.com).

## [Unreleased]

### Added
- `verify_image_signature` **v2**: uses the cosign baked into the delegate image when its version matches, otherwise falls
  back to the pinned download (v1 behaviour).
- `tests/supply-chain/test-verify-in-delegate-image.sh`: runs the verify script inside the custom delegate image.
- Repository hygiene: PR template, CONTRIBUTING, EditorConfig, Makefile, this changelog.

## 2026-12-27

### Added
- `multiarch_docker_build_push` **v3** (records the pushed digest), `sign_and_attest_image` **v1**,
  `verify_image_signature` **v1**; catalog entries; `tests/supply-chain/test-sign-verify.sh`.
