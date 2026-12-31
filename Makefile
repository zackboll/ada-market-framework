GPRBUILD ?= gprbuild
ALR ?= alr
JOBS ?= 0
NPM ?= npm
GPR_DIR := gpr
FRONTEND := web/frontend
TERMINAL := build/terminal
HISTORY_TERMINAL := build/history-terminal
COLLECTION_TERMINAL := build/collection-terminal
RESEARCH_TERMINAL := build/research-terminal
PYTHON ?= python3
# Pinned GNATdoc release (Alire gnatdoc_bin=26.0.0); see docs/api-documentation.md.
GNATDOC ?= gnatdoc
DOCS_TOOL = $(PYTHON) -I -B docs/gnatdoc/docs.py --gnatdoc "$(GNATDOC)"

.PHONY: all build test test-alpaca test-storage test-sync test-web test-history-web test-https test-filesystem build-data-access test-data-access test-export-import check demo clean build-frontend build-terminal test-frontend build-history-terminal test-history-terminal
.PHONY: build-collection-terminal test-collection-terminal test-synchronization-terminal build-collection-audit
.PHONY: build-indicators test-indicators benchmark-indicators test-indicator-web history-test-build
.PHONY: build-replay test-replay test-replay-sqlite benchmark-replay
.PHONY: docs docs-tools docs-check docs-coverage docs-coverage-baseline docs-inventory docs-tokens docs-guard docs-source-pin docs-source-pin-adopt docs-browser docs-pages docs-live test-docs
.PHONY: build-strategies test-strategies test-strategy-clock benchmark-strategies
.PHONY: build-backtest test-backtest demo-backtest benchmark-backtest
.PHONY: test-portfolio demo-portfolio benchmark-portfolio demo-account-feedback demo-portfolio-allocation benchmark-allocation
.PHONY: build-reference-strategies test-reference-strategies build-backtest-cli test-backtest-cli demo-reference-strategies benchmark-research test-external-research
.PHONY: test-examples test-examples-storage test-intraday benchmark-intraday
.PHONY: test-optimization test-optimization-parallel test-external-optimization demo-optimization demo-optimization-parallel benchmark-optimization benchmark-optimization-parallel
.PHONY: test-optimization-analysis demo-optimization-analysis benchmark-optimization-analysis
.PHONY: test-validation test-external-validation demo-validation benchmark-validation
.PHONY: test-validation-sensitivity test-external-validation-sensitivity demo-validation-sensitivity benchmark-validation-sensitivity
.PHONY: test-validation-continuous test-external-validation-continuous demo-validation-continuous benchmark-validation-continuous
.PHONY: build-backtest-terminal test-backtest-web test-backtest-terminal benchmark-backtest-terminal
all: build

build:
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_cli.gpr

test: build
	$(GPRBUILD) -p -j$(JOBS) -P tests/market_tests.gpr
	./build/bin/test_market
	sh tests/test_cli.sh

build-indicators:
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_indicators.gpr

test-indicators:
	$(GPRBUILD) -p -j$(JOBS) -P indicators/tests/indicator_tests.gpr
	./build/bin/test_indicators
	python3 -B indicators/tests/test_reference.py

benchmark-indicators:
	$(GPRBUILD) -p -j$(JOBS) -P indicators/tests/indicator_benchmark.gpr --subdirs=indicator-opt -cargs:Ada -O2
	./build/bin/indicator-opt/benchmark_indicators

build-replay:
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_replay.gpr

test-replay:
	$(GPRBUILD) -p -j$(JOBS) -P replay/tests/replay_tests.gpr
	./build/bin/test_replay

.PHONY: build-replay-minute test-replay-minute benchmark-replay-minute mutate-replay-minute
build-replay-minute:
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_storage_cli.gpr
	$(GPRBUILD) -p -j$(JOBS) -P replay/tests/sqlite/replay_sqlite_tests.gpr minute_replay_probe.adb
	$(CC) -std=c11 -Wall -Wextra -Werror -shared -fPIC -o build/obj/replay_sqlite_tests/minute_audit.so replay/tests/sqlite/replay_audit.c -ldl -lsqlite3

.PHONY: test-external-replay-minute
test-external-replay-minute:
	@set -eu; scratch=$$(mktemp -d); trap 'rm -rf "$$scratch"' EXIT; \
	cp replay/tests/external_minute.gpr examples/ada/example_minute_replay.adb "$$scratch/"; \
	GPR_PROJECT_PATH="$(CURDIR)/gpr" $(GPRBUILD) -p -j$(JOBS) -P "$$scratch/external_minute.gpr"; \
	"$$scratch/bin/example_minute_replay" > "$$scratch/result"; \
	diff -u examples/ada/expected/example_minute_replay.txt "$$scratch/result"

test-replay-minute: build-replay-minute test-external-replay-minute
	$(PYTHON) -B replay/tests/sqlite/test_minute_replay.py

benchmark-replay-minute: build-replay-minute
	$(PYTHON) -B replay/tests/sqlite/test_minute_replay.py --benchmark

mutate-replay-minute:
	$(PYTHON) -B replay/tests/sqlite/mutate_minute_replay.py

test-replay-sqlite:
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_storage_cli.gpr
	$(GPRBUILD) -p -j$(JOBS) -P replay/tests/sqlite/replay_sqlite_tests.gpr
	$(CC) -std=c11 -Wall -Wextra -Werror -shared -fPIC -o build/obj/replay_sqlite_tests/replay_audit.so replay/tests/sqlite/replay_audit.c -ldl -lsqlite3
	python3 -B replay/tests/sqlite/test_replay_sqlite.py

benchmark-replay:
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_storage_cli.gpr
	$(GPRBUILD) -p -j$(JOBS) -P replay/tests/sqlite/replay_sqlite_tests.gpr --subdirs=replay-opt -cargs:Ada -O2
	python3 -B replay/tests/sqlite/test_replay_sqlite.py --benchmark

.PHONY: test-external-strategies-minute mutate-strategies-minute test-strategies-minute-core
test-external-strategies-minute:
	@set -eu; scratch=$$(mktemp -d); trap 'rm -rf "$$scratch"' EXIT; \
	cp strategies/tests/external_strategy_minute.gpr examples/ada/example_minute_strategy.adb "$$scratch/"; \
	GPR_PROJECT_PATH="$(CURDIR)/gpr" $(GPRBUILD) -p -j$(JOBS) -P "$$scratch/external_strategy_minute.gpr"; \
	"$$scratch/bin/example_minute_strategy" > "$$scratch/result"; \
	diff -u examples/ada/expected/example_minute_strategy.txt "$$scratch/result"

test-strategies-minute-core:
	$(GPRBUILD) -p -j$(JOBS) -P strategies/tests/minute_tests.gpr
	./build/bin/test_minute_strategies
	$(CC) -std=c11 -Wall -Wextra -Werror -shared -fPIC -o build/obj/minute_tests/shift_clock.so strategies/tests/shift_clock.c -ldl
	LD_PRELOAD=$(CURDIR)/build/obj/minute_tests/shift_clock.so ./build/bin/test_minute_strategies "$$(date -u +%Y)"

.PHONY: build-strategies-minute test-strategies-minute benchmark-strategies-minute
build-strategies-minute: build-strategies

test-strategies-minute: test-strategies-minute-core test-external-strategies-minute
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_storage_cli.gpr
	$(GPRBUILD) -p -j$(JOBS) -P strategies/tests/minute_probe.gpr
	$(CC) -std=c11 -Wall -Wextra -Werror -shared -fPIC -o build/obj/minute_probe/audit.so replay/tests/sqlite/replay_audit.c -ldl -lsqlite3
	$(PYTHON) -B strategies/tests/test_minute_strategies.py

benchmark-strategies-minute:
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_storage_cli.gpr
	$(GPRBUILD) -p -j$(JOBS) -P strategies/tests/minute_probe.gpr --subdirs=minute-opt -cargs:Ada -O2
	$(PYTHON) -B strategies/tests/test_minute_strategies.py --benchmark

mutate-strategies-minute:
	$(PYTHON) -B strategies/tests/mutate_minute_strategies.py

build-strategies:
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_strategies.gpr

build-reference-strategies:
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_reference_strategies.gpr

test-reference-strategies:
	$(GPRBUILD) -p -j$(JOBS) -P strategies/tests/reference_tests.gpr
	./build/bin/test_reference_strategies
	./build/bin/test_reference_minute

build-backtest-cli:
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_backtest_cli.gpr

build-backtest-terminal:
	rm -f build/bin/market-backtest-terminal $(RESEARCH_TERMINAL)/generated/market-web-terminal_assets.adb $(RESEARCH_TERMINAL)/generated/manifest.json
	cd $(FRONTEND) && $(NPM) ci --no-audit --no-fund && $(NPM) run typecheck && $(NPM) run build -- --mode research
	$(PYTHON) -B $(FRONTEND)/scripts/embed_assets.py --research
	$(PYTHON) -B $(FRONTEND)/scripts/embed_assets.py --research --check
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_backtest_terminal.gpr -XMARKET_WEB_PROFILE=research_terminal

test-backtest-web: build-backtest-terminal build-research-fixture
	$(CC) -std=c11 -Wall -Wextra -Werror -shared -fPIC -o $(RESEARCH_TERMINAL)/research_audit.so services/market_research/tests/research_audit.c -ldl -lsqlite3
	$(CC) -std=c11 -Wall -Wextra -Werror -shared -fPIC -o $(RESEARCH_TERMINAL)/research_fault.so services/market_research/tests/research_fault.c -ldl -lsqlite3
	$(PYTHON) -B services/market_research/tests/test_research_web.py
	$(PYTHON) -B services/market_research/tests/test_research_minute.py
	cd $(FRONTEND) && $(NPM) run test:unit

test-backtest-terminal: test-backtest-web
	cd $(FRONTEND) && $(NPM) run test:browser -- --config playwright.research.config.ts

benchmark-backtest-terminal: build-backtest-terminal build-research-fixture
	$(PYTHON) -B services/market_research/tests/test_research_web.py --benchmark
	$(PYTHON) -B services/market_research/tests/test_research_minute.py --benchmark

build-research-fixture: build-backtest-cli
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_storage_cli.gpr
	$(CC) -std=c11 -Wall -Wextra -Werror -shared -fPIC -o build/obj/backtest_cli/no_network.so app/backtest/tests/no_network.c

.PHONY: build-research-fixture

test-backtest-cli: build-research-fixture
	$(PYTHON) -B app/backtest/tests/test_research.py

demo-reference-strategies: build-research-fixture
	$(PYTHON) -B app/backtest/tests/test_research.py --demo

