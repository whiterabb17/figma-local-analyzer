<#
.SYNOPSIS
    Figma JSON Walker - Analyzes a locally exported Figma JSON file.
    Part of the figma-local-analyzer Antigravity skill.

.PARAMETER JsonPath
    Path to the Figma JSON file (output from fig2json or Figma plugin export).

.PARAMETER Mode
    Analysis mode:
      summary    - File overview: pages, frame counts, node type totals
      components - Full component inventory with variants and props
      health     - Design system health check (detached text, hard-coded colors, etc.)
      node       - Deep-dive into a specific node by name (requires -NodeName)
      props      - Extract TypeScript prop interface from a component (requires -NodeName)

.PARAMETER NodeName
    Name (or partial name) of the node to inspect. Used with -Mode node or props.

.EXAMPLE
    .\fig-walker.ps1 -JsonPath "design.json" -Mode summary
    .\fig-walker.ps1 -JsonPath "design.json" -Mode components
    .\fig-walker.ps1 -JsonPath "design.json" -Mode node -NodeName "Button/Primary"
    .\fig-walker.ps1 -JsonPath "design.json" -Mode props -NodeName "Button/Primary"
    .\fig-walker.ps1 -JsonPath "design.json" -Mode health
#>

param(
    [Parameter(Mandatory=$true)]
    [string]$JsonPath,

    [Parameter(Mandatory=$true)]
    [ValidateSet("summary", "components", "health", "node", "props")]
    [string]$Mode,

    [string]$NodeName = ""
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# ── Helpers ──────────────────────────────────────────────────────────────────

function Load-Json {
    param([string]$Path)
    if (-not (Test-Path $Path)) {
        Write-Error "File not found: $Path"
        exit 1
    }
    $size = [math]::Round((Get-Item $Path).Length / 1MB, 2)
    Write-Host "Loading $Path ($size MB)..." -ForegroundColor Cyan
    return Get-Content $Path -Raw | ConvertFrom-Json
}

function Walk-Nodes {
    <# Recursively collects all nodes from the document tree into a flat list #>
    param($node, [ref]$result)
    if ($null -eq $node) { return }
    $result.Value += $node
    if ($node.PSObject.Properties['children'] -and $node.children) {
        foreach ($child in $node.children) {
            Walk-Nodes $child $result
        }
    }
}

function Find-NodeByName {
    param($node, [string]$name)
    if ($node.name -like "*$name*") { return $node }
    if ($node.PSObject.Properties['children'] -and $node.children) {
        foreach ($child in $node.children) {
            $result = Find-NodeByName $child $name
            if ($result) { return $result }
        }
    }
    return $null
}

function Get-AllNodes {
    param($document)
    $all = @()
    Walk-Nodes $document ([ref]$all)
    return $all
}

function Format-Color {
    param($colorObj)
    if ($null -eq $colorObj) { return "N/A" }
    $r = [math]::Round($colorObj.r * 255)
    $g = [math]::Round($colorObj.g * 255)
    $b = [math]::Round($colorObj.b * 255)
    $a = [math]::Round($colorObj.a, 2)
    return "rgba($r, $g, $b, $a)  →  #{0:X2}{1:X2}{2:X2}" -f $r, $g, $b
}

# ── Mode: Summary ─────────────────────────────────────────────────────────────

function Run-Summary {
    param($data)
    Write-Host "`n━━━ FIGMA FILE SUMMARY ━━━" -ForegroundColor Yellow

    # Schema / version info
    if ($data.PSObject.Properties['schemaVersion']) {
        Write-Host "Schema Version : $($data.schemaVersion)"
    }
    if ($data.PSObject.Properties['version']) {
        Write-Host "File Version   : $($data.version)"
    }

    # Pages
    $pages = $data.document.children
    Write-Host "`nPages ($($pages.Count)):"
    foreach ($page in $pages) {
        $frameCount = if ($page.PSObject.Properties['children']) { $page.children.Count } else { 0 }
        Write-Host "  • $($page.name)  [$frameCount top-level frames/sections]"
    }

    # Node type counts
    Write-Host "`nNode type breakdown:"
    $allNodes = Get-AllNodes $data.document
    $typeCounts = $allNodes | Group-Object type | Sort-Object Count -Descending
    foreach ($group in $typeCounts) {
        Write-Host ("  {0,-25} {1}" -f $group.Name, $group.Count)
    }

    # Component / style totals
    $compCount = if ($data.PSObject.Properties['components']) { 
        ($data.components.PSObject.Properties | Measure-Object).Count 
    } else { 0 }

    $setCount = if ($data.PSObject.Properties['componentSets']) {
        ($data.componentSets.PSObject.Properties | Measure-Object).Count
    } else { 0 }

    $styleCount = if ($data.PSObject.Properties['styles']) {
        ($data.styles.PSObject.Properties | Measure-Object).Count
    } else { 0 }

    Write-Host "`nLibrary summary:"
    Write-Host "  Components       : $compCount"
    Write-Host "  Component Sets   : $setCount (variant groups)"
    Write-Host "  Shared Styles    : $styleCount"
    Write-Host "  Total nodes      : $($allNodes.Count)"
}

# ── Mode: Components ──────────────────────────────────────────────────────────

function Run-Components {
    param($data)
    Write-Host "`n━━━ COMPONENT INVENTORY ━━━" -ForegroundColor Yellow

    if (-not $data.PSObject.Properties['components']) {
        Write-Host "No 'components' map found in JSON. This may be a simplified export." -ForegroundColor Red
        return
    }

    $allNodes = Get-AllNodes $data.document
    $compNodes = $allNodes | Where-Object { $_.type -eq "COMPONENT" -or $_.type -eq "COMPONENT_SET" }

    # Build page lookup
    $pageLookup = @{}
    foreach ($page in $data.document.children) {
        $pageNodes = @()
        Walk-Nodes $page ([ref]$pageNodes)
        foreach ($n in $pageNodes) { $pageLookup[$n.id] = $page.name }
    }

    Write-Host "`n{0,-45} {1,-15} {2,-20} {3,-10} {4}" -f "Component Name", "Type", "Page", "Variants", "Has Desc"
    Write-Host ("-" * 110)

    foreach ($node in ($compNodes | Sort-Object name)) {
        $variantCount = 0
        $variantProps = ""
        if ($node.PSObject.Properties['componentPropertyDefinitions']) {
            $props = $node.componentPropertyDefinitions.PSObject.Properties
            $variantCount = ($props | Where-Object { $_.Value.type -eq "VARIANT" } | Measure-Object).Count
            $variantProps = ($props | ForEach-Object { $_.Name }) -join ", "
            if ($variantProps.Length -gt 30) { $variantProps = $variantProps.Substring(0, 27) + "..." }
        }
        $hasDesc = if ($node.PSObject.Properties['description'] -and $node.description) { "Yes" } else { "No" }
        $page = if ($pageLookup.ContainsKey($node.id)) { $pageLookup[$node.id] } else { "?" }
        $name = if ($node.name.Length -gt 44) { $node.name.Substring(0, 41) + "..." } else { $node.name }

        Write-Host ("{0,-45} {1,-15} {2,-20} {3,-10} {4}" -f $name, $node.type, $page, $variantCount, $hasDesc)
    }

    Write-Host "`nTotal: $($compNodes.Count) components/sets"
}

# ── Mode: Health ──────────────────────────────────────────────────────────────

function Run-Health {
    param($data)
    Write-Host "`n━━━ DESIGN SYSTEM HEALTH CHECK ━━━" -ForegroundColor Yellow

    $allNodes = Get-AllNodes $data.document
    $issues = @()

    # 1. Text nodes without a shared style
    $textNodes = $allNodes | Where-Object { $_.type -eq "TEXT" }
    $unstyled = $textNodes | Where-Object {
        -not ($_.PSObject.Properties['styles'] -and $_.styles.PSObject.Properties['text'])
    }
    if ($unstyled.Count -gt 0) {
        $issues += "[$($unstyled.Count) TEXT nodes] have no shared text style (hard-coded typography)"
        $unstyled | Select-Object -First 5 name, characters | ForEach-Object {
            $issues += "    • $($_.name): '$($_.characters.Substring(0, [Math]::Min(40, $_.characters.Length)))'"
        }
    }

    # 2. Fills with hard-coded colors (not using a style)
    $nodesWithFills = $allNodes | Where-Object { $_.PSObject.Properties['fills'] -and $_.fills -and $_.fills.Count -gt 0 }
    $hardCodedColors = $nodesWithFills | Where-Object {
        -not ($_.PSObject.Properties['styles'] -and $_.styles.PSObject.Properties['fill'])
    }
    $issues += "[$($hardCodedColors.Count) nodes] use hard-coded fill colors (not linked to a shared style)"

    # 3. Missing descriptions on components
    $components = $allNodes | Where-Object { $_.type -eq "COMPONENT" }
    $noDesc = $components | Where-Object { -not ($_.PSObject.Properties['description'] -and $_.description) }
    if ($noDesc.Count -gt 0) {
        $issues += "[$($noDesc.Count) COMPONENTs] have no description"
    }

    # 4. Naming convention check - detect mixed conventions
    $allNames = $allNodes | Where-Object { $_.type -ne "DOCUMENT" -and $_.type -ne "CANVAS" } | Select-Object -ExpandProperty name
    $slashNaming = ($allNames | Where-Object { $_ -match "/" } | Measure-Object).Count
    $camelNaming = ($allNames | Where-Object { $_ -cmatch "[a-z][A-Z]" } | Measure-Object).Count
    $issues += "[Naming] Slash notation: $slashNaming nodes, camelCase: $camelNaming nodes"

    # 5. Hidden nodes at top level (possible clutter)
    $hidden = $allNodes | Where-Object { $_.PSObject.Properties['visible'] -and $_.visible -eq $false -and $_.type -eq "FRAME" }
    if ($hidden.Count -gt 0) {
        $issues += "[$($hidden.Count) hidden FRAMEs] found - possible design clutter"
    }

    # Report
    Write-Host "`nFindings:"
    foreach ($issue in $issues) {
        $color = if ($issue.StartsWith("  ")) { "Gray" } else { "White" }
        Write-Host "  $issue" -ForegroundColor $color
    }

    Write-Host "`nTotal issues found: $($issues.Count)" -ForegroundColor $(if ($issues.Count -gt 5) { "Red" } else { "Green" })
}

# ── Mode: Node Deep-Dive ──────────────────────────────────────────────────────

function Run-Node {
    param($data, [string]$name)
    if (-not $name) {
        Write-Error "Please provide -NodeName when using -Mode node"
        exit 1
    }

    Write-Host "`n━━━ NODE DEEP DIVE: '$name' ━━━" -ForegroundColor Yellow
    $node = Find-NodeByName $data.document $name

    if (-not $node) {
        Write-Host "Node matching '$name' not found in document." -ForegroundColor Red
        return
    }

    Write-Host "Name   : $($node.name)"
    Write-Host "Type   : $($node.type)"
    Write-Host "ID     : $($node.id)"

    if ($node.PSObject.Properties['absoluteBoundingBox']) {
        $bb = $node.absoluteBoundingBox
        Write-Host "Bounds : x=$($bb.x), y=$($bb.y), w=$($bb.width), h=$($bb.height)"
    }

    if ($node.PSObject.Properties['fills'] -and $node.fills.Count -gt 0) {
        Write-Host "`nFills ($($node.fills.Count)):"
        foreach ($fill in $node.fills) {
            $colorStr = if ($fill.PSObject.Properties['color']) { Format-Color $fill.color } else { $fill.type }
            Write-Host "  • $($fill.type) - $colorStr"
        }
    }

    if ($node.PSObject.Properties['layoutMode'] -and $node.layoutMode -ne "NONE") {
        Write-Host "`nAuto-Layout:"
        Write-Host "  Direction : $($node.layoutMode)"
        if ($node.PSObject.Properties['itemSpacing']) { Write-Host "  Gap       : $($node.itemSpacing)px" }
        if ($node.PSObject.Properties['paddingLeft']) {
            Write-Host "  Padding   : T=$($node.paddingTop) R=$($node.paddingRight) B=$($node.paddingBottom) L=$($node.paddingLeft)"
        }
    }

    if ($node.PSObject.Properties['componentPropertyDefinitions']) {
        Write-Host "`nComponent Properties:"
        $node.componentPropertyDefinitions.PSObject.Properties | ForEach-Object {
            $prop = $_.Value
            $opts = if ($prop.PSObject.Properties['variantOptions']) { " → [" + ($prop.variantOptions -join ", ") + "]" } else { "" }
            Write-Host "  • $($_.Name) ($($prop.type))$opts  default: $($prop.defaultValue)"
        }
    }

    if ($node.PSObject.Properties['description'] -and $node.description) {
        Write-Host "`nDescription: $($node.description)"
    }

    if ($node.PSObject.Properties['children'] -and $node.children) {
        Write-Host "`nChildren ($($node.children.Count)):"
        foreach ($child in $node.children) {
            $childText = if ($child.type -eq "TEXT" -and $child.PSObject.Properties['characters']) { " → '$($child.characters.Substring(0,[Math]::Min(30,$child.characters.Length)))'" } else { "" }
            Write-Host "  [$($child.type)] $($child.name)$childText"
        }
    }
}

# ── Mode: Props → TypeScript Interface ────────────────────────────────────────

function Run-Props {
    param($data, [string]$name)
    if (-not $name) {
        Write-Error "Please provide -NodeName when using -Mode props"
        exit 1
    }

    Write-Host "`n━━━ TYPESCRIPT PROPS: '$name' ━━━" -ForegroundColor Yellow
    $node = Find-NodeByName $data.document $name

    if (-not $node) {
        Write-Host "Node matching '$name' not found." -ForegroundColor Red
        return
    }

    if (-not $node.PSObject.Properties['componentPropertyDefinitions']) {
        Write-Host "Node '$($node.name)' has no componentPropertyDefinitions." -ForegroundColor Yellow
        return
    }

    # Clean component name for TypeScript interface name
    $ifaceName = ($node.name -replace "[^a-zA-Z0-9]", " ") -split " " | 
        Where-Object { $_ } | 
        ForEach-Object { $_.Substring(0,1).ToUpper() + $_.Substring(1).ToLower() }
    $ifaceName = ($ifaceName -join "") + "Props"

    Write-Host "`ninterface $ifaceName {"
    $node.componentPropertyDefinitions.PSObject.Properties | ForEach-Object {
        $propName = $_.Name -replace "#.*$", "" # Remove Figma internal suffix like #123
        $propName = $propName.Substring(0,1).ToLower() + $propName.Substring(1)
        $prop = $_.Value

        $tsType = switch ($prop.type) {
            "TEXT"          { "string" }
            "BOOLEAN"       { "boolean" }
            "INSTANCE_SWAP" { "React.ReactNode" }
            "VARIANT"       {
                if ($prop.PSObject.Properties['variantOptions']) {
                    ($prop.variantOptions | ForEach-Object { "'$_'" }) -join " | "
                } else { "string" }
            }
            default         { "any" }
        }

        $defaultVal = if ($prop.PSObject.Properties['defaultValue']) {
            $dv = $prop.defaultValue
            if ($prop.type -eq "TEXT") { "  // default: '$dv'" }
            elseif ($prop.type -eq "BOOLEAN") { "  // default: $($dv.ToString().ToLower())" }
            else { "  // default: $dv" }
        } else { "" }

        Write-Host "  $propName`: $tsType;$defaultVal"
    }
    Write-Host "}"
}

# ── Main ──────────────────────────────────────────────────────────────────────

$data = Load-Json -Path $JsonPath

switch ($Mode) {
    "summary"    { Run-Summary    $data }
    "components" { Run-Components $data }
    "health"     { Run-Health     $data }
    "node"       { Run-Node       $data $NodeName }
    "props"      { Run-Props      $data $NodeName }
}

Write-Host "`nDone." -ForegroundColor Green
