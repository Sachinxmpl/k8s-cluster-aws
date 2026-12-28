# Makefile
SHELL := /usr/bin/env bash
.SHELLFLAGS := -euo pipefail -c
.DEFAULT_GOAL := help
.NOTPARALLEL:

export KLAB_CLUSTER ?= klab
export AWS_REGION ?= ap-south-1
export TF_VAR_cluster_name := $(KLAB_CLUSTER)
export TF_VAR_region := $(AWS_REGION)

TF := terraform -chdir=terraform/cluster
NODE ?= cp-1
PLAY := cd ansible && ansible-playbook

help: ## Show every target
	@awk -F':.*## ' '/^[a-z-]+:.*## / {printf "  %-12s %s\n", $$1, $$2}' $(MAKEFILE_LIST)

deps: ## Install the pinned Python tools
	uv pip install -r requirements.txt
	cd ansible && ansible-galaxy collection install -r requirements.yml -p .collections

lint: ## Run every check that needs no AWS access
	pre-commit run --all-files
	checkov --config-file .checkov.yml

init: ## Connect Terraform to its remote state
	$(TF) init -reconfigure \
	  -backend-config="bucket=$(KLAB_STATE_BUCKET)" \
	  -backend-config="key=clusters/$(KLAB_CLUSTER)/terraform.tfstate" \
	  -backend-config="region=$(AWS_REGION)"

plan: init ## Show what Terraform would change
	$(TF) plan

infra: init ## Create or update the network and nodes
	$(TF) apply -auto-approve

shell: ## Open a shell on a node: make shell NODE=w-1
	@id="$$(aws ec2 describe-instances \
	  --filters "Name=tag:Name,Values=$(KLAB_CLUSTER)-$(NODE)" "Name=instance-state-name,Values=running" \
	  --query 'Reservations[].Instances[].InstanceId | [0]' --output text)"; \
	test -n "$$id" && test "$$id" != "None" || { echo "No running node named $(KLAB_CLUSTER)-$(NODE)"; exit 1; }; \
	aws ssm start-session --target "$$id"

configure: ## Turn the nodes into a cluster with Ansible
	$(PLAY) playbooks/site.yml

kubeconfig: ## Save a 24-hour kubeconfig in .klab/
	mkdir -p .klab
	$(PLAY) playbooks/kubeconfig.yml

tunnel: ## Forward 127.0.0.1:16443 to the API server
	scripts/tunnel.sh start

tunnel-stop: ## Close the API server tunnel
	scripts/tunnel.sh stop

smoke: ## Prove the cluster works
	scripts/smoke.sh

up: infra configure kubeconfig tunnel smoke ## Build, configure and test a cluster

extend: init ## Restart the reaper clock: nodes live ttl_hours from now
	$(TF) apply -auto-approve -replace=time_offset.expiry
	@echo "New expiry (UTC): $$($(TF) output -raw expires_at)"

status: ## Show expiry, tunnel and nodes
	@echo "Reaper: $$(aws scheduler get-schedule --name $(KLAB_CLUSTER)-reaper \
	  --query ScheduleExpression --output text 2>/dev/null || echo 'no schedule')"
	@echo "Tunnel: $$(scripts/tunnel.sh status 2>&1 || true)"
	@kubectl get nodes --request-timeout=5s 2>/dev/null || echo "Nodes:  API not reachable"

down: init ## Destroy the cluster and check nothing is left
	scripts/tunnel.sh stop
	$(TF) destroy -auto-approve || { scripts/leftovers.sh; exit 1; }
	scripts/leftovers.sh

test: ## Run the Terraform module tests (mocked AWS, free)
	for m in terraform/modules/*/; do \
	  [ -d "$$m/tests" ] || continue; \
	  terraform -chdir="$$m" init -backend=false -input=false >/dev/null; \
	  terraform -chdir="$$m" test; \
	done