benchmark-research: build-research-fixture
	$(GPRBUILD) -p -j$(JOBS) -P app/backtest/tests/research_benchmark.gpr --subdirs=research-opt -cargs:Ada -O2
	$(PYTHON) -B app/backtest/tests/benchmark_research.py

test-external-research: build-research-fixture
	$(PYTHON) -B app/backtest/tests/test_research.py --external

test-strategies:
	$(GPRBUILD) -p -j$(JOBS) -P strategies/tests/strategy_tests.gpr test_strategies.adb
	./build/bin/test_strategies

test-strategy-clock: test-strategies
	$(CC) -std=c11 -Wall -Wextra -Werror -shared -fPIC -o build/obj/strategy_tests/shift_clock.so strategies/tests/shift_clock.c -ldl
	LD_PRELOAD=$(CURDIR)/build/obj/strategy_tests/shift_clock.so ./build/bin/test_strategies "$$(date -u +%Y)"

benchmark-strategies:
	$(GPRBUILD) -p -j$(JOBS) -P strategies/tests/strategy_tests.gpr --subdirs=strategy-opt benchmark_strategies.adb -cargs:Ada -O2
	python3 -B strategies/tests/benchmark_strategies.py

build-backtest:
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_backtest.gpr

.PHONY: build-backtest-minute test-backtest-minute-core test-backtest-minute test-external-backtest-minute
.PHONY: demo-backtest-minute benchmark-backtest-minute mutate-backtest-minute
build-backtest-minute: build-backtest

test-backtest-minute-core:
	$(GPRBUILD) -p -j$(JOBS) -P backtest/tests/execution_tests.gpr
	./build/bin/test_minute_backtest

test-external-backtest-minute:
	@set -eu; scratch=$$(mktemp -d); trap 'rm -rf "$$scratch"' EXIT; \
	cp backtest/tests/external_backtest_minute.gpr examples/ada/example_minute_backtest.adb "$$scratch/"; \
	GPR_PROJECT_PATH="$(CURDIR)/gpr" $(GPRBUILD) -p -j$(JOBS) -P "$$scratch/external_backtest_minute.gpr"; \
	"$$scratch/bin/example_minute_backtest" > "$$scratch/result"; \
	diff -u examples/ada/expected/example_minute_backtest.txt "$$scratch/result"

# The four suites build a common storage CLI and three also share a probe
# and audit library. Finish those writes before running two Python checks
# at a time. Each process creates its own temporary fixtures and database.
.PHONY: test-minute-portfolio-ci
test-minute-portfolio-ci:
	$(MAKE) --no-print-directory -j1 prepare-backtest-minute prepare-portfolio-minute \
	  prepare-account-minute prepare-allocation-minute
	$(MAKE) --no-print-directory --output-sync=target --keep-going -j2 \
	  check-allocation-minute-oracle check-account-minute-oracle \
	  check-portfolio-minute-oracle check-backtest-minute-oracle

.PHONY: prepare-backtest-minute check-backtest-minute-oracle
prepare-backtest-minute: test-backtest-minute-core test-external-backtest-minute
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_storage_cli.gpr
	$(GPRBUILD) -p -j$(JOBS) -P backtest/tests/execution_probe.gpr
	$(CC) -std=c11 -Wall -Wextra -Werror -shared -fPIC -o build/obj/execution_probe/audit.so replay/tests/sqlite/replay_audit.c -ldl -lsqlite3

test-backtest-minute: prepare-backtest-minute
test-backtest-minute check-backtest-minute-oracle:
	$(PYTHON) -B backtest/tests/minute_oracle.py

demo-backtest-minute:
	$(GPRBUILD) -p -j$(JOBS) -P examples/ada/api_examples.gpr example_minute_backtest.adb
	./build/bin/example_minute_backtest

benchmark-backtest-minute:
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_storage_cli.gpr
	$(GPRBUILD) -p -j$(JOBS) -P backtest/tests/execution_probe.gpr --subdirs=execution-opt -cargs:Ada -O2
	$(PYTHON) -B backtest/tests/minute_oracle.py --benchmark

mutate-backtest-minute:
	$(PYTHON) -B backtest/tests/mutate_minute_backtest.py

.PHONY: test-performance-minute-core test-performance-minute test-external-performance-minute
.PHONY: demo-performance-minute benchmark-performance-minute mutate-performance-minute

test-performance-minute-core:
	$(GPRBUILD) -p -j$(JOBS) -P backtest/tests/portfolio_minute_tests.gpr test_performance_minute.adb
	./build/bin/test_performance_minute
	$(GPRBUILD) -p -j$(JOBS) -P backtest/tests/portfolio_minute_tests.gpr --subdirs=performance-minute-opt test_performance_minute.adb -cargs:Ada -O2 -gnata -gnato
	./build/bin/performance-minute-opt/test_performance_minute
	$(PYTHON) -B backtest/tests/performance_minute_oracle.py --numerical

test-external-performance-minute:
	@set -eu; scratch=$$(mktemp -d); trap 'rm -rf "$$scratch"' EXIT; \
	cp backtest/tests/external_performance_minute.gpr examples/ada/example_minute_performance.adb "$$scratch/"; \
	for opt in 0 2; do \
	  GPR_PROJECT_PATH="$(CURDIR)/gpr" $(GPRBUILD) -p -j$(JOBS) -P "$$scratch/external_performance_minute.gpr" --subdirs=performance-minute-O$$opt -cargs:Ada -O$$opt -gnata -gnato; \
	  "$$scratch/bin/performance-minute-O$$opt/example_minute_performance" > "$$scratch/result"; \
	  diff -u examples/ada/expected/example_minute_performance.txt "$$scratch/result"; \
	done

test-performance-minute: test-performance-minute-core test-external-performance-minute
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_storage_cli.gpr
	$(GPRBUILD) -p -j$(JOBS) -P backtest/tests/portfolio_minute_probe.gpr
	$(CC) -std=c11 -Wall -Wextra -Werror -shared -fPIC -o build/obj/portfolio_minute_probe/audit.so replay/tests/sqlite/replay_audit.c -ldl -lsqlite3
	$(PYTHON) -B backtest/tests/performance_minute_oracle.py

demo-performance-minute:
	$(GPRBUILD) -p -j$(JOBS) -P examples/ada/api_examples.gpr example_minute_performance.adb
	./build/bin/example_minute_performance

benchmark-performance-minute:
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_storage_cli.gpr
	$(GPRBUILD) -p -j$(JOBS) -P backtest/tests/portfolio_minute_probe.gpr --subdirs=performance-minute-opt -cargs:Ada -O2 -gnata -gnato
	$(PYTHON) -B backtest/tests/benchmark_performance_minute.py

mutate-performance-minute:
	$(PYTHON) -B backtest/tests/mutate_performance_minute.py

.PHONY: test-benchmarks-minute-core test-benchmarks-minute test-external-benchmarks-minute
.PHONY: demo-benchmarks-minute benchmark-benchmarks-minute mutate-benchmarks-minute

test-benchmarks-minute-core:
	$(GPRBUILD) -p -j$(JOBS) -P backtest/tests/portfolio_minute_tests.gpr test_benchmarks_minute.adb
	./build/bin/test_benchmarks_minute
	$(GPRBUILD) -p -j$(JOBS) -P backtest/tests/portfolio_minute_tests.gpr --subdirs=benchmarks-minute-opt test_benchmarks_minute.adb -cargs:Ada -O2 -gnata -gnato
	./build/bin/benchmarks-minute-opt/test_benchmarks_minute
	$(PYTHON) -B backtest/tests/benchmarks_minute_oracle.py --numerical
	$(PYTHON) -B backtest/tests/ownership_minute.py

test-external-benchmarks-minute:
	@set -eu; scratch=$$(mktemp -d); trap 'rm -rf "$$scratch"' EXIT; \
	cp backtest/tests/external_benchmarks_minute.gpr examples/ada/example_minute_benchmarks.adb "$$scratch/"; \
	for opt in 0 2; do \
	  GPR_PROJECT_PATH="$(CURDIR)/gpr" $(GPRBUILD) -p -j$(JOBS) -P "$$scratch/external_benchmarks_minute.gpr" --subdirs=benchmarks-minute-O$$opt -cargs:Ada -O$$opt -gnata -gnato; \
	  "$$scratch/bin/benchmarks-minute-O$$opt/example_minute_benchmarks" > "$$scratch/result"; \
	  diff -u examples/ada/expected/example_minute_benchmarks.txt "$$scratch/result"; \
	done

test-benchmarks-minute: test-benchmarks-minute-core test-external-benchmarks-minute
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_storage_cli.gpr
	$(GPRBUILD) -p -j$(JOBS) -P backtest/tests/portfolio_minute_probe.gpr
	$(CC) -std=c11 -Wall -Wextra -Werror -shared -fPIC -o build/obj/portfolio_minute_probe/audit.so replay/tests/sqlite/replay_audit.c -ldl -lsqlite3
	$(PYTHON) -B backtest/tests/benchmarks_minute_oracle.py

demo-benchmarks-minute:
	$(GPRBUILD) -p -j$(JOBS) -P examples/ada/api_examples.gpr example_minute_benchmarks.adb
	./build/bin/example_minute_benchmarks

benchmark-benchmarks-minute:
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_storage_cli.gpr
	$(GPRBUILD) -p -j$(JOBS) -P backtest/tests/portfolio_minute_probe.gpr --subdirs=benchmarks-minute-opt -cargs:Ada -O2 -gnata -gnato
	$(PYTHON) -B backtest/tests/benchmark_benchmarks_minute.py

mutate-benchmarks-minute:
	$(PYTHON) -B backtest/tests/mutate_benchmarks_minute.py

.PHONY: test-allocation-minute-core test-allocation-minute test-external-allocation-minute
.PHONY: demo-allocation-minute benchmark-allocation-minute mutate-allocation-minute

test-allocation-minute-core:
	$(GPRBUILD) -p -j$(JOBS) -P backtest/tests/backtest_tests.gpr test_allocation_minute.adb
	./build/bin/test_allocation_minute
	$(GPRBUILD) -p -j$(JOBS) -P backtest/tests/backtest_tests.gpr --subdirs=allocation-minute-opt test_allocation_minute.adb -cargs:Ada -O2 -gnata -gnato
	./build/bin/allocation-minute-opt/test_allocation_minute

test-external-allocation-minute:
	@set -eu; scratch=$$(mktemp -d); trap 'rm -rf "$$scratch"' EXIT; \
	cp backtest/tests/external_allocation_minute.gpr examples/ada/example_minute_allocation.adb "$$scratch/"; \
	for opt in 0 2; do \
	  GPR_PROJECT_PATH="$(CURDIR)/gpr" $(GPRBUILD) -p -j$(JOBS) -P "$$scratch/external_allocation_minute.gpr" --subdirs=allocation-minute-O$$opt -cargs:Ada -O$$opt -gnata -gnato; \
	  "$$scratch/bin/allocation-minute-O$$opt/example_minute_allocation" > "$$scratch/result"; \
	  diff -u examples/ada/expected/example_minute_allocation.txt "$$scratch/result"; \
	done

