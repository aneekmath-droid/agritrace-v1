#!/usr/bin/env bash
# Reproducible toolchain setup (Linux x86_64). Run from repo root.
set -euo pipefail
git submodule update --init --recursive
mkdir -p ~/.svm/0.8.28
curl -sL -o ~/.svm/0.8.28/solc-0.8.28 https://github.com/ethereum/solidity/releases/download/v0.8.28/solc-static-linux
chmod +x ~/.svm/0.8.28/solc-0.8.28
echo "9a0fb7e0db2c0641dbae1c5cc645dc686820c83af516226abb1c0a2f76636f25  $HOME/.svm/0.8.28/solc-0.8.28" | sha256sum -c -
forge --version   # expect 1.9.0 (6056c58)
forge build && forge test
