<#
.SYNOPSIS
    Figma Design Token Extractor - Extracts design tokens from a Figma JSON file.
    Part of the figma-local-analyzer Antigravity skill.

.PARAMETER JsonPath
    Path to the Figma JSON file.

.PARAMETER OutputPath
    Where to write the extracted tokens JSON. Defaults to tokens.json in same directory.

.PARAMETER Format
    Output format: w3c (W3C Design Token Format), css (CSS custom properties), or raw (flat JSON).

.EXAMPLE
    .\extract-tokens.ps1 -JsonPath "design.json"
    .\extract-tokens.ps1 -JsonPath "design.json" -OutputPath "tokens.json" -Format w3c
    .\extract-tokens.ps1 -JsonPath "design.json" -Format css
#>

param(
    [Parameter(Mandatory=$true)]
    [string]$JsonPath,

    [string]$OutputPath = "",

    [ValidateSet("w3c", "css", "raw")]
    [string]$Format = "w3c"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# ── Helpers ──────────────────────────────────────────────────────────────────

function Format-Hex {
    param($colorObj)
    $r = [math]::Round($colorObj.r * 255)
    $g = [math]::Round($colorObj.g * 255)
    $b = [math]::Round($colorObj.b * 255)
    return "#{0:X2}{1:X2}{2:X2}" -f $r, $g, $b
}

function Format-HexAlpha {
    param($colorObj)
    if ($colorObj.a -lt 1.0) {
        $r = [math]::Round($colorObj.r * 255)
        $g = [math]::Round($colorObj.g * 255)
        $b = [math]::Round($colorObj.b * 255)
        $a = [math]::Round($colorObj.a * 255)
        return "#{0:X2}{1:X2}{2:X2}{3:X2}" -f $r, $g, $b, $a
    }
    return Format-Hex $colorObj
}

function Sanitize-TokenName {
    param([string]$name)
    # Convert "Color/Primary/500" → "color-primary-500"
    return ($name -replace "[/\\]", "-" -replace "[^a-zA-Z0-9\-]", "" -replace "-+", "-").ToLower().Trim("-")
}

function Walk-Nodes {
    param($node, [ref]$result)
    if ($null -eq $node) { return }
    $result.Value += $node
    if ($node.PSObject.Properties['children'] -and $node.children) {
        foreach ($child in $node.children) { Walk-Nodes $child $result }
    }
}

# ── Token Extraction ──────────────────────────────────────────────────────────

function Extract-ColorTokens {
    param($data)
    $tokens = @{}

    if (-not $data.PSObject.Properties['styles']) { return $tokens }

    $allNodes = @()
    Walk-Nodes $data.document ([ref]$allNodes)

    # Build style ID → node lookup (for getting actual color values)
    # Styles map has IDs but not values — values are on nodes that USE the style
    $styleValueMap = @{}
    foreach ($node in $allNodes) {
        if ($node.PSObject.Properties['styles'] -and $node.PSObject.Properties['fills'] -and $node.fills) {
            if ($node.styles.PSObject.Properties['fill']) {
                $styleId = $node.styles.fill
                if (-not $styleValueMap.ContainsKey($styleId) -and $node.fills.Count -gt 0) {
                    $fill = $node.fills[0]
                    if ($fill.type -eq "SOLID" -and $fill.PSObject.Properties['color']) {
                        $styleValueMap[$styleId] = $fill.color
                    }
                }
            }
        }
    }

    # Extract color styles
    foreach ($styleProp in $data.styles.PSObject.Properties) {
        $style = $styleProp.Value
        if ($style.styleType -ne "FILL") { continue }

        $styleId = $styleProp.Name
        $tokenName = Sanitize-TokenName $style.name

        $value = "unknown"
        if ($styleValueMap.ContainsKey($styleId)) {
            $value = Format-HexAlpha $styleValueMap[$styleId]
        }

        $tokens[$tokenName] = @{
            name  = $style.name
            value = $value
            type  = "color"
        }
    }

    return $tokens
}

function Extract-TypographyTokens {
    param($data)
    $tokens = @{}

    if (-not $data.PSObject.Properties['styles']) { return $tokens }

    $allNodes = @()
    Walk-Nodes $data.document ([ref]$allNodes)

    # Build style ID → text style values
    $styleValueMap = @{}
    foreach ($node in $allNodes) {
        if ($node.type -ne "TEXT") { continue }
        if (-not ($node.PSObject.Properties['styles'] -and $node.styles.PSObject.Properties['text'])) { continue }

        $styleId = $node.styles.text
        if (-not $styleValueMap.ContainsKey($styleId) -and $node.PSObject.Properties['style']) {
            $styleValueMap[$styleId] = $node.style
        }
    }

    # Extract text styles
    foreach ($styleProp in $data.styles.PSObject.Properties) {
        $style = $styleProp.Value
        if ($style.styleType -ne "TEXT") { continue }

        $styleId = $styleProp.Name
        $tokenName = Sanitize-TokenName $style.name

        $typographyValue = @{}
        if ($styleValueMap.ContainsKey($styleId)) {
            $ts = $styleValueMap[$styleId]
            if ($ts.PSObject.Properties['fontFamily'])   { $typographyValue['fontFamily']  = $ts.fontFamily }
            if ($ts.PSObject.Properties['fontSize'])     { $typographyValue['fontSize']    = "$($ts.fontSize)px" }
            if ($ts.PSObject.Properties['fontWeight'])   { $typographyValue['fontWeight']  = $ts.fontWeight }
            if ($ts.PSObject.Properties['lineHeightPx']) { $typographyValue['lineHeight']  = "$([math]::Round($ts.lineHeightPx, 1))px" }
            if ($ts.PSObject.Properties['letterSpacing']){ $typographyValue['letterSpacing'] = "$($ts.letterSpacing)px" }
            if ($ts.PSObject.Properties['textAlignHorizontal']) { $typographyValue['textAlign'] = $ts.textAlignHorizontal.ToLower() }
        }

        $tokens[$tokenName] = @{
            name  = $style.name
            value = $typographyValue
            type  = "typography"
        }
    }

    return $tokens
}

function Extract-EffectTokens {
    param($data)
    $tokens = @{}

    if (-not $data.PSObject.Properties['styles']) { return $tokens }

    $allNodes = @()
    Walk-Nodes $data.document ([ref]$allNodes)

    $styleValueMap = @{}
    foreach ($node in $allNodes) {
        if (-not ($node.PSObject.Properties['styles'] -and $node.styles.PSObject.Properties['effect'])) { continue }
        $styleId = $node.styles.effect
        if (-not $styleValueMap.ContainsKey($styleId) -and $node.PSObject.Properties['effects'] -and $node.effects) {
            $styleValueMap[$styleId] = $node.effects
        }
    }

    foreach ($styleProp in $data.styles.PSObject.Properties) {
        $style = $styleProp.Value
        if ($style.styleType -ne "EFFECT") { continue }

        $styleId = $styleProp.Name
        $tokenName = Sanitize-TokenName $style.name

        $effectValues = @()
        if ($styleValueMap.ContainsKey($styleId)) {
            foreach ($effect in $styleValueMap[$styleId]) {
                $ev = @{ type = $effect.type }
                if ($effect.PSObject.Properties['color'])   { $ev['color']  = Format-HexAlpha $effect.color }
                if ($effect.PSObject.Properties['offset'])  { $ev['x'] = $effect.offset.x; $ev['y'] = $effect.offset.y }
                if ($effect.PSObject.Properties['radius'])  { $ev['blur']   = $effect.radius }
                if ($effect.PSObject.Properties['spread'])  { $ev['spread'] = $effect.spread }
                $effectValues += $ev
            }
        }

        $tokens[$tokenName] = @{
            name  = $style.name
            value = $effectValues
            type  = "shadow"
        }
    }

    return $tokens
}

function Extract-Variables {
    param($data)
    $vars = @{}

    if (-not $data.PSObject.Properties['variables']) {
        return $vars
    }

    foreach ($varProp in $data.variables.PSObject.Properties) {
        $var = $varProp.Value
        $tokenName = Sanitize-TokenName $var.name

        $vars[$tokenName] = @{
            name = $var.name
            type = $var.resolvedType.ToLower()
        }

        if ($var.PSObject.Properties['valuesByMode']) {
            $modes = $var.valuesByMode.PSObject.Properties
            if ($modes.Count -eq 1) {
                $vars[$tokenName]['value'] = $modes[0].Value
            } else {
                $modeMap = @{}
                foreach ($mode in $modes) {
                    $modeMap[$mode.Name] = $mode.Value
                }
                $vars[$tokenName]['modes'] = $modeMap
            }
        }
    }

    return $vars
}

# ── Output Formatting ─────────────────────────────────────────────────────────

function To-W3CFormat {
    param($colorTokens, $typographyTokens, $effectTokens, $variableTokens)
    $output = @{ color = @{}; typography = @{}; shadow = @{} }

    foreach ($key in $colorTokens.Keys) {
        $output.color[$key] = @{ '$value' = $colorTokens[$key].value; '$type' = 'color'; '$description' = $colorTokens[$key].name }
    }
    foreach ($key in $typographyTokens.Keys) {
        $output.typography[$key] = @{ '$value' = $typographyTokens[$key].value; '$type' = 'typography'; '$description' = $typographyTokens[$key].name }
    }
    foreach ($key in $effectTokens.Keys) {
        $output.shadow[$key] = @{ '$value' = $effectTokens[$key].value; '$type' = 'shadow'; '$description' = $effectTokens[$key].name }
    }
    if ($variableTokens.Count -gt 0) {
        $output['variables'] = @{}
        foreach ($key in $variableTokens.Keys) {
            $v = $variableTokens[$key]
            $output['variables'][$key] = @{ '$value' = $v['value']; '$type' = $v.type; '$description' = $v.name }
        }
    }
    return $output
}

function To-CSSFormat {
    param($colorTokens, $typographyTokens, $effectTokens)
    $lines = @(":root {")

    foreach ($key in ($colorTokens.Keys | Sort-Object)) {
        $lines += "  --color-$key`: $($colorTokens[$key].value);  /* $($colorTokens[$key].name) */"
    }

    foreach ($key in ($typographyTokens.Keys | Sort-Object)) {
        $t = $typographyTokens[$key].value
        if ($t.ContainsKey('fontSize'))   { $lines += "  --font-size-$key`: $($t.fontSize);" }
        if ($t.ContainsKey('fontFamily')) { $lines += "  --font-family-$key`: $($t.fontFamily);" }
        if ($t.ContainsKey('lineHeight')) { $lines += "  --line-height-$key`: $($t.lineHeight);" }
    }

    $lines += "}"
    return $lines -join "`n"
}

# ── Main ──────────────────────────────────────────────────────────────────────

Write-Host "Loading $JsonPath..." -ForegroundColor Cyan
$data = Get-Content $JsonPath -Raw | ConvertFrom-Json

Write-Host "Extracting color tokens..." -ForegroundColor Cyan
$colorTokens = Extract-ColorTokens $data

Write-Host "Extracting typography tokens..." -ForegroundColor Cyan
$typographyTokens = Extract-TypographyTokens $data

Write-Host "Extracting effect/shadow tokens..." -ForegroundColor Cyan
$effectTokens = Extract-EffectTokens $data

Write-Host "Extracting variables (Enterprise)..." -ForegroundColor Cyan
$variableTokens = Extract-Variables $data

Write-Host "`n── Token Summary ──"
Write-Host "  Colors       : $($colorTokens.Count)"
Write-Host "  Typography   : $($typographyTokens.Count)"
Write-Host "  Effects      : $($effectTokens.Count)"
Write-Host "  Variables    : $($variableTokens.Count)"

# Set default output path
if (-not $OutputPath) {
    $dir = [System.IO.Path]::GetDirectoryName($JsonPath)
    $OutputPath = [System.IO.Path]::Combine($dir, "tokens.$Format")
}

switch ($Format) {
    "w3c" {
        $result = To-W3CFormat $colorTokens $typographyTokens $effectTokens $variableTokens
        $result | ConvertTo-Json -Depth 10 | Set-Content $OutputPath -Encoding UTF8
        Write-Host "`nW3C Design Tokens written to: $OutputPath" -ForegroundColor Green
    }
    "css" {
        $css = To-CSSFormat $colorTokens $typographyTokens $effectTokens
        $css | Set-Content $OutputPath -Encoding UTF8
        Write-Host "`nCSS custom properties written to: $OutputPath" -ForegroundColor Green
        Write-Host "`nPreview (first 20 lines):"
        $css -split "`n" | Select-Object -First 20 | ForEach-Object { Write-Host "  $_" }
    }
    "raw" {
        @{
            colors     = $colorTokens
            typography = $typographyTokens
            effects    = $effectTokens
            variables  = $variableTokens
        } | ConvertTo-Json -Depth 10 | Set-Content $OutputPath -Encoding UTF8
        Write-Host "`nRaw tokens JSON written to: $OutputPath" -ForegroundColor Green
    }
}

Write-Host "Done." -ForegroundColor Green