.PHONY: prepare-allocation-minute check-allocation-minute-oracle
prepare-allocation-minute: test-allocation-minute-core test-external-allocation-minute
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_storage_cli.gpr
	$(GPRBUILD) -p -j$(JOBS) -P backtest/tests/portfolio_minute_probe.gpr
	$(CC) -std=c11 -Wall -Wextra -Werror -shared -fPIC -o build/obj/portfolio_minute_probe/audit.so replay/tests/sqlite/replay_audit.c -ldl -lsqlite3

test-allocation-minute: prepare-allocation-minute
test-allocation-minute check-allocation-minute-oracle:
	$(PYTHON) -B backtest/tests/allocation_minute_oracle.py

demo-allocation-minute:
	$(GPRBUILD) -p -j$(JOBS) -P examples/ada/api_examples.gpr example_minute_allocation.adb
	./build/bin/example_minute_allocation

benchmark-allocation-minute:
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_storage_cli.gpr
	$(GPRBUILD) -p -j$(JOBS) -P backtest/tests/portfolio_minute_probe.gpr --subdirs=allocation-minute-opt -cargs:Ada -O2 -gnata -gnato
	$(PYTHON) -B backtest/tests/benchmark_allocation_minute.py

mutate-allocation-minute:
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_storage_cli.gpr
	mkdir -p build/obj/portfolio_minute_probe
	$(CC) -std=c11 -Wall -Wextra -Werror -shared -fPIC -o build/obj/portfolio_minute_probe/audit.so replay/tests/sqlite/replay_audit.c -ldl -lsqlite3
	$(PYTHON) -B backtest/tests/mutate_allocation_minute.py

.PHONY: test-account-minute-core test-external-account-minute test-account-minute
.PHONY: benchmark-account-minute demo-account-minute mutate-account-minute
test-account-minute-core:
	$(GPRBUILD) -p -j$(JOBS) -P backtest/tests/portfolio_minute_tests.gpr test_minute_settings.adb
	./build/bin/test_minute_settings --account
	$(GPRBUILD) -p -j$(JOBS) -P backtest/tests/portfolio_minute_tests.gpr --subdirs=account-opt test_minute_settings.adb -cargs:Ada -O2 -gnata -gnato
	./build/bin/account-opt/test_minute_settings --account

test-external-account-minute:
	@set -eu; scratch=$$(mktemp -d); trap 'rm -rf "$$scratch"' EXIT; \
	cp backtest/tests/external_account_minute.gpr backtest/tests/test_cash_deferral.adb examples/ada/example_minute_account_feedback.adb "$$scratch/"; \
	GPR_PROJECT_PATH="$(CURDIR)/gpr" $(GPRBUILD) -p -j$(JOBS) -P "$$scratch/external_account_minute.gpr"; \
	"$$scratch/bin/example_minute_account_feedback" > "$$scratch/result"; \
	diff -u examples/ada/expected/example_minute_account_feedback.txt "$$scratch/result"; \
	"$$scratch/bin/test_cash_deferral"; \
	GPR_PROJECT_PATH="$(CURDIR)/gpr" $(GPRBUILD) -p -j$(JOBS) -P "$$scratch/external_account_minute.gpr" --subdirs=account-opt test_cash_deferral.adb -cargs:Ada -O2 -gnata -gnato; \
	"$$scratch/bin/account-opt/test_cash_deferral"

.PHONY: prepare-account-minute check-account-minute-oracle
prepare-account-minute: test-account-minute-core test-external-account-minute
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_storage_cli.gpr
	$(GPRBUILD) -p -j$(JOBS) -P backtest/tests/portfolio_minute_probe.gpr
	$(CC) -std=c11 -Wall -Wextra -Werror -shared -fPIC -o build/obj/portfolio_minute_probe/audit.so replay/tests/sqlite/replay_audit.c -ldl -lsqlite3

test-account-minute: prepare-account-minute
test-account-minute check-account-minute-oracle:
	$(PYTHON) -B backtest/tests/portfolio_minute_oracle.py --account

demo-account-minute:
	$(GPRBUILD) -p -j$(JOBS) -P examples/ada/api_examples.gpr example_minute_account_feedback.adb
	./build/bin/example_minute_account_feedback

benchmark-account-minute:
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_storage_cli.gpr
	$(GPRBUILD) -p -j$(JOBS) -P backtest/tests/portfolio_minute_probe.gpr --subdirs=portfolio-opt -cargs:Ada -O2
	$(PYTHON) -B backtest/tests/portfolio_minute_oracle.py --benchmark-account

mutate-account-minute:
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_storage_cli.gpr
	mkdir -p build/obj/portfolio_minute_probe
	$(CC) -std=c11 -Wall -Wextra -Werror -shared -fPIC -o build/obj/portfolio_minute_probe/audit.so replay/tests/sqlite/replay_audit.c -ldl -lsqlite3
	$(PYTHON) -B backtest/tests/mutate_minute_account.py

.PHONY: build-portfolio-minute test-portfolio-minute-core test-portfolio-minute test-external-portfolio-minute
.PHONY: demo-portfolio-minute benchmark-portfolio-minute mutate-portfolio-minute
build-portfolio-minute: build-backtest

test-portfolio-minute-core:
	$(GPRBUILD) -p -j$(JOBS) -P backtest/tests/portfolio_minute_tests.gpr
	./build/bin/test_minute_portfolio
	./build/bin/test_minute_settings

test-external-portfolio-minute:
	@set -eu; scratch=$$(mktemp -d); trap 'rm -rf "$$scratch"' EXIT; \
	cp backtest/tests/external_portfolio_minute.gpr examples/ada/example_minute_portfolio.adb "$$scratch/"; \
	GPR_PROJECT_PATH="$(CURDIR)/gpr" $(GPRBUILD) -p -j$(JOBS) -P "$$scratch/external_portfolio_minute.gpr"; \
	"$$scratch/bin/example_minute_portfolio" > "$$scratch/result"; \
	diff -u examples/ada/expected/example_minute_portfolio.txt "$$scratch/result"

.PHONY: prepare-portfolio-minute check-portfolio-minute-oracle
prepare-portfolio-minute: test-portfolio-minute-core test-external-portfolio-minute
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_storage_cli.gpr
	$(GPRBUILD) -p -j$(JOBS) -P backtest/tests/portfolio_minute_probe.gpr
	$(CC) -std=c11 -Wall -Wextra -Werror -shared -fPIC -o build/obj/portfolio_minute_probe/audit.so replay/tests/sqlite/replay_audit.c -ldl -lsqlite3

test-portfolio-minute: prepare-portfolio-minute
test-portfolio-minute check-portfolio-minute-oracle:
	$(PYTHON) -B backtest/tests/portfolio_minute_oracle.py

demo-portfolio-minute:
	$(GPRBUILD) -p -j$(JOBS) -P examples/ada/api_examples.gpr example_minute_portfolio.adb
	./build/bin/example_minute_portfolio

benchmark-portfolio-minute:
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_storage_cli.gpr
	$(GPRBUILD) -p -j$(JOBS) -P backtest/tests/portfolio_minute_probe.gpr --subdirs=portfolio-opt -cargs:Ada -O2
	$(PYTHON) -B backtest/tests/portfolio_minute_oracle.py --benchmark

mutate-portfolio-minute:
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_storage_cli.gpr
	mkdir -p build/obj/portfolio_minute_probe
	$(CC) -std=c11 -Wall -Wextra -Werror -shared -fPIC -o build/obj/portfolio_minute_probe/audit.so replay/tests/sqlite/replay_audit.c -ldl -lsqlite3
	$(PYTHON) -B backtest/tests/mutate_minute_portfolio.py

test-backtest:
	$(GPRBUILD) -p -j$(JOBS) -P backtest/tests/backtest_tests.gpr test_backtest.adb
	./build/bin/test_backtest
	$(GPRBUILD) -p -j$(JOBS) -P backtest/examples/backtest_example.gpr
	python3 -B backtest/tests/trace_oracle.py ./build/bin/example_backtest

demo-backtest:
	$(GPRBUILD) -p -j$(JOBS) -P backtest/examples/backtest_example.gpr
	./build/bin/example_backtest

benchmark-backtest:
	$(GPRBUILD) -p -j$(JOBS) -P backtest/tests/backtest_tests.gpr --subdirs=backtest-opt benchmark_backtest.adb -cargs:Ada -O2
	python3 -B backtest/tests/benchmark_backtest.py

test-portfolio:
	$(GPRBUILD) -p -j$(JOBS) -P backtest/tests/backtest_tests.gpr test_portfolio.adb
	./build/bin/test_portfolio
	$(GPRBUILD) -p -j$(JOBS) -P backtest/tests/backtest_tests.gpr test_account_feedback.adb
	./build/bin/test_account_feedback
	$(GPRBUILD) -p -j$(JOBS) -P backtest/tests/backtest_tests.gpr test_allocation.adb
	./build/bin/test_allocation
	$(GPRBUILD) -p -j$(JOBS) -P backtest/examples/portfolio_example.gpr
	python3 -B backtest/tests/portfolio_oracle.py ./build/bin/example_portfolio ./build/bin/test_portfolio

demo-portfolio:
	$(GPRBUILD) -p -j$(JOBS) -P backtest/examples/portfolio_example.gpr
	./build/bin/example_portfolio

demo-account-feedback:
	$(GPRBUILD) -p -j$(JOBS) -P examples/ada/api_examples.gpr example_account_feedback.adb
	./build/bin/example_account_feedback

demo-portfolio-allocation:
	$(GPRBUILD) -p -j$(JOBS) -P examples/ada/api_examples.gpr example_portfolio_allocation.adb
	./build/bin/example_portfolio_allocation

benchmark-allocation:
	$(GPRBUILD) -p -j$(JOBS) -P backtest/tests/backtest_tests.gpr --subdirs=allocation-opt benchmark_allocation.adb -cargs:Ada -O2
	$(PYTHON) -B backtest/tests/benchmark_allocation.py

benchmark-portfolio:
	$(GPRBUILD) -p -j$(JOBS) -P backtest/tests/backtest_tests.gpr --subdirs=portfolio-opt benchmark_backtest.adb -cargs:Ada -O2
	python3 -B backtest/tests/benchmark_backtest.py --portfolio

