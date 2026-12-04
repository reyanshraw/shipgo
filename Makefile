.PHONY: lint test fmt install clean

lint:
	bash scripts/lint.sh

test:
	bash scripts/test.sh

fmt:
	shfmt -w -i 2 shipgo.sh scripts/*.sh tests/*.sh

install:
	bash scripts/install.sh

clean:
	rm -rf dist/ release/
