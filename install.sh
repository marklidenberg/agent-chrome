#!/bin/zsh
# - Built, installed to ~/.local/bin

set -e
cd "${0:A:h}"
swift build -c release
mkdir -p ~/.local/bin
cp .build/release/agent-chrome ~/.local/bin/agent-chrome
