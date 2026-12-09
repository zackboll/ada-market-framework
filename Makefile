GPRBUILD ?= gprbuild
JOBS ?= 0

.PHONY: all build test check demo clean
all: build

build:
	$(GPRBUILD) -p -j$(JOBS) -P market_cli.gpr

test: build
	$(GPRBUILD) -p -j$(JOBS) -P tests/market_tests.gpr
	./build/bin/test_market
	sh tests/test_cli.sh

check: test
	git diff --check

demo: build
	./build/bin/market inspect tests/fixtures/synthetic_bars.csv

clean:
	rm -rf build