test-optimization: test-optimization-parallel
	$(GPRBUILD) -p -j$(JOBS) -P optimization/tests/optimization_tests.gpr test_optimization.adb test_optimization_analysis.adb
	$(PYTHON) -B optimization/tests/test_optimization.py
	./build/bin/test_optimization_analysis

OPTIMIZATION_STRESS_RUNS ?= 12
OPTIMIZATION_FAULT_RUNTIME ?= portable
test-optimization-parallel:
	$(GPRBUILD) -p -j$(JOBS) -P optimization/tests/optimization_tests.gpr -XOPTIMIZATION_FAULT_RUNTIME=$(OPTIMIZATION_FAULT_RUNTIME) test_optimization_parallel.adb
	$(PYTHON) -B -c 'import subprocess; [subprocess.run(["./build/bin/test_optimization_parallel", "$(OPTIMIZATION_FAULT_RUNTIME)"], check=True, timeout=30) for _ in range(int("$(OPTIMIZATION_STRESS_RUNS)"))]'

test-external-optimization:
	$(PYTHON) -B optimization/tests/test_external.py --gprbuild "$(GPRBUILD)" --jobs "$(JOBS)"

demo-optimization:
	$(GPRBUILD) -p -j$(JOBS) -P examples/ada/api_examples.gpr example_optimization_fixed.adb example_optimization_account.adb
	./build/bin/example_optimization_fixed
	./build/bin/example_optimization_account --all

OPTIMIZATION_WORKERS ?= 4
demo-optimization-parallel:
	$(GPRBUILD) -p -j$(JOBS) -P examples/ada/api_examples.gpr example_optimization_fixed.adb example_optimization_account.adb
	./build/bin/example_optimization_fixed $(OPTIMIZATION_WORKERS)
	./build/bin/example_optimization_account $(OPTIMIZATION_WORKERS)

benchmark-optimization:
	$(GPRBUILD) -p -j$(JOBS) -P optimization/tests/optimization_tests.gpr --subdirs=optimization-opt benchmark_optimization.adb -cargs:Ada -O2
	$(PYTHON) -B optimization/tests/benchmark_optimization.py

benchmark-optimization-parallel:
	$(GPRBUILD) -p -j$(JOBS) -P optimization/tests/optimization_tests.gpr --subdirs=optimization-opt benchmark_optimization.adb -cargs:Ada -O2
	$(PYTHON) -B optimization/tests/benchmark_optimization.py --parallel

test-optimization-analysis:
	$(GPRBUILD) -p -j$(JOBS) -P optimization/tests/optimization_tests.gpr test_optimization_analysis.adb
	./build/bin/test_optimization_analysis

demo-optimization-analysis:
	$(GPRBUILD) -p -j$(JOBS) -P examples/ada/api_examples.gpr example_optimization_analysis.adb
	./build/bin/example_optimization_analysis

benchmark-optimization-analysis:
	$(GPRBUILD) -p -j$(JOBS) -P optimization/tests/optimization_tests.gpr --subdirs=optimization-analysis-opt benchmark_optimization_analysis.adb -cargs:Ada -O2
	$(PYTHON) -B optimization/tests/benchmark_optimization_analysis.py

test-validation:
	$(GPRBUILD) -p -j$(JOBS) -P validation/tests/validation_tests.gpr test_validation.adb
	./build/bin/test_validation

test-external-validation:
	$(PYTHON) -B validation/tests/test_external.py --gprbuild "$(GPRBUILD)" --jobs "$(JOBS)"

demo-validation:
	$(GPRBUILD) -p -j$(JOBS) -P examples/ada/api_examples.gpr example_validation.adb
	./build/bin/example_validation

benchmark-validation:
	$(GPRBUILD) -p -j$(JOBS) -P examples/ada/api_examples.gpr --subdirs=validation-opt example_validation.adb -cargs:Ada -O2
	$(PYTHON) -B validation/tests/benchmark_validation.py

test-validation-sensitivity:
	$(GPRBUILD) -p -j$(JOBS) -P validation/tests/validation_tests.gpr test_sensitivity.adb
	./build/bin/test_sensitivity

test-external-validation-sensitivity:
	$(PYTHON) -B validation/tests/test_external.py --gprbuild "$(GPRBUILD)" --jobs "$(JOBS)" --sensitivity

demo-validation-sensitivity:
	$(GPRBUILD) -p -j$(JOBS) -P examples/ada/api_examples.gpr example_sensitivity.adb
	./build/bin/example_sensitivity

benchmark-validation-sensitivity:
	$(GPRBUILD) -p -j$(JOBS) -P examples/ada/api_examples.gpr --subdirs=sensitivity-opt example_sensitivity.adb -cargs:Ada -O2
	$(PYTHON) -B validation/tests/benchmark_sensitivity.py

# Compiled API examples shown in docs/example-*.md (MARKET-DOC-008):
# build them against the public library projects, run each twice and compare
# the output with examples/ada/expected/. The SQLite example needs Alire.
test-validation-continuous:
	$(GPRBUILD) -p -j$(JOBS) -P validation/tests/validation_tests.gpr test_continuous.adb
	./build/bin/test_continuous

test-external-validation-continuous:
	python3 -B validation/tests/test_external.py --gprbuild "$(GPRBUILD)" --jobs "$(JOBS)" --continuous

demo-validation-continuous:
	$(GPRBUILD) -p -j$(JOBS) -P examples/ada/api_examples.gpr example_continuous.adb
	./build/bin/example_continuous

benchmark-validation-continuous:
	$(GPRBUILD) -p -j$(JOBS) -P examples/ada/api_examples.gpr example_continuous.adb
	python3 -B validation/tests/benchmark_continuous.py ./build/bin/example_continuous

.PHONY: test-validation-benchmarks test-external-validation-benchmarks demo-validation-benchmarks benchmark-validation-benchmarks
test-validation-benchmarks:
	$(GPRBUILD) -p -j$(JOBS) -P validation/tests/validation_tests.gpr test_benchmarks.adb
	$(PYTHON) -B validation/tests/benchmark_oracle.py ./build/bin/test_benchmarks
	$(MAKE) demo-validation-benchmarks

test-external-validation-benchmarks:
	$(PYTHON) -B validation/tests/test_external.py --gprbuild "$(GPRBUILD)" --jobs "$(JOBS)" --benchmarks

demo-validation-benchmarks:
	$(GPRBUILD) -p -j$(JOBS) -P examples/ada/api_examples.gpr example_benchmarks.adb
	./build/bin/example_benchmarks

benchmark-validation-benchmarks:
	$(GPRBUILD) -p -j$(JOBS) -P examples/ada/api_examples.gpr example_benchmarks.adb
	$(PYTHON) -B validation/tests/profile_benchmarks.py ./build/bin/example_benchmarks

.PHONY: test-validation-statistics test-external-validation-statistics demo-validation-statistics benchmark-validation-statistics
test-validation-statistics:
	$(GPRBUILD) -p -j$(JOBS) -P validation/tests/validation_tests.gpr test_statistics.adb
	$(PYTHON) -B validation/tests/statistics_oracle.py ./build/bin/test_statistics

test-external-validation-statistics:
	$(PYTHON) -B validation/tests/test_external.py --gprbuild "$(GPRBUILD)" --jobs "$(JOBS)" --statistics

demo-validation-statistics:
	$(GPRBUILD) -p -j$(JOBS) -P examples/ada/api_examples.gpr example_statistics.adb
	./build/bin/example_statistics

benchmark-validation-statistics:
	$(GPRBUILD) -p -j$(JOBS) -P validation/tests/validation_tests.gpr profile_statistics.adb
	$(PYTHON) -B validation/tests/profile_statistics.py ./build/bin/profile_statistics

.PHONY: test-validation-continuous-sensitivity demo-validation-continuous-sensitivity test-external-validation-continuous-sensitivity benchmark-validation-continuous-sensitivity
test-validation-continuous-sensitivity: demo-validation-continuous-sensitivity

demo-validation-continuous-sensitivity:
	$(GPRBUILD) -p -j$(JOBS) -P examples/ada/api_examples.gpr example_continuous_sensitivity.adb
	./build/bin/example_continuous_sensitivity

test-external-validation-continuous-sensitivity:
	$(PYTHON) -B validation/tests/test_external.py --gprbuild "$(GPRBUILD)" --jobs "$(JOBS)" --continuous-sensitivity

benchmark-validation-continuous-sensitivity:
	$(GPRBUILD) -p -j$(JOBS) -P validation/tests/validation_tests.gpr profile_continuous_sensitivity.adb
	$(PYTHON) -B validation/tests/profile_continuous_sensitivity.py ./build/bin/profile_continuous_sensitivity

.PHONY: test-validation-stability test-validation-regimes test-external-validation-regimes demo-validation-regimes benchmark-validation-regimes
test-validation-stability:
	$(GPRBUILD) -p -j$(JOBS) -P validation/tests/validation_tests.gpr test_stability.adb
	./build/bin/test_stability

test-validation-regimes: demo-validation-regimes
	$(GPRBUILD) -p -j$(JOBS) -P validation/tests/validation_tests.gpr test_regimes.adb
	$(PYTHON) -B validation/tests/regimes_oracle.py ./build/bin/test_regimes ./build/bin/example_regimes

test-external-validation-regimes:
	$(PYTHON) -B validation/tests/test_external.py --gprbuild "$(GPRBUILD)" --jobs "$(JOBS)" --regimes

demo-validation-regimes:
	$(GPRBUILD) -p -j$(JOBS) -P examples/ada/api_examples.gpr example_regimes.adb
	./build/bin/example_regimes

benchmark-validation-regimes:
	$(GPRBUILD) -p -j$(JOBS) -P validation/tests/validation_tests.gpr profile_regimes.adb
	$(PYTHON) -B validation/tests/profile_regimes.py ./build/bin/profile_regimes

test-examples:
	$(GPRBUILD) -p -j$(JOBS) -P examples/ada/api_examples.gpr
	python3 -B examples/ada/run_examples.py

# Build the application of docs/getting-started.md in a new directory outside
# the source tree. The first target needs only GNAT and GPRbuild, the second
# one Alire. The directory is removed after success; KEEP_APP=1 keeps it.
.PHONY: test-getting-started test-getting-started-alire
test-getting-started:
	sh examples/consumer/check.sh gprbuild "$(GPRBUILD)"

test-getting-started-alire:
	sh examples/consumer/check.sh alire "$(ALR)"

test-examples-storage:
	$(GPRBUILD) -p -j$(JOBS) -P examples/ada/storage_example.gpr
	python3 -B examples/ada/run_examples.py --storage

test-alpaca: build
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_alpaca.gpr
	$(GPRBUILD) -p -j$(JOBS) -P providers/alpaca/tests/alpaca_tests.gpr
	$(GPRBUILD) -p -j$(JOBS) -P providers/alpaca/tests/receipt_tests.gpr
	./build/bin/test_receipt
	sh providers/alpaca/tests/test_datasets.sh

