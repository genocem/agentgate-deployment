# AgentGate — end-to-end test targets.
#
# Credentials are read from the environment (never pass secrets on the command
# line): export AGENTGATE_ADMIN_PASSWORD / AGENTGATE_APPROVER_PASSWORD.
#
# Examples:
#   make e2e                       # P0 + auth + agent, resolving URL/IP from terraform
#   make e2e-static                # pre-flight only
#   make e2e-auth BASE_URL=https://... 
#   make e2e-agent HOST=1.2.3.4 SSH_KEY=~/.ssh/agentgate_ed25519
#   make e2e-unit                  # static + python/java unit tests
#   make e2e E2E_ARGS="--with-resilience"

SHELL := /usr/bin/env bash
SCRIPTS := $(CURDIR)/scripts

BASE_URL ?=
HOST ?=
SSH_KEY ?= $(HOME)/.ssh/agentgate_ed25519
SSH_USER ?= agentgate
OLLAMA_MODEL ?= llama3.2:latest
E2E_ARGS ?=

COMMON_ARGS = \
	$(if $(BASE_URL),--base-url "$(BASE_URL)") \
	$(if $(HOST),--host "$(HOST)") \
	--ssh-key "$(SSH_KEY)" \
	--ssh-user "$(SSH_USER)" \
	--ollama-model "$(OLLAMA_MODEL)"

.PHONY: help e2e e2e-static e2e-auth e2e-agent e2e-unit

help:
	@echo "AgentGate e2e targets:"
	@echo "  make e2e-static   P0: bash -n, terraform validate/fmt"
	@echo "  make e2e-auth     P3: Suites A-E (+H-06), BASE_URL=... [E2E_ARGS=--with-resilience]"
	@echo "  make e2e-agent    P6: Suites F-H over SSH, HOST=... SSH_KEY=..."
	@echo "  make e2e-unit     P0 + python & java unit tests"
	@echo "  make e2e          all phases"
	@echo ""
	@echo "Credentials come from AGENTGATE_ADMIN_PASSWORD / AGENTGATE_APPROVER_PASSWORD."

e2e:
	$(SCRIPTS)/run-e2e.sh $(COMMON_ARGS) $(E2E_ARGS)

e2e-static:
	$(SCRIPTS)/run-e2e.sh --skip-auth --skip-agent $(E2E_ARGS)

e2e-auth:
	$(SCRIPTS)/e2e-auth.sh $(if $(BASE_URL),--base-url "$(BASE_URL)") $(E2E_ARGS)

e2e-agent:
	$(SCRIPTS)/e2e-agent.sh $(COMMON_ARGS) $(E2E_ARGS)

e2e-unit:
	$(SCRIPTS)/run-e2e.sh --skip-auth --skip-agent --with-unit --with-java-tests $(E2E_ARGS)
