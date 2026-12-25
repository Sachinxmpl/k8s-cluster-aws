# Makefile
SHELL := /usr/bin/env bash
.SHELLFLAGS := -euo pipefail -c
.DEFAULT_GOAL := help
.NOTPARALLEL:

help: ## Show every target
	@awk -F':.*## ' '/^[a-z-]+:.*## / {printf "  %-12s %s\n", $$1, $$2}' $(MAKEFILE_LIST)

deps: ## Install the pinned Python tools
	uv pip install -r requirements.txt

lint: ## Run every check that needs no AWS access
	pre-commit run --all-files
