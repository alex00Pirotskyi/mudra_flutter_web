.DEFAULT_GOAL := help
.PHONY: help test web relay-deps deploy deploy-only bridge-windows bridge-macos macos-release

help:
	@echo "make deploy          Build original private MudraFlutter web UI, sign Windows installer locally, and deploy"
	@echo "make deploy-only     Deploy already-built web assets"
	@echo "make test            Run relay protocol tests"
	@echo "make web             Build Flutter Web release"
	@echo "make bridge-windows  Build native Windows bridge (Windows host only)"

test: relay-deps
	node --test relay/test/*.test.mjs
	node --check relay/src/index.mjs
	node --check scripts/deploy.mjs
	node --check scripts/private-ui.mjs

web:
	cd web && flutter pub get && flutter build web --release

relay-deps:
	cd relay && npm install --no-audit --no-fund

deploy: test web relay-deps
	node --env-file-if-exists=relay/.deploy.env scripts/deploy.mjs --local-windows --private-ui

deploy-only:
	node --env-file-if-exists=relay/.deploy.env scripts/deploy.mjs

bridge-windows:
	cd bridge && flutter create --platforms=windows --project-name mudra_bridge . && flutter pub get && flutter build windows --release --dart-define=BRIDGE_REVISION=$(shell git rev-parse HEAD)

bridge-macos:
	bash installer/build_macos.sh

macos-release: bridge-macos
	bash installer/release_macos.sh
