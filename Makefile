PREFIX ?= $(HOME)/.local
BATS := node_modules/.bin/bats
UV ?= uv
export UV_CACHE_DIR := .uv-cache

# BATS files or directories to run: make test TESTS="test/bin/pull_all.bats"
TESTS ?= test/

# Parallel BATS jobs: default to the machine's core count (GNU parallel/rush required).
BATS_JOBS ?= $(shell nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 4)

.PHONY: install uninstall lint line-limit test hooks sync py-format py-lint py-type-check py-test prompts-build prompts-check

# --no-parallelize-within-files: per-test GNU-parallel dispatch costs more than
# it buys for this suite (measured ~16s vs ~10s wall) — file-level fan-out only.
# macOS: /usr/bin/git is a launcher that adds ~5 ms to every git call, so link
# the real binary first on PATH for the run. Without xcrun, PATH is untouched.
test: $(BATS)
	@shim=$$(mktemp -d) && trap 'rm -rf "$$shim"' EXIT && \
	real=$$(xcrun -f git 2>/dev/null) && ln -s "$$real" "$$shim/git" && PATH="$$shim:$$PATH"; \
	if command -v parallel >/dev/null 2>&1 || command -v rush >/dev/null 2>&1; then \
		$(BATS) --jobs $(BATS_JOBS) --no-parallelize-within-files --recursive $(TESTS); \
	else \
		$(BATS) --recursive $(TESTS); \
	fi

$(BATS):
	npm ci

lint:
	shellcheck -x lib/*.sh
	@for f in bin/*; do \
		if head -1 "$$f" | grep -q '^#!.*bash'; then \
			shellcheck -x "$$f"; \
		fi; \
	done

# Fail if any hand-written source file exceeds the per-file line cap (default
# 800; override with GIT_WAX_LINE_LIMIT). Keeps modules small enough to read.
line-limit:
	@bash scripts/check-line-limit.sh

hooks:
	@command -v lefthook >/dev/null 2>&1 || { echo "lefthook not installed (run 'mise install' or 'brew install lefthook')"; exit 1; }
	@lefthook install
	@echo "Installed git hooks via lefthook"

install: hooks
	@mkdir -p $(PREFIX)/bin $(PREFIX)/lib
	@ln -sf $(CURDIR)/bin/git-wax $(PREFIX)/bin/git-wax
	@for f in $(CURDIR)/lib/*.sh; do ln -sf "$$f" $(PREFIX)/lib/$$(basename "$$f"); done
	@echo "Installed git-wax to $(PREFIX)"
	@resolved=$$(command -v git-wax 2>/dev/null); \
	npmdupe=""; \
	if command -v npm >/dev/null 2>&1 && [ -d "$$(npm root -g 2>/dev/null)/@waxmard/git-wax" ]; then \
		npmdupe=1; \
	fi; \
	if [ -n "$$resolved" ] && [ "$$resolved" != "$(PREFIX)/bin/git-wax" ]; then \
		echo ""; \
		echo "WARNING: another git-wax shadows this install on your PATH:"; \
		echo "  PATH resolves:  $$resolved"; \
		echo "  just installed: $(PREFIX)/bin/git-wax"; \
		echo "  Remove the other (e.g. npm rm -g @waxmard/git-wax) or put $(PREFIX)/bin first on PATH."; \
		echo "  Then open a new shell, or refresh the command cache in this one:"; \
		echo "    bash:  hash -r"; \
		echo "    zsh:   rehash"; \
	elif [ -n "$$npmdupe" ]; then \
		echo ""; \
		echo "WARNING: a @waxmard/git-wax npm global is also installed (npm root -g)."; \
		echo "  This symlink wins on PATH here, but the npm copy may shadow git-wax in other shells."; \
		echo "  Remove it with: npm rm -g @waxmard/git-wax"; \
	else \
		echo "  If your shell still runs an old git-wax, open a new shell or refresh its command cache:"; \
		echo "    bash:  hash -r"; \
		echo "    zsh:   rehash"; \
	fi

uninstall:
	@rm -f $(PREFIX)/bin/git-wax
	@rm -f $(PREFIX)/lib/*.sh
	@echo "Uninstalled git-wax from $(PREFIX)"

# Python targets
sync:
	$(UV) sync

py-format:
	$(UV) run ruff check python/ test/python --fix --select F401,I
	$(UV) run ruff format python/ test/python

py-lint:
	$(UV) run ruff check python/ test/python

py-type-check:
	$(UV) run mypy python/git_wax test/python

py-test:
	$(UV) run pytest

# LLM prompts (generated from prompts/src/ — stdlib python3, no deps)
prompts-build:
	python3 scripts/build_prompts.py --write

prompts-check:
	python3 scripts/build_prompts.py --check
