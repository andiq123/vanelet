SHELL := /bin/bash
export MACOSX_DEPLOYMENT_TARGET := 14.4
NAME := Vanelet
APP := build/$(NAME).app
CONTENTS := $(APP)/Contents
BIN := $(CONTENTS)/MacOS
DAEMON := local.vanelet.controller
IDENTITY ?= $(shell security find-identity -v -p codesigning | awk '/"Apple Development:/ {id=$$2} END {print id}')
SIGN = codesign --force --options runtime --timestamp=none --sign "$(IDENTITY)"
CFLAGS := -std=c11 -O2 -Wall -Wextra -Werror -fblocks
LIBS := -framework IOKit -framework CoreFoundation
RUST := rustc --edition 2021 -C link-arg=build/control.o -l framework=IOKit -l framework=CoreFoundation
RELEASE := -C opt-level=3 -C lto=thin -C strip=symbols -C debuginfo=0
SWIFT := $(wildcard Sources/App/*.swift)
CONTROLLER := Sources/Controller
.PHONY: all app release test verify clean probe
all: release
app: $(BIN)/$(NAME)
build:
	mkdir -p $@
build/vanelet: Sources/Hardware/vanelet.c Makefile | build
	$(CC) $(CFLAGS) $< $(LIBS) -o $@
probe: build/vanelet
	./build/vanelet
build/control.o: Sources/Hardware/vanelet.c Makefile | build
	$(CC) $(CFLAGS) -DBRIDGE -DCONTROLLER -c $< -o $@
build/read.o: Sources/Hardware/vanelet.c Makefile | build
	$(CC) $(CFLAGS) -DBRIDGE -c $< -o $@
build/telemetry.o: Sources/Hardware/telemetry.rs Sources/Hardware/curve.rs Sources/Hardware/temperature_keys.rs Sources/Hardware/telemetry.h Makefile | build
	rustc --edition 2021 --crate-type lib --emit=obj -C opt-level=3 -C panic=abort -C codegen-units=1 $< -o $@
build/ui.o: Sources/App/ui.c Sources/App/bridge.h Sources/Hardware/telemetry.h Makefile | build
	$(CC) $(CFLAGS) -c $< -o $@
build/service.o: $(CONTROLLER)/service.c Makefile | build
	$(CC) $(CFLAGS) -c $< -o $@
build/worker: $(CONTROLLER)/controller.rs $(CONTROLLER)/hardware.rs Sources/Hardware/temperature_keys.rs build/control.o
	@test -n "$(IDENTITY)" || (echo "Set IDENTITY to an Apple signing certificate"; exit 1)
	$(RUST) --cfg worker $(RELEASE) $< -o $@
	$(SIGN) --identifier $(DAEMON).worker $@
$(BIN)/controller: $(CONTROLLER)/supervisor.rs build/worker build/service.o
	mkdir -p $(BIN)
	VANELET_WORKER="$(abspath build/worker)" $(RUST) $(RELEASE) -C link-arg=build/service.o $< -o $@
	$(SIGN) --identifier $(DAEMON) $@
$(CONTENTS)/Resources/Vanelet.icns: Tools/Icon.swift Makefile
	mkdir -p $(CONTENTS)/Resources build/Vanelet.iconset
	swift Tools/Icon.swift build/Vanelet.iconset
	iconutil -c icns build/Vanelet.iconset -o $@
$(BIN)/$(NAME): $(SWIFT) build/ui.o build/read.o build/telemetry.o $(BIN)/controller Resources/Info.plist Resources/$(DAEMON).plist $(CONTENTS)/Resources/Vanelet.icns
	mkdir -p $(CONTENTS)/Library/LaunchDaemons
	cp Resources/$(DAEMON).plist $(CONTENTS)/Library/LaunchDaemons/
	cp Resources/Info.plist $(CONTENTS)
	swiftc -O -whole-module-optimization -parse-as-library -import-objc-header Sources/App/bridge.h $(SWIFT) build/ui.o build/read.o build/telemetry.o $(LIBS) -o $@
	strip -x $@
	$(SIGN) $(APP)
verify: app
	plutil -lint $(CONTENTS)/Info.plist $(CONTENTS)/Library/LaunchDaemons/$(DAEMON).plist
	codesign --verify --deep --strict $(APP)
	codesign --verify --strict build/worker
release: dmg
	mkdir -p dist
	ditto -c -k --keepParent --norsrc $(APP) dist/Vanelet-$$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist).zip
test: build/control.o
	$(RUST) --cfg worker --test $(CONTROLLER)/controller.rs -o build/controller-tests
	./build/controller-tests
clean:
	rm -rf build
.PHONY: curve-test install
test: curve-test
curve-test: build/telemetry.o
	swiftc -O -import-objc-header Sources/Hardware/telemetry.h Sources/App/SmartCurve.swift Tests/SmartCurveTests.swift build/telemetry.o -o build/curve-tests
	./build/curve-tests
install: release
	Tools/install-local.sh
	open /Applications/Vanelet.app

.PHONY: dmg publish bump
dmg: verify
	Tools/dmg.sh
publish:
	Tools/publish.sh
bump:
	Tools/bump.sh "$(or $(PART),patch)"

.PHONY: session-test
test: session-test
session-test: build/telemetry.o
	swiftc -import-objc-header Sources/Hardware/telemetry.h Sources/App/{Fans,SmartCurve,Sensors}.swift Tests/SmartSessionTests.swift build/telemetry.o -o build/session-tests
	./build/session-tests
