# Shortcuts. Run `make` to list them.

TF := terraform -chdir=infrastructure

.DEFAULT_GOAL := help
.PHONY: help install test build tf-check plan apply destroy

help: ## List the targets
	@grep -E '^[a-z-]+:.*##' $(MAKEFILE_LIST) | sed 's/:.*##/\t/' | expand -t 12

install: ## Install Python dependencies
	pip install -r requirements-dev.txt

test: ## Lint and unit tests
	ruff check .
	pytest -q

build: ## Package the Cloud Run function
	bash scripts/build_function.sh

tf-check: build ## Check Terraform without credentials
	$(TF) fmt -check -recursive -diff
	$(TF) init -backend=false -input=false
	$(TF) validate
	$(TF) test

plan: build ## Show what would change in GCP (needs terraform.tfvars)
	$(TF) init -input=false
	$(TF) plan -out=tfplan

apply: ## Apply the last plan. Creates billable resources
	$(TF) apply tfplan

destroy: build ## Delete everything Terraform created
	$(TF) destroy
