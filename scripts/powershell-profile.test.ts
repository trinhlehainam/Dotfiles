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
    // Like PSFzf, the stub keeps its key handlers private.
    writeFileSync(
      join(modulePath, "PSFzf.psm1"),
      String.raw`
function Set-PsFzfOption { param($PSReadlineChordProvider, $PSReadlineChordReverseHistory, $PSReadlineChordSetLocation, $PSReadlineChordReverseHistoryArgs, [switch]$GitKeyBindings) $global:options = $PSBoundParameters }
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
$env:PSModulePath = $PSScriptRoot
$env:PATH = Join-Path $PSScriptRoot 'bin'
# Defaults differ by platform and version, so start with both Alt keys free.
Remove-PSReadLineKeyHandler -Chord 'Alt+a', 'Alt+c'
. ([scriptblock]::Create($block))
$loadedAtStartup = [bool](Get-Module PSFzf)
$keys = @(Get-PSReadLineKeyHandler -Bound | Where-Object Description -eq 'Load PSFzf' | ForEach-Object Key)
$output = & $psFzfKeys['Ctrl+t']
$loadedAfterKey = [bool](Get-Module PSFzf)
$freeOptions = @($options.Keys)
Remove-Module PSFzf
# An existing Alt binding must survive startup and the first key press.
Set-PSReadLineKeyHandler -Chord 'Alt+a' -Function SelectCommandArgument
. ([scriptblock]::Create($block))
$null = & $psFzfKeys['Ctrl+t']
$altA = (Get-PSReadLineKeyHandler -Bound | Where-Object Key -eq 'Alt+a').Function
$boundOptions = @($options.Keys)
Remove-Module PSFzf
# Without Git, its keys must stay unbound and PSFzf must not try to set them up.
$env:PATH = ''
Get-PSReadLineKeyHandler -Bound | Where-Object Description -eq 'Load PSFzf' | ForEach-Object { Remove-PSReadLineKeyHandler -Chord $_.Key }
. ([scriptblock]::Create($block))
$noGitKeys = @(Get-PSReadLineKeyHandler -Bound | Where-Object Description -eq 'Load PSFzf' | ForEach-Object Key)
$null = & $psFzfKeys['Ctrl+t']
$noGitOptions = @($options.Keys)
Remove-Module PSFzf
$env:PSModulePath = Join-Path $PSScriptRoot 'missing'
$missing = . ([scriptblock]::Create($block)) 6>&1 | Out-String
@{
    loadedAtStartup = $loadedAtStartup; keys = $keys; output = $output; loadedAfterKey = $loadedAfterKey
    freeOptions = $freeOptions; boundOptions = $boundOptions; altA = $altA
    noGitKeys = $noGitKeys; noGitOptions = $noGitOptions; missing = $missing.Trim()
} | ConvertTo-Json -Compress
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
    expect(state.noGitKeys.sort()).toEqual(["Alt+c", "Ctrl+r", "Ctrl+t"]);
    expect(state.noGitOptions).not.toContain("GitKeyBindings");
    expect(state.missing).toBe("PSFzf module does not exist");
  } finally {
    rmSync(temp, { recursive: true, force: true });
  }
}, 30000);