test-intraday:
	$(GPRBUILD) -p -j$(JOBS) -P providers/alpaca/tests/intraday_tests.gpr
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_storage_cli.gpr
	$(PYTHON) -B providers/alpaca/tests/test_intraday.py -v
	$(PYTHON) -B providers/alpaca/tests/test_prices.py -v

benchmark-intraday: test-intraday
	$(PYTHON) -B providers/alpaca/tests/profile_intraday.py

test-storage: build
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_storage_cli.gpr
	$(GPRBUILD) -p -j$(JOBS) -P storage/sqlite/tests/storage_tests.gpr
	$(GPRBUILD) -p -j$(JOBS) -P providers/alpaca/tests/alpaca_tests.gpr
	python3 storage/sqlite/tests/test_storage.py

.PHONY: build-intraday-sync test-intraday-sync benchmark-intraday-sync
build-intraday-sync:
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_sync_cli.gpr
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_storage_cli.gpr
	$(GPRBUILD) -p -j$(JOBS) -P sync/tests/sync_tests.gpr minute_probe.adb

test-intraday-sync: build-intraday-sync
	$(PYTHON) -B sync/tests/test_minutes.py -v

benchmark-intraday-sync: build-intraday-sync
	$(PYTHON) -B sync/tests/profile_minutes.py

test-sync:
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_sync_cli.gpr
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_storage_cli.gpr
	$(GPRBUILD) -p -j$(JOBS) -P sync/tests/sync_tests.gpr
	python3 sync/tests/test_sync.py

test-web:
	$(GPRBUILD) -p -j$(JOBS) -P services/market_http/tests/sparrow_probe.gpr
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_server.gpr
	$(GPRBUILD) -p -j$(JOBS) -P services/market_http/tests/web_fault_server.gpr
	python3 services/market_http/tests/test_web.py

history-test-build:
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_history_server.gpr -XMARKET_WEB_PROFILE=demo
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_storage_cli.gpr
	$(CC) -std=c11 -Wall -Wextra -Werror -shared -fPIC -o build/obj/market_history_server/history_audit.so services/market_history/tests/history_audit.c -ldl -lsqlite3

test-history-web: history-test-build
	python3 -B services/market_history/tests/test_history.py
	python3 -B services/market_history/tests/test_minute_history.py

test-indicator-web: history-test-build
	$(GPRBUILD) -p -j$(JOBS) -P services/market_history/tests/analysis_tests.gpr
	./build/bin/test_analysis
	python3 -B services/market_history/tests/test_indicator_web.py
	python3 -B services/market_history/tests/test_minute_analysis.py

test-https:
	$(GPRBUILD) -p -j$(JOBS) -P providers/alpaca/tests/https/https_tests.gpr
	$(GPRBUILD) -p -j$(JOBS) -P providers/alpaca/tests/receipt_tests.gpr
	./build/bin/test_receipt
	$(CC) -std=c11 -Wall -Wextra -Werror -shared -fPIC -o build/obj/https_tests/resolver.so providers/alpaca/tests/https_resolver.c -ldl
	python3 -B providers/alpaca/tests/test_https.py

test-filesystem:
	$(GPRBUILD) -p -j$(JOBS) -P filesystem/tests/filesystem_tests.gpr
	$(GPRBUILD) -p -j$(JOBS) -P filesystem/tests/storage_lock_tests.gpr
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_storage_cli.gpr
	$(GPRBUILD) -p -j$(JOBS) -P providers/alpaca/tests/alpaca_tests.gpr
	$(CC) -std=c11 -Wall -Wextra -Werror -shared -fPIC -o build/obj/filesystem_tests/faults.so filesystem/tests/faults.c -ldl
	python3 -B filesystem/tests/test_filesystem.py

build-data-access:
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_data_request.gpr
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_data_service.gpr
	$(GPRBUILD) -p -j$(JOBS) -P services/market_data/tests/service_tls.gpr

test-data-access: build-data-access
	python3 -B services/market_data/tests/test_data_access.py

# SECRETS-001: the offline proof of paired credential provisioning. The example
# target needs only Python and Git; the other adds the unmodified Ada service. The
# optional check against a disposable OpenBao is qualify-openbao, below, and is not
# part of either.
.PHONY: test-openbao-example test-openbao-provisioning qualify-openbao qualify-openbao-persistent qualify-openbao-systemd
test-openbao-example:
	$(PYTHON) -B deploy/examples/openbao/test_safety.py
	$(PYTHON) -B deploy/examples/openbao/test_persistence.py
	$(PYTHON) -B deploy/examples/openbao/test_platforms.py
	$(PYTHON) -B deploy/examples/openbao/test_provisioning.py
	$(PYTHON) -B deploy/examples/openbao/test_guest.py
	$(PYTHON) -B deploy/examples/openbao/test_systemd_creds.py

test-openbao-provisioning: build-data-access test-openbao-example
	$(PYTHON) -B deploy/examples/openbao/test_service.py

# SECRETS-002: opt-in, never in CI. Runs only the executable recorded in
# deploy/examples/openbao/openbao-release.json, which the operator downloads and
# verifies as its README describes: make qualify-openbao OPENBAO_BIN=/path/to/bao
OPENBAO_BIN ?=
qualify-openbao:
	OPENBAO_BIN="$(OPENBAO_BIN)" $(PYTHON) -B deploy/examples/openbao/integration_openbao.py pinned

# SECRETS-003: the same rules, for a server with TLS, Raft storage, unsealing and
# restored snapshots. Also needs openssl.
qualify-openbao-persistent:
	OPENBAO_BIN="$(OPENBAO_BIN)" $(PYTHON) -B deploy/examples/openbao/integration_persistence.py pinned

# SECRETS-004: the whole delivery in a disposable Debian 13 guest. Also needs QEMU, KVM,
# the image recorded in deploy/examples/openbao/guest-image.json, and the executables of
# build-data-access, which it does not build: make qualify-openbao-systemd
# OPENBAO_BIN=/path/to/bao GUEST_IMAGE=/path/to/image.qcow2
GUEST_IMAGE ?=
qualify-openbao-systemd:
	OPENBAO_BIN="$(OPENBAO_BIN)" GUEST_IMAGE="$(GUEST_IMAGE)" $(PYTHON) -B deploy/examples/openbao/integration_systemd.py pinned

test-export-import: build-data-access
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_storage_cli.gpr
	python3 -B services/market_data/tests/test_export_import.py

build-frontend:
	rm -f $(TERMINAL)/generated/market-web-terminal_assets.adb $(TERMINAL)/generated/manifest.json
	cd $(FRONTEND) && $(NPM) ci --no-audit --no-fund && $(NPM) run typecheck && $(NPM) run build
	python3 $(FRONTEND)/scripts/embed_assets.py

build-terminal:
	rm -f build/bin/market-terminal
	$(MAKE) build-frontend
	python3 $(FRONTEND)/scripts/embed_assets.py --check
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_server.gpr -XMARKET_WEB_PROFILE=terminal

test-frontend: build-terminal
	cd $(FRONTEND) && $(NPM) run test:unit
	python3 -B services/market_http/tests/test_terminal.py
	cd $(FRONTEND) && $(NPM) run test:browser -- terminal.spec.ts

build-history-terminal:
	rm -f build/bin/market-history-terminal $(HISTORY_TERMINAL)/generated/market-web-terminal_assets.adb $(HISTORY_TERMINAL)/generated/manifest.json
	cd $(FRONTEND) && $(NPM) ci --no-audit --no-fund && $(NPM) run typecheck && $(NPM) run build -- --mode history
	python3 $(FRONTEND)/scripts/embed_assets.py --history
	python3 $(FRONTEND)/scripts/embed_assets.py --history --check
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_history_server.gpr -XMARKET_WEB_PROFILE=history_terminal

test-history-terminal: build-history-terminal
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_storage_cli.gpr
	cd $(FRONTEND) && $(NPM) run test:unit
	cd $(FRONTEND) && $(NPM) run test:browser -- --config playwright.history.config.ts

build-collection-terminal:
	rm -f build/bin/market-collection-terminal $(COLLECTION_TERMINAL)/generated/market-web-terminal_assets.adb $(COLLECTION_TERMINAL)/generated/manifest.json
	cd $(FRONTEND) && $(NPM) ci --no-audit --no-fund && $(NPM) run typecheck && $(NPM) run build -- --mode collection
	python3 $(FRONTEND)/scripts/embed_assets.py --collection
	python3 $(FRONTEND)/scripts/embed_assets.py --collection --check
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_collection_terminal.gpr -XMARKET_WEB_PROFILE=collection_terminal

test-collection-terminal: build-collection-terminal
	$(MAKE) build-terminal
	$(MAKE) build-history-terminal
	$(GPRBUILD) -p -j$(JOBS) -P services/market_data/tests/service_tls.gpr
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_storage_cli.gpr
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_history_server.gpr -XMARKET_WEB_PROFILE=demo
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_server.gpr -XMARKET_WEB_PROFILE=demo
	$(MAKE) build-collection-audit
	python3 -B services/market_collection/tests/test_collection.py
	cd $(FRONTEND) && $(NPM) run test:browser -- --config playwright.collection.config.ts

build-collection-audit:
	mkdir -p build/obj/market_collection_terminal
	$(CC) -std=c11 -Wall -Wextra -Werror -shared -fPIC -o build/obj/market_collection_terminal/collection_audit.so services/market_collection/tests/collection_audit.c -ldl -lsqlite3

test-synchronization-terminal: build-collection-terminal
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_storage_cli.gpr
	$(GPRBUILD) -p -j$(JOBS) -P services/market_data/tests/service_tls.gpr
	$(MAKE) build-collection-audit
	python3 -B services/market_collection/tests/test_synchronization.py
	cd $(FRONTEND) && $(NPM) run test:browser -- --config playwright.synchronization.config.ts

check: test
	git diff --check

# API documentation (MARKET-DOC-001). Output stays under build/docs. The
# published SQLite and calendar libraries import Sparrow through alire.toml
# (MARKET-DOC-019): run `alr -n build --stop-after=generation` once, then the
# targets that run GNATdoc (docs, docs-check, docs-coverage,
# docs-coverage-baseline, docs-source-pin and docs-source-pin-adopt) as `alr -n exec -- make docs-check`.
docs-tools:
	$(DOCS_TOOL) tools

docs:
	$(DOCS_TOOL) build

docs-check: test-docs docs
	$(DOCS_TOOL) check

docs-coverage:
	$(DOCS_TOOL) coverage

docs-coverage-baseline:
	$(DOCS_TOOL) coverage --write-baseline

