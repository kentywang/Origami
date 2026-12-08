# Origami build entry points. Needs Xcode plus:
#
#   brew install xcodegen
#
#   make project   generate Origami.xcodeproj from project.yml
#   make build     build the app            (CONFIGURATION=Debug|Release)
#   make test      run the unit tests
#   make clean     remove build output and the generated project
#
# Everything works without an Apple account: the default is ad-hoc signing.

PROJECT       := Origami.xcodeproj
SCHEME        := Origami
CONFIGURATION ?= Debug
DERIVED_DATA  := build/DerivedData

XCODEBUILD := xcodebuild \
	-project $(PROJECT) \
	-scheme $(SCHEME) \
	-derivedDataPath $(DERIVED_DATA)

.PHONY: project build test clean

project:
	xcodegen generate

build: project
	$(XCODEBUILD) -configuration $(CONFIGURATION) -destination 'generic/platform=macOS' build

test: project
	$(XCODEBUILD) -configuration Debug -destination 'platform=macOS' test

clean:
	rm -rf build $(PROJECT)
