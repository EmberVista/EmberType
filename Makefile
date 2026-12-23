# EmberType Build System
# Note: Project files retain legacy names for build compatibility

DEPS_DIR := .build/whisper-1.9.6
.PHONY: all clean whisper setup build check healthcheck help dev run

# Default target
all: check build

# Development workflow
dev: build run

# Prerequisites
check:
	@echo "Checking prerequisites..."
	@command -v git >/dev/null 2>&1 || { echo "git is not installed"; exit 1; }
	@command -v xcodebuild >/dev/null 2>&1 || { echo "xcodebuild is not installed (need Xcode)"; exit 1; }
	@command -v swift >/dev/null 2>&1 || { echo "swift is not installed"; exit 1; }
	@command -v cmake >/dev/null 2>&1 || { echo "Install CMake first"; exit 1; }
	@echo "Prerequisites OK"

healthcheck: check

# Build process
whisper:
	@./scripts/build-whisper.sh

setup: whisper
	@echo "Whisper framework is ready at $(DEPS_DIR)/whisper.xcframework"

build: setup
	xcodebuild -project VoiceInk.xcodeproj -scheme EmberType -configuration Debug CODE_SIGN_IDENTITY="" build

# Run application
run:
	@echo "Looking for EmberType.app..."
	@APP_PATH=$$(find "$$HOME/Library/Developer/Xcode/DerivedData" -name "EmberType.app" -type d | head -1) && \
	if [ -n "$$APP_PATH" ]; then \
		echo "Found app at: $$APP_PATH"; \
		open "$$APP_PATH"; \
	else \
		echo "EmberType.app not found. Please run 'make build' first."; \
		exit 1; \
	fi

# Cleanup
clean:
	@echo "Cleaning build artifacts..."
	@rm -rf $(DEPS_DIR)
	@echo "Clean complete"

# Help
help:
	@echo "EmberType Build System"
	@echo ""
	@echo "Available targets:"
	@echo "  check/healthcheck  Check if required CLI tools are installed"
	@echo "  whisper            Clone and build whisper.cpp XCFramework"
	@echo "  setup              Prepare whisper framework for linking"
	@echo "  build              Build the Xcode project"
	@echo "  run                Launch the built EmberType app"
	@echo "  dev                Build and run (development workflow)"
	@echo "  all                Run full build process (default)"
	@echo "  clean              Remove build artifacts"
	@echo "  help               Show this help message"
