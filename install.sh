#!/bin/bash
set -e

SCOPE="user"
PROJECT_DIR="."

while [[ "$#" -gt 0 ]]; do
    case $1 in
        -s|--scope) SCOPE="$2"; shift ;;
        -p|--project-dir) PROJECT_DIR="$2"; shift ;;
        *) echo "Unknown parameter passed: $1"; exit 1 ;;
    esac
    shift
done

echo "=== Figma Local File Analyzer Skill Installer ==="

# 1. Install prerequisites (Node.js & jq)
if ! command -v node &> /dev/null; then
    echo "Node.js not found. Installing..."
    if [[ "$OSTYPE" == "darwin"* ]]; then
        brew install node
    else
        curl -fsSL https://deb.nodesource.com/setup_lts.x | sudo -E bash -
        sudo apt-get install -y nodejs
    fi
else
    echo "Node.js is already installed: $(node --version)"
fi

if ! command -v jq &> /dev/null; then
    echo "jq not found. Installing..."
    if [[ "$OSTYPE" == "darwin"* ]]; then
        brew install jq
    else
        sudo apt-get update && sudo apt-get install -y jq
    fi
else
    echo "jq is already installed: $(jq --version)"
fi

# 2. Install fig2json globally
echo "Installing fig2json globally via npm..."
if sudo npm install -g fig2json; then
    echo "fig2json installed successfully!"
else
    echo "WARNING: npm global install failed. We will fallback to using 'npx fig2json' dynamically."
fi

# 3. Determine destination directory
if [ "$SCOPE" = "user" ]; then
    DEST_DIR="$HOME/.agents/skills/figma-local-analyzer"
else
    DEST_DIR="$PROJECT_DIR/.agents/skills/figma-local-analyzer"
fi

# Ensure destination parent directory exists
mkdir -p "$(dirname "$DEST_DIR")"

# Detect if local files exist, otherwise clone
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" &> /dev/null && pwd)"
if [ -d "$SCRIPT_DIR/figma-local-analyzer" ]; then
    echo "Copying skill to destination: $DEST_DIR"
    cp -r "$SCRIPT_DIR/figma-local-analyzer" "$DEST_DIR"
else
    echo "Cloning figma-local-analyzer repository..."
    TEMP_DIR=$(mktemp -d)
    git clone https://github.com/whiterabb17/figma-local-analyzer.git "$TEMP_DIR"
    echo "Copying skill to destination: $DEST_DIR"
    cp -r "$TEMP_DIR/figma-local-analyzer" "$DEST_DIR"
    rm -rf "$TEMP_DIR"
fi

echo "Successfully installed figma-local-analyzer skill to $DEST_DIR!"