docs-inventory:
	$(DOCS_TOOL) inventory

# Documentation-only changes: Ada code tokens must equal those of TOKEN_BASE.
TOKEN_BASE ?= origin/main
docs-tokens:
	$(DOCS_TOOL) tokens --base "$(TOKEN_BASE)"

# Feature and documentation changes (MARKET-DOC-011): no new gap-baseline
# entries, scope reductions or undocumented new declarations relative to the
# merge base of HEAD and DOCS_BASE (a stacked change passes its parent branch).
# Needs only Python and Git.
DOCS_BASE ?= origin/main
docs-guard:
	$(DOCS_TOOL) guard --base "$(DOCS_BASE)"

# Source browsing (MARKET-DOC-021A/B, 022): when a published specification or
# body, or anything that changes the pristine GNATdoc output, changes, docs-guard
# and docs-check reject the committed evidence. docs-source-pin writes a candidate
# with the enhancer's official utility under build/docs/source-pin, checks it
# independently and lists what it would authorize; docs-source-pin-adopt also
# writes it and its digest into the tree for review in the pull request. The
# same targets refresh the authored guide contract (docs/gnatdoc/authored.json)
# after an edit to a published guide or example (MARKET-DOC-025).
# SOURCE_SCHEMA=1|2 chooses the evidence schema (default: the configured one).
SOURCE_SCHEMA ?=
SOURCE_PIN_ARGS = $(if $(SOURCE_SCHEMA),--schema $(SOURCE_SCHEMA))
docs-source-pin:
	$(DOCS_TOOL) source-pin $(SOURCE_PIN_ARGS)

docs-source-pin-adopt:
	$(DOCS_TOOL) source-pin --adopt $(SOURCE_PIN_ARGS)

# Chromium checks of source navigation and of the guides (MARKET-DOC-026) in
# the built site. Run `make docs` first; needs `npm ci` and `npm exec --
# playwright install chromium` in web/frontend, or
# PLAYWRIGHT_MODULE=/path/to/node_modules/@playwright/test.
docs-browser:
	node docs/gnatdoc/tests/source_browser.mjs build/docs/site
	node docs/gnatdoc/tests/guide_browser.mjs build/docs/site

# GitHub Pages: stage the site verified by docs-check with its publication
# record (PAGES_ARGS=--allow-modified previews uncommitted changes), and
# compare a live publication with that record.
PAGES_ARGS ?=
PAGES_URL ?= https://zackboll.github.io/ada-market-framework/
docs-pages:
	$(DOCS_TOOL) pages $(PAGES_ARGS)

docs-live:
	$(DOCS_TOOL) live --base-url "$(PAGES_URL)"

test-docs:
	$(PYTHON) -B docs/gnatdoc/tests/test_ada_names.py
	$(PYTHON) -B docs/gnatdoc/tests/test_docs.py

demo: build
	./build/bin/market inspect tests/fixtures/synthetic_bars.csv

clean:
	rm -rf build

.PHONY: test-validation-inference test-validation-multiple-testing test-validation-overfitting test-external-validation-overfitting demo-validation-overfitting benchmark-validation-overfitting
# One linked oracle exercises the interfaces together; Make deduplicates it.
test-validation-inference test-validation-multiple-testing: test-validation-overfitting

test-validation-overfitting:
	$(GPRBUILD) -p -j$(JOBS) -P validation/tests/validation_tests.gpr test_overfitting.adb test_capture.adb
	$(PYTHON) -B validation/tests/overfitting_oracle.py ./build/bin/test_overfitting
	./build/bin/test_capture

test-external-validation-overfitting:
	$(PYTHON) -B validation/tests/test_external.py --gprbuild "$(GPRBUILD)" --jobs "$(JOBS)" --overfitting

demo-validation-overfitting:
	$(GPRBUILD) -p -j$(JOBS) -P examples/ada/api_examples.gpr example_overfitting.adb
	./build/bin/example_overfitting

benchmark-validation-overfitting: test-validation-overfitting
	$(PYTHON) -B validation/tests/profile_overfitting.py

# CI runs the selected Make goals serially. Within each family, the imported
# projects have the same compiler settings. Share their objects per job and
# optimization level. Keep local paths and the fault-runtime build separate.
minute_build_dir = $(if $(filter 1,$(REUSE_MINUTE_OBJECTS)),$(1),$(2))-O$$opt

.PHONY: test-optimization-minute-core test-external-optimization-minute test-optimization-minute
.PHONY: demo-optimization-minute benchmark-optimization-minute mutate-optimization-minute optimization-minute-probe

optimization-minute-probe:
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_storage_cli.gpr
	$(PYTHON) -B optimization/tests/optimization_minute_oracle.py prepare
	$(GPRBUILD) -p -j$(JOBS) -P optimization/tests/optimization_minute_probe.gpr --subdirs=opt-minute-O2 -cargs:Ada -O2
	$(CC) -std=c11 -Wall -Wextra -Werror -shared -fPIC -o build/obj/optimization_minute_probe/audit.so replay/tests/sqlite/replay_audit.c -ldl -lsqlite3

test-optimization-minute: optimization-minute-probe test-optimization-minute-core test-external-optimization-minute
	$(GPRBUILD) -p -j$(JOBS) -P optimization/tests/optimization_minute_probe.gpr --subdirs=opt-minute-O0 -cargs:Ada -O0
ifeq ($(PARALLEL_MINUTE_ORACLES),1)
	$(MAKE) --no-print-directory --output-sync=target --keep-going -j2 check-opt-minute-O0 check-opt-minute-O2
else
	$(PYTHON) -B optimization/tests/optimization_minute_oracle.py opt-minute-O0
	$(PYTHON) -B optimization/tests/optimization_minute_oracle.py opt-minute-O2
endif

# Only run the two read-only checks concurrently, after both binaries and
# the audit library have been built. Each process creates a private fixture.
.PHONY: check-opt-minute-O0 check-opt-minute-O2
check-opt-minute-O0 check-opt-minute-O2:
	$(PYTHON) -B optimization/tests/optimization_minute_oracle.py $(patsubst check-%,%,$@)

benchmark-optimization-minute: optimization-minute-probe
	$(PYTHON) -B optimization/tests/benchmark_optimization_minute.py

mutate-optimization-minute:
	$(PYTHON) -B optimization/tests/mutate_optimization_minute.py

demo-optimization-minute:
	$(GPRBUILD) -p -j$(JOBS) -P examples/ada/api_examples.gpr example_minute_optimization.adb
	./build/bin/example_minute_optimization

test-external-optimization-minute:
	@set -eu; scratch=$$(mktemp -d); trap 'rm -rf "$$scratch"' EXIT; \
	cp optimization/tests/external_optimization_minute.gpr examples/ada/example_minute_optimization.adb "$$scratch/"; \
	for opt in 0 2; do \
	  dir=$(call minute_build_dir,opt-minute,optimization-minute); \
	  GPR_PROJECT_PATH="$(CURDIR)/gpr" $(GPRBUILD) -p -j$(JOBS) -P "$$scratch/external_optimization_minute.gpr" --subdirs=$$dir -cargs:Ada -O$$opt -gnata -gnato; \
	  "$$scratch/bin/$$dir/example_minute_optimization" > "$$scratch/result"; \
	  diff -u examples/ada/expected/example_minute_optimization.txt "$$scratch/result"; \
	done

test-optimization-minute-core:
	@set -eu; for opt in 0 2; do \
	  dir=$(call minute_build_dir,opt-minute,minute-sweep); \
	  $(GPRBUILD) -p -j$(JOBS) -P optimization/tests/optimization_minute_tests.gpr --subdirs=$$dir -cargs:Ada -O$$opt; \
	  $(PYTHON) -B optimization/tests/check_minute_ids.py ./build/bin/$$dir/test_optimization_minute; \
	  ./build/bin/$$dir/test_sweep_allocation; \
	done

.PHONY: test-optimization-minute-parallel test-external-optimization-minute-parallel demo-optimization-minute-parallel
.PHONY: mutate-optimization-minute-parallel benchmark-optimization-minute-parallel

test-optimization-minute-parallel:
	@set -eu; for opt in 0 2; do \
	  dir=minute-parallel-$(OPTIMIZATION_FAULT_RUNTIME)-O$$opt; \
	  $(GPRBUILD) -p -j$(JOBS) -P optimization/tests/optimization_tests.gpr --subdirs=$$dir \
	    -XOPTIMIZATION_FAULT_RUNTIME=$(OPTIMIZATION_FAULT_RUNTIME) test_optimization_minute_parallel.adb -cargs:Ada -O$$opt; \
	  $(PYTHON) -B -c 'import subprocess,sys; [subprocess.run(sys.argv[1:], check=True, timeout=30) for _ in range(int("$(OPTIMIZATION_STRESS_RUNS)"))]' ./build/bin/$$dir/test_optimization_minute_parallel $(OPTIMIZATION_FAULT_RUNTIME); \
	done

test-external-optimization-minute-parallel: test-external-optimization-minute
	@set -eu; scratch=$$(mktemp -d); trap 'rm -rf "$$scratch"' EXIT; \
	cp optimization/tests/external_optimization_minute.gpr optimization/tests/test_sweep_allocation.adb "$$scratch/"; \
	GPR_PROJECT_PATH="$(CURDIR)/gpr" $(GPRBUILD) -p -j$(JOBS) -P "$$scratch/external_optimization_minute.gpr" test_sweep_allocation.adb -cargs:Ada -O2; \
	"$$scratch/bin/test_sweep_allocation"

demo-optimization-minute-parallel: demo-optimization-minute

mutate-optimization-minute-parallel:
	$(PYTHON) -B optimization/tests/mutate_optimization_minute_parallel.py

benchmark-optimization-minute-parallel: optimization-minute-probe
	$(PYTHON) -B optimization/tests/benchmark_optimization_minute_parallel.py

# OPTIMIZATION-006: offline analysis of completed minute sweeps. The core
# target needs no SQLite; test-optimization-minute adds the memory/SQLite probe.
.PHONY: test-optimization-minute-analysis test-external-optimization-minute-analysis
.PHONY: demo-optimization-minute-analysis mutate-optimization-minute-analysis benchmark-optimization-minute-analysis
OPTIMIZATION_ANALYSIS_SCENARIOS ?= 1200

