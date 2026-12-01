NVIM ?= nvim
STYLUA ?= stylua

.PHONY: test fmt lint

test:
	$(NVIM) -l tests/minit.lua

fmt:
	$(STYLUA) lua ftplugin tests

lint:
	$(STYLUA) --check lua ftplugin tests
