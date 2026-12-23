#!/bin/sh
# Xcode Cloud runs this right after it clones the repo. Apps.xcodeproj isn't stored in Git (it's
# generated from project.yml by XcodeGen), so make it here, before Xcode Cloud opens the project.
# Copyright (c) 2026 Logan Travis Scott. All rights reserved.
set -e
cd "$CI_PRIMARY_REPOSITORY_PATH"
brew install xcodegen
xcodegen generate