test-optimization-minute-analysis:
	@set -eu; for opt in 0 2; do \
	  dir=minute-analysis-O$$opt; \
	  $(GPRBUILD) -p -j$(JOBS) -P optimization/tests/optimization_minute_analysis_tests.gpr --subdirs=$$dir \
	    test_optimization_minute_analysis.adb test_minute_analysis_fabricated.adb minute_analysis_oracle_driver.adb \
	    -cargs:Ada -O$$opt; \
	  $(PYTHON) -B -c 'import subprocess,sys; subprocess.run(sys.argv[1:], check=True, timeout=60)' ./build/bin/$$dir/test_optimization_minute_analysis; \
	  ./build/bin/$$dir/test_minute_analysis_fabricated; \
	  $(PYTHON) -B optimization/tests/minute_analysis_oracle.py $$dir --scenarios $(OPTIMIZATION_ANALYSIS_SCENARIOS); \
	done

test-external-optimization-minute-analysis:
	@set -eu; scratch=$$(mktemp -d); trap 'rm -rf "$$scratch"' EXIT; \
	cp optimization/tests/external_optimization_minute_analysis.gpr examples/ada/example_minute_optimization_analysis.adb "$$scratch/"; \
	for opt in 0 2; do \
	  GPR_PROJECT_PATH="$(CURDIR)/gpr" $(GPRBUILD) -p -j$(JOBS) -P "$$scratch/external_optimization_minute_analysis.gpr" --subdirs=minute-analysis-O$$opt -cargs:Ada -O$$opt -gnata -gnato; \
	  "$$scratch/bin/minute-analysis-O$$opt/example_minute_optimization_analysis" > "$$scratch/result"; \
	  diff -u examples/ada/expected/example_minute_optimization_analysis.txt "$$scratch/result"; \
	done

demo-optimization-minute-analysis:
	$(GPRBUILD) -p -j$(JOBS) -P examples/ada/api_examples.gpr example_minute_optimization_analysis.adb
	./build/bin/example_minute_optimization_analysis

mutate-optimization-minute-analysis:
	$(PYTHON) -B optimization/tests/mutate_optimization_minute_analysis.py

benchmark-optimization-minute-analysis:
	$(GPRBUILD) -p -j$(JOBS) -P optimization/tests/optimization_minute_analysis_tests.gpr --subdirs=minute-analysis-O2 \
	  benchmark_optimization_minute_analysis.adb test_optimization_minute_analysis.adb -cargs:Ada -O2
	$(PYTHON) -B optimization/tests/benchmark_optimization_minute_analysis.py
	./build/bin/minute-analysis-O2/test_optimization_minute_analysis storage

.PHONY: test-validation-minute-core test-external-validation-minute

test-validation-minute-core:
	@set -eu; for opt in 0 2; do \
	  dir=$(call minute_build_dir,ci-holdouts,v9); \
	  $(GPRBUILD) -p -j$(JOBS) -P validation/tests/validation_minute_tests.gpr --subdirs=$$dir -cargs:Ada -O$$opt; \
	  $(PYTHON) -B validation/tests/minute_validation_oracle.py ./build/bin/$$dir/test_validation_minute; \
	done

test-external-validation-minute:
	@set -eu; scratch=$$(mktemp -d); trap 'rm -rf "$$scratch"' EXIT; \
	cp validation/tests/external_validation_minute.gpr examples/ada/example_minute_validation.adb "$$scratch/"; \
	for opt in 0 2; do \
	  dir=$(call minute_build_dir,ci-holdouts,v9); \
	  GPR_PROJECT_PATH="$(CURDIR)/gpr" $(GPRBUILD) -p -j$(JOBS) -P "$$scratch/external_validation_minute.gpr" --subdirs=$$dir -cargs:Ada -O$$opt -gnata -gnato; \
	  "$$scratch/bin/$$dir/example_minute_validation" > "$$scratch/result"; \
	  diff -u examples/ada/expected/example_minute_validation.txt "$$scratch/result"; \
	done

.PHONY: test-validation-minute-sqlite
test-validation-minute-sqlite:
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_storage_cli.gpr
	$(PYTHON) -B validation/tests/minute_validation_sqlite.py

.PHONY: benchmark-validation-minute mutate-validation-minute
benchmark-validation-minute:
	$(GPRBUILD) -p -j$(JOBS) -P validation/tests/validation_minute_tests.gpr --subdirs=v9-O2 -cargs:Ada -O2
	$(PYTHON) -B validation/tests/benchmark_minute_validation.py ./build/bin/v9-O2/test_validation_minute
	$(PYTHON) -B validation/tests/minute_validation_phases.py

mutate-validation-minute:
	$(PYTHON) -B validation/tests/mutate_minute_validation.py

.PHONY: test-minute-walk test-external-minute-walk

test-minute-walk:
	@set -eu; for opt in 0 2; do \
	  dir=$(call minute_build_dir,ci-holdouts,v10); \
	  $(GPRBUILD) -p -j$(JOBS) -P validation/tests/minute_walk_tests.gpr --subdirs=$$dir -cargs:Ada -O$$opt; \
	  $(PYTHON) -B validation/tests/minute_walk_oracle.py ./build/bin/$$dir/test_minute_walk; \
	done

test-external-minute-walk:
	@set -eu; scratch=$$(mktemp -d); trap 'rm -rf "$$scratch"' EXIT; \
	cp validation/tests/external_minute_walk.gpr examples/ada/example_minute_walk.adb "$$scratch/"; \
	for opt in 0 2; do \
	  dir=$(call minute_build_dir,ci-holdouts,v10); \
	  GPR_PROJECT_PATH="$(CURDIR)/gpr" $(GPRBUILD) -p -j$(JOBS) -P "$$scratch/external_minute_walk.gpr" --subdirs=$$dir -cargs:Ada -O$$opt -gnata -gnato; \
	  "$$scratch/bin/$$dir/example_minute_walk" > "$$scratch/result"; \
	  diff -u examples/ada/expected/example_minute_walk.txt "$$scratch/result"; \
	done

.PHONY: test-minute-walk-sqlite mutate-minute-walk benchmark-minute-walk

test-minute-walk-sqlite:
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_storage_cli.gpr
	$(PYTHON) -B validation/tests/minute_walk_sqlite.py

mutate-minute-walk:
	$(PYTHON) -B validation/tests/mutate_minute_walk.py

benchmark-minute-walk:
	$(PYTHON) -B validation/tests/benchmark_minute_walk.py

.PHONY: test-validation-minute-continuous test-external-validation-minute-continuous

test-validation-minute-continuous:
	@set -eu; for opt in 0 2; do \
	  dir=$(call minute_build_dir,ci-holdouts,v11); \
	  $(GPRBUILD) -p -j$(JOBS) -P validation/tests/minute_continuous_tests.gpr --subdirs=$$dir -cargs:Ada -O$$opt; \
	  $(PYTHON) -B validation/tests/minute_continuous_oracle.py ./build/bin/$$dir/test_minute_continuous; \
	done

test-external-validation-minute-continuous:
	@set -eu; scratch=$$(mktemp -d); trap 'rm -rf "$$scratch"' EXIT; \
	cp validation/tests/external_minute_continuous.gpr examples/ada/example_minute_continuous.adb "$$scratch/"; \
	for opt in 0 2; do \
	  dir=$(call minute_build_dir,ci-holdouts,v11); \
	  GPR_PROJECT_PATH="$(CURDIR)/gpr" $(GPRBUILD) -p -j$(JOBS) -P "$$scratch/external_minute_continuous.gpr" --subdirs=$$dir -cargs:Ada -O$$opt -gnata -gnato; \
	  "$$scratch/bin/$$dir/example_minute_continuous" > "$$scratch/result"; \
	  diff -u examples/ada/expected/example_minute_continuous.txt "$$scratch/result"; \
	done

.PHONY: test-validation-minute-continuous-sqlite

test-validation-minute-continuous-sqlite:
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_storage_cli.gpr
	$(PYTHON) -B validation/tests/minute_continuous_sqlite.py

.PHONY: demo-validation-minute-continuous
demo-validation-minute-continuous: test-external-validation-minute-continuous
	@cat examples/ada/expected/example_minute_continuous.txt

.PHONY: mutate-validation-minute-continuous
mutate-validation-minute-continuous:
	$(PYTHON) -B validation/tests/mutate_minute_continuous.py

.PHONY: benchmark-validation-minute-continuous
benchmark-validation-minute-continuous:
	$(PYTHON) -B validation/tests/benchmark_minute_continuous.py

# The Python controls use synthetic inputs and private temporary files.
# Only overlap them with the simulation. Complete both before the external
# consumer can reuse the build directories. Keep local runs serial by default.
MINUTE_VALIDATION_SUITES := test-validation-minute-continuous-sensitivity \
                            test-validation-minute-benchmarks \
                            test-validation-minute-statistics \
                            test-validation-minute-regimes
.PHONY: $(addsuffix -simulation,$(MINUTE_VALIDATION_SUITES)) $(addsuffix -controls,$(MINUTE_VALIDATION_SUITES))

ifeq ($(PARALLEL_MINUTE_CONTROLS),1)
$(MINUTE_VALIDATION_SUITES):
	$(MAKE) --no-print-directory --output-sync=target --keep-going -j2 $@-simulation $@-controls
else
$(MINUTE_VALIDATION_SUITES): %: %-simulation %-controls
endif

.PHONY: test-validation-minute-continuous-sensitivity test-external-validation-minute-continuous-sensitivity

test-validation-minute-continuous-sensitivity-simulation:
	@set -eu; for opt in 0 2; do \
	  dir=v12-O$$opt; \
	  $(GPRBUILD) -p -j$(JOBS) -P validation/tests/minute_continuous_sensitivity_tests.gpr --subdirs=$$dir -cargs:Ada -O$$opt; \
	  ./build/bin/$$dir/test_minute_continuous_sensitivity > build/v12-$$opt.out; \
	  diff -u validation/tests/minute_continuous_sensitivity_golden.txt build/v12-$$opt.out; \
	  $(PYTHON) -B validation/tests/minute_continuous_sensitivity_identity.py build/v12-$$opt.out; \
	  $(PYTHON) -B validation/tests/minute_continuous_sensitivity_oracle.py ./build/bin/$$dir/test_minute_continuous_sensitivity; \
	done

test-validation-minute-continuous-sensitivity-controls:
	$(PYTHON) -B validation/tests/test_minute_continuous_sensitivity_detection.py

test-external-validation-minute-continuous-sensitivity:
	@set -eu; scratch=$$(mktemp -d); trap 'rm -rf "$$scratch"' EXIT; \
	cp validation/tests/external_minute_continuous_sensitivity.gpr examples/ada/example_minute_continuous_sensitivity.adb "$$scratch/"; \
	for opt in 0 2; do \
	  GPR_PROJECT_PATH="$(CURDIR)/gpr" $(GPRBUILD) -p -j$(JOBS) -P "$$scratch/external_minute_continuous_sensitivity.gpr" --subdirs=v12-O$$opt -cargs:Ada -O$$opt -gnata -gnato; \
	  "$$scratch/bin/v12-O$$opt/example_minute_continuous_sensitivity" > "$$scratch/result"; \
	  diff -u examples/ada/expected/example_minute_continuous_sensitivity.txt "$$scratch/result"; \
	done

