# Figma Local File Analyzer Skill

This repository provides an offline, cross-platform agent skill for inspecting, analyzing, and extracting data from Figma design files entirely from the local filesystem. It requires no API keys, working offline by converting `.fig` binaries to JSON and querying them with scripts.

---

## Repository / Skill Structure

The repository is organized according to the standard agent skill format:

```
├── README.md             # Project documentation (this file)
└── figma-local-analyzer/ # Skill directory
    ├── SKILL.md          # Main agent instruction file with YAML frontmatter
    └── scripts/          # Cross-platform utility scripts (identical features)
        ├── extract-tokens.ps1 # Extract design tokens (PowerShell / Windows)
        ├── extract-tokens.sh  # Extract design tokens (Bash / macOS & Linux)
        ├── fig-walker.ps1     # Deep analysis, summaries, & health checks (PowerShell / Windows)
        └── fig-walker.sh      # Deep analysis, summaries, & health checks (Bash / macOS & Linux)
```

---

## Key Features

1. **Local Conversion**: Convert proprietary `.fig` binary files to standard JSON offline via `fig2json`.
2. **Quick Summarization**: Print node totals, type counts, and canvas/page lists.
3. **Component Inventory**: Export complete inventory lists of all components, variants, and descriptions.
4. **Design Token Extraction**: Extract color styles, variables, and typography styles into CSS custom properties or W3C Design Token JSON formats.
5. **Node Deep Dive**: View child layouts, auto-layout variables, dimensions, paddings, and background fills.
6. **Design System Health Checks**: Scan for unstyled text, hard-coded colors, hidden frames, and missing component descriptions.
7. **TypeScript Props Generator**: Generate TypeScript prop interfaces directly from Figma component property definitions.

---

## One-Click Installation

You can install this skill and its dependencies (Node.js, `jq`, and `fig2json`) via a single command. Choose the correct command for your operating system and scope:

### Windows (PowerShell)
* **User/Global Scope** (Installs to `~/.agents/skills/`):
  ```powershell
  irm https://raw.githubusercontent.com/whiterabb17/figma-local-analyzer/main/install.ps1 | iex
  ```
* **Project Scope** (Installs to `./.agents/skills/` of your current directory):
  ```powershell
  & { irm https://raw.githubusercontent.com/whiterabb17/figma-local-analyzer/main/install.ps1 | iex } -Scope project
  ```

### macOS / Linux (Bash)
* **User/Global Scope** (Installs to `~/.agents/skills/`):
  ```bash
  curl -fsSL https://raw.githubusercontent.com/whiterabb17/figma-local-analyzer/main/install.sh | bash
  ```
* **Project Scope** (Installs to `./.agents/skills/` of your current directory):
  ```bash
  curl -fsSL https://raw.githubusercontent.com/whiterabb17/figma-local-analyzer/main/install.sh | bash -s -- --scope project
  ```

---

## Manual Prerequisites & Installation

If you prefer to install dependencies manually:

### 1. Node.js
Required to run the `fig2json` converter via `npx`.
* **Windows**: `winget install OpenJS.NodeJS.LTS`
* **macOS**: `brew install node`
* **Linux**: `sudo apt install nodejs` (or package manager equivalent)

### 2. jq (JSON Processor)
Required by the Bash and PowerShell scripts to query JSON files quickly.
* **Windows**: `winget install jqlang.jq` (or `choco install jq` / `scoop install jq`)
* **macOS**: `brew install jq`
* **Linux**: `sudo apt-get install jq`

---

## Offline Conversion Pipeline (.fig to .json)

Before analyzing a design, you must convert the `.fig` file to a queryable `.json` format:

### Windows (PowerShell)
```powershell
npx --yes fig2json "path/to/design.fig" "path/to/design.json"
```

### macOS / Linux (Bash)
```bash
npx --yes fig2json path/to/design.fig path/to/design.json
```

> [!NOTE]
> `fig2json` only supports standard Figma Design files. FigJam (`.figjam`) and Figma Slides files are not supported.

---

## Usage Guide (Analysis Workflows)

### Workflow A: Quick File Summary
Analyzes document pages, canvas layers, and node count distributions.
* **Windows**:
  ```powershell
  .\scripts\fig-walker.ps1 -JsonPath "path/to/design.json" -Mode summary
  ```
* **macOS/Linux**:
  ```bash
  ./scripts/fig-walker.sh -f path/to/design.json -m summary
  ```

### Workflow B: Full Component Inventory
Lists all component names, variants, pages, and description status.
* **Windows**:
  ```powershell
  .\scripts\fig-walker.ps1 -JsonPath "path/to/design.json" -Mode components
  ```
* **macOS/Linux**:
  ```bash
  ./scripts/fig-walker.sh -f path/to/design.json -m components
  ```

### Workflow C: Design Token Extraction
Extracts color, text, and shadow styles into design tokens.
* **CSS Custom Properties**:
  ```bash
  ./scripts/extract-tokens.sh -f path/to/design.json -o tokens.css -t css
  ```
* **W3C JSON Format**:
  ```bash
  ./scripts/extract-tokens.sh -f path/to/design.json -o tokens.json -t w3c
  ```

### Workflow D: Node Deep Dive
Extracts layout specifications, auto-layout variables, and colors for a specific node.
* **Windows**:
  ```powershell
  .\scripts\fig-walker.ps1 -JsonPath "path/to/design.json" -Mode node -NodeName "Button/Primary"
  ```
* **macOS/Linux**:
  ```bash
  ./scripts/fig-walker.sh -f path/to/design.json -m node -n "Button/Primary"
  ```

### Workflow E: Design System Health Check
Identifies unstyled components, hard-coded colors, and hidden layouts.
* **Windows**:
  ```powershell
  .\scripts\fig-walker.ps1 -JsonPath "path/to/design.json" -Mode health
  ```
* **macOS/Linux**:
  ```bash
  ./scripts/fig-walker.sh -f path/to/design.json -m health
  ```

### Workflow F: TypeScript Interface Generator
Produces ready-to-use TypeScript prop definitions from a Figma component node.
* **Windows**:
  ```powershell
  .\scripts\fig-walker.ps1 -JsonPath "path/to/design.json" -Mode props -NodeName "Button/Primary"
  ```
* **macOS/Linux**:
  ```bash
  ./scripts/fig-walker.sh -f path/to/design.json -m props -n "Button/Primary"
  ```
