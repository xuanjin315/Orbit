.PHONY: all build run test
all: build
build:
	./Scripts/build.sh
run: build
	open dist/Orbit.app
test:
	swift test
