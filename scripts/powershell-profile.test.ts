import { expect, test } from "bun:test";
import { chmodSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";

const pwsh = Bun.which("pwsh");
const profile = resolve(import.meta.dir, "../home/.chezmoitemplates/PowerShell/Microsoft.PowerShell_profile.ps1");

test.skipIf(!pwsh)("PSFzf loads on the first key press, not at startup", () => {
  const temp = mkdtempSync(join(tmpdir(), "powershell プロファイル-"));
  try {
    const modulePath = join(temp, "PSFzf");
    mkdirSync(modulePath);
    // Like PSFzf, the stub binds its own keys and keeps their handlers private.
    writeFileSync(
      join(modulePath, "PSFzf.psm1"),
      String.raw`
function Set-PsFzfOption { param($PSReadlineChordProvider, $PSReadlineChordReverseHistory, $PSReadlineChordSetLocation, $PSReadlineChordReverseHistoryArgs, [switch]$GitKeyBindings)
    $global:options = $PSBoundParameters
    foreach ($chord in @($PSBoundParameters.Values | Where-Object { $_ -is [string] }) + $global:gitKeysToBind) {
        Set-PSReadLineKeyHandler -Chord $chord -Description 'PSFzf' -ScriptBlock { }
    }
    # Like PSFzf without git.exe: report a nonterminating error and bind no more keys.
    if ($GitKeyBindings -and $global:gitKeysToBind.Count -lt 6) { Write-Error 'git not found' }
}
function Invoke-FzfPsReadlineHandlerProvider { 'private handler ran' }
Export-ModuleMember -Function Set-PsFzfOption
`,
    );
    mkdirSync(join(temp, "bin"));
    writeFileSync(join(temp, "bin", "git.exe"), "");
    chmodSync(join(temp, "bin", "git.exe"), 0o755);
    const check = join(temp, "check.ps1");
    writeFileSync(
      check,
      String.raw`
param($ProfilePath)
$ErrorActionPreference = 'Stop'
$ast = [System.Management.Automation.Language.Parser]::ParseFile($ProfilePath, [ref]$null, [ref]$null)
$block = $ast.Find({
    param($node)
    $node -is [System.Management.Automation.Language.IfStatementAst] -and
        $node.Clauses[0].Item1.Extent.Text -match 'PSFzf'
}, $true).Extent.Text
Import-Module PSReadLine
$gitKeys = 'b', 'f', 'h', 'p', 's', 't' | ForEach-Object { "Ctrl+g,Ctrl+$_" }
$global:gitKeysToBind = $gitKeys
function Get-KeysFor($Description) { @(Get-PSReadLineKeyHandler -Bound | Where-Object Description -eq $Description | ForEach-Object Key) }
function Reset-Session {
    Remove-Module PSFzf
    (Get-KeysFor 'PSFzf') + (Get-KeysFor 'Load PSFzf') | ForEach-Object { Remove-PSReadLineKeyHandler -Chord $_ }
}
$env:PSModulePath = $PSScriptRoot
$env:PATH = Join-Path $PSScriptRoot 'bin'
# Defaults differ by platform and version, so start with both Alt keys free.
Remove-PSReadLineKeyHandler -Chord 'Alt+a', 'Alt+c'
. ([scriptblock]::Create($block))
$loadedAtStartup = [bool](Get-Module PSFzf)
$keys = @(Get-KeysFor 'Load PSFzf')
$output = & $psFzfKeys['Ctrl+t']
$loadedAfterKey = [bool](Get-Module PSFzf)
$freeOptions = @($options.Keys)
Reset-Session
# An existing Alt binding must survive startup and the first key press.
Set-PSReadLineKeyHandler -Chord 'Alt+a' -Function SelectCommandArgument
. ([scriptblock]::Create($block))
$null = & $psFzfKeys['Ctrl+t']
$altA = (Get-PSReadLineKeyHandler -Bound | Where-Object Key -eq 'Alt+a').Function
$boundOptions = @($options.Keys)
Reset-Session
# Git can vanish after startup, or PSFzf can fail to bind some keys in another way.
$ErrorActionPreference = 'Continue'
$partial = foreach ($bind in @(), @($gitKeys[0..1])) {
    $global:gitKeysToBind = $bind
    . ([scriptblock]::Create($block))
    $null = & $psFzfKeys['Ctrl+t'] 2>$null
    @{ temporary = @(Get-KeysFor 'Load PSFzf'); own = @(Get-KeysFor 'PSFzf') }
    Reset-Session
}
# A press whose own key was not bound says so once and does not run its handler.
$global:gitKeysToBind = @()
. ([scriptblock]::Create($block))
$unbound = ''
# There is no prompt to redraw here, so ignore that error.
try { & $psFzfKeys['Ctrl+g,Ctrl+b'] 2>$null 6>&1 | ForEach-Object { $unbound += $_ } } catch { }
$ErrorActionPreference = 'Stop'
Reset-Session
$global:gitKeysToBind = $gitKeys
# Without Git, its keys must stay unbound and PSFzf must not try to set them up.
$env:PATH = ''
. ([scriptblock]::Create($block))
$noGitKeys = @(Get-KeysFor 'Load PSFzf')
$null = & $psFzfKeys['Ctrl+t']
$noGitOptions = @($options.Keys)
Reset-Session
$env:PSModulePath = Join-Path $PSScriptRoot 'missing'
$missing = . ([scriptblock]::Create($block)) 6>&1 | Out-String
@{
    loadedAtStartup = $loadedAtStartup; keys = $keys; output = $output; loadedAfterKey = $loadedAfterKey
    freeOptions = $freeOptions; boundOptions = $boundOptions; altA = $altA
    noGitKeys = $noGitKeys; noGitOptions = $noGitOptions
    partial = @($partial); unbound = $unbound.Trim(); missing = $missing.Trim()
} | ConvertTo-Json -Compress -Depth 4
`,
    );
    const result = Bun.spawnSync([pwsh!, "-NoLogo", "-NoProfile", "-File", check, profile], { stdin: "ignore" });
    expect(result.stderr.toString()).toBe("");
    const state = JSON.parse(result.stdout.toString());
    expect(state.loadedAtStartup).toBe(false);
    expect(state.keys.sort()).toEqual([
      "Alt+a", "Alt+c", "Ctrl+g,Ctrl+b", "Ctrl+g,Ctrl+f", "Ctrl+g,Ctrl+h",
      "Ctrl+g,Ctrl+p", "Ctrl+g,Ctrl+s", "Ctrl+g,Ctrl+t", "Ctrl+r", "Ctrl+t",
    ]);
    expect(state.output).toBe("private handler ran");
    expect(state.loadedAfterKey).toBe(true);
    expect(state.freeOptions.sort()).toEqual([
      "GitKeyBindings", "PSReadlineChordProvider", "PSReadlineChordReverseHistory",
      "PSReadlineChordReverseHistoryArgs", "PSReadlineChordSetLocation",
    ]);
    expect(state.altA).toBe("SelectCommandArgument");
    expect(state.boundOptions.sort()).toEqual([
      "GitKeyBindings", "PSReadlineChordProvider", "PSReadlineChordReverseHistory", "PSReadlineChordSetLocation",
    ]);
    expect(state.partial.map((load: { temporary: string[] }) => load.temporary)).toEqual([[], []]);
    expect(state.partial.map((load: { own: string[] }) => load.own.sort())).toEqual([
      ["Alt+c", "Ctrl+r", "Ctrl+t"],
      ["Alt+c", "Ctrl+g,Ctrl+b", "Ctrl+g,Ctrl+f", "Ctrl+r", "Ctrl+t"],
    ]);
    expect(state.unbound).toBe("PSFzf: Ctrl+g,Ctrl+b is not available");
    expect(state.noGitKeys.sort()).toEqual(["Alt+c", "Ctrl+r", "Ctrl+t"]);
    expect(state.noGitOptions).not.toContain("GitKeyBindings");
    expect(state.missing).toBe("PSFzf module does not exist");
  } finally {
    rmSync(temp, { recursive: true, force: true });
  }
}, 30000);