.PHONY: test-validation-minute-continuous-sensitivity-sqlite
test-validation-minute-continuous-sensitivity-sqlite:
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_storage_cli.gpr
	$(PYTHON) -B validation/tests/minute_continuous_sensitivity_sqlite.py

.PHONY: demo-validation-minute-continuous-sensitivity
demo-validation-minute-continuous-sensitivity: test-external-validation-minute-continuous-sensitivity
	@cat examples/ada/expected/example_minute_continuous_sensitivity.txt

.PHONY: mutate-validation-minute-continuous-sensitivity
mutate-validation-minute-continuous-sensitivity:
	$(PYTHON) -B validation/tests/mutate_minute_continuous_sensitivity.py

.PHONY: benchmark-validation-minute-continuous-sensitivity
benchmark-validation-minute-continuous-sensitivity:
	$(PYTHON) -B validation/tests/benchmark_minute_continuous_sensitivity.py

.PHONY: test-validation-minute-benchmarks test-external-validation-minute-benchmarks

test-validation-minute-benchmarks-simulation:
	@set -eu; for opt in 0 2; do \
	  dir=v13-O$$opt; \
	  $(GPRBUILD) -p -j$(JOBS) -P validation/tests/minute_continuous_benchmarks_tests.gpr --subdirs=$$dir -cargs:Ada -O$$opt; \
	  ./build/bin/$$dir/test_minute_continuous_benchmarks > build/v13-$$opt.out; \
	  diff -u validation/tests/minute_continuous_benchmarks_golden.txt build/v13-$$opt.out; \
	  $(PYTHON) -B validation/tests/minute_continuous_benchmarks_identity.py build/v13-$$opt.out; \
	  $(PYTHON) -B validation/tests/minute_continuous_benchmarks_oracle.py ./build/bin/$$dir/test_minute_continuous_benchmarks; \
	done

test-validation-minute-benchmarks-controls:
	$(PYTHON) -B validation/tests/test_minute_continuous_benchmarks_detection.py

test-external-validation-minute-benchmarks:
	@set -eu; scratch=$$(mktemp -d); trap 'rm -rf "$$scratch"' EXIT; \
	cp validation/tests/external_minute_continuous_benchmarks.gpr examples/ada/example_minute_continuous_benchmarks.adb "$$scratch/"; \
	for opt in 0 2; do \
	  GPR_PROJECT_PATH="$(CURDIR)/gpr" $(GPRBUILD) -p -j$(JOBS) -P "$$scratch/external_minute_continuous_benchmarks.gpr" --subdirs=v13-O$$opt -cargs:Ada -O$$opt -gnata -gnato; \
	  "$$scratch/bin/v13-O$$opt/example_minute_continuous_benchmarks" > "$$scratch/result"; \
	  diff -u examples/ada/expected/example_minute_continuous_benchmarks.txt "$$scratch/result"; \
	done

.PHONY: test-validation-minute-benchmarks-sqlite
test-validation-minute-benchmarks-sqlite:
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_storage_cli.gpr
	$(PYTHON) -B validation/tests/minute_continuous_benchmarks_sqlite.py

.PHONY: demo-validation-minute-benchmarks
demo-validation-minute-benchmarks: test-external-validation-minute-benchmarks
	@cat examples/ada/expected/example_minute_continuous_benchmarks.txt

.PHONY: mutate-validation-minute-benchmarks
mutate-validation-minute-benchmarks:
	$(PYTHON) -B validation/tests/mutate_minute_continuous_benchmarks.py

.PHONY: benchmark-validation-minute-benchmarks
benchmark-validation-minute-benchmarks:
	$(PYTHON) -B validation/tests/benchmark_minute_continuous_benchmarks.py

.PHONY: test-validation-minute-statistics test-external-validation-minute-statistics

test-validation-minute-statistics-simulation:
	@set -eu; for opt in 0 2; do \
	  dir=v14-O$$opt; \
	  $(GPRBUILD) -p -j$(JOBS) -P validation/tests/minute_statistics_tests.gpr --subdirs=$$dir -cargs:Ada -O$$opt; \
	  ./build/bin/$$dir/test_minute_statistics > build/v14-$$opt.out; \
	  diff -u validation/tests/minute_statistics_golden.txt build/v14-$$opt.out; \
	  $(PYTHON) -B validation/tests/minute_statistics_identity.py build/v14-$$opt.out; \
	  $(PYTHON) -B validation/tests/minute_statistics_oracle.py ./build/bin/$$dir/test_minute_statistics; \
	done

test-validation-minute-statistics-controls:
	$(PYTHON) -B validation/tests/test_minute_statistics_detection.py

test-external-validation-minute-statistics:
	@set -eu; scratch=$$(mktemp -d); trap 'rm -rf "$$scratch"' EXIT; \
	cp validation/tests/external_minute_statistics.gpr examples/ada/example_minute_statistics.adb "$$scratch/"; \
	for opt in 0 2; do \
	  GPR_PROJECT_PATH="$(CURDIR)/gpr" $(GPRBUILD) -p -j$(JOBS) -P "$$scratch/external_minute_statistics.gpr" --subdirs=v14-O$$opt -cargs:Ada -O$$opt -gnata -gnato; \
	  "$$scratch/bin/v14-O$$opt/example_minute_statistics" > "$$scratch/result"; \
	  diff -u examples/ada/expected/example_minute_statistics.txt "$$scratch/result"; \
	done

.PHONY: test-validation-minute-statistics-sqlite
test-validation-minute-statistics-sqlite:
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_storage_cli.gpr
	$(PYTHON) -B validation/tests/minute_statistics_sqlite.py

.PHONY: demo-validation-minute-statistics
demo-validation-minute-statistics: test-external-validation-minute-statistics
	@cat examples/ada/expected/example_minute_statistics.txt

.PHONY: mutate-validation-minute-statistics
mutate-validation-minute-statistics:
	$(PYTHON) -B validation/tests/mutate_minute_statistics.py

.PHONY: benchmark-validation-minute-statistics
benchmark-validation-minute-statistics:
	$(PYTHON) -B validation/tests/benchmark_minute_statistics.py

.PHONY: test-validation-minute-regimes test-external-validation-minute-regimes

test-validation-minute-regimes-simulation:
	@set -eu; for opt in 0 2; do \
	  dir=v16-O$$opt; \
	  $(GPRBUILD) -p -j$(JOBS) -P validation/tests/minute_regimes_tests.gpr --subdirs=$$dir -cargs:Ada -O$$opt; \
	  $(PYTHON) -B validation/tests/minute_regimes_oracle.py ./build/bin/$$dir/test_minute_regimes; \
	done

test-validation-minute-regimes-controls:
	$(PYTHON) -B validation/tests/test_minute_regimes_oracle.py

test-external-validation-minute-regimes:
	@set -eu; scratch=$$(mktemp -d); trap 'rm -rf "$$scratch"' EXIT; \
	cp validation/tests/external_minute_regimes.gpr examples/ada/example_minute_regimes.adb "$$scratch/"; \
	for opt in 0 2; do \
	  GPR_PROJECT_PATH="$(CURDIR)/gpr" $(GPRBUILD) -p -j$(JOBS) -P "$$scratch/external_minute_regimes.gpr" --subdirs=v16-O$$opt -cargs:Ada -O$$opt -gnata -gnato; \
	  "$$scratch/bin/v16-O$$opt/example_minute_regimes" > "$$scratch/result"; \
	  diff -u examples/ada/expected/example_minute_regimes.txt "$$scratch/result"; \
	done

.PHONY: test-validation-minute-regimes-sqlite
test-validation-minute-regimes-sqlite:
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_storage_cli.gpr
	$(PYTHON) -B validation/tests/minute_regimes_sqlite.py

.PHONY: demo-validation-minute-regimes
demo-validation-minute-regimes: test-external-validation-minute-regimes
	@cat examples/ada/expected/example_minute_regimes.txt

.PHONY: mutate-validation-minute-regimes
mutate-validation-minute-regimes:
	$(PYTHON) -B validation/tests/mutate_minute_regimes.py

.PHONY: benchmark-validation-minute-regimes
benchmark-validation-minute-regimes:
	$(PYTHON) -B validation/tests/benchmark_minute_regimes.py

.PHONY: test-validation-minute-stability test-external-validation-minute-stability

test-validation-minute-stability:
	@set -eu; for opt in 0 2; do \
	  dir=v15-O$$opt; \
	  $(GPRBUILD) -p -j$(JOBS) -P validation/tests/minute_stability_tests.gpr --subdirs=$$dir -cargs:Ada -O$$opt; \
	  ./build/bin/$$dir/test_minute_stability > build/v15-$$opt.out; \
	  diff -u validation/tests/minute_stability_golden.txt build/v15-$$opt.out; \
	  $(PYTHON) -B validation/tests/minute_stability_oracle.py ./build/bin/$$dir/test_minute_stability; \
	done; \
	$(PYTHON) -B validation/tests/test_minute_stability_detection.py

test-external-validation-minute-stability:
	@set -eu; scratch=$$(mktemp -d); trap 'rm -rf "$$scratch"' EXIT; \
	cp validation/tests/external_minute_stability.gpr examples/ada/example_minute_stability.adb "$$scratch/"; \
	for opt in 0 2; do \
	  GPR_PROJECT_PATH="$(CURDIR)/gpr" $(GPRBUILD) -p -j$(JOBS) -P "$$scratch/external_minute_stability.gpr" --subdirs=v15-O$$opt -cargs:Ada -O$$opt -gnata -gnato; \
	  "$$scratch/bin/v15-O$$opt/example_minute_stability" > "$$scratch/result"; \
	  diff -u examples/ada/expected/example_minute_stability.txt "$$scratch/result"; \
	done

.PHONY: test-validation-minute-stability-sqlite
test-validation-minute-stability-sqlite:
	$(GPRBUILD) -p -j$(JOBS) -P $(GPR_DIR)/market_storage_cli.gpr
	$(PYTHON) -B validation/tests/minute_stability_sqlite.py

.PHONY: demo-validation-minute-stability
demo-validation-minute-stability: test-external-validation-minute-stability
	@cat examples/ada/expected/example_minute_stability.txt

.PHONY: mutate-validation-minute-stability
mutate-validation-minute-stability:
	$(PYTHON) -B validation/tests/mutate_minute_stability.py

.PHONY: benchmark-validation-minute-stability
benchmark-validation-minute-stability:
	$(PYTHON) -B validation/tests/benchmark_minute_stability.py
