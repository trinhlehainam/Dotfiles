import { expect, test } from "bun:test";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";

const pwsh = Bun.which("pwsh") ?? Bun.which("powershell");
const profile = resolve(import.meta.dir, "../home/.chezmoitemplates/PowerShell/Microsoft.PowerShell_profile.ps1");

test.skipIf(!pwsh)("fnm skips only local packages without version hints, including after a reload", () => {
  const temp = mkdtempSync(join(tmpdir(), "powershell cd-"));
  try {
    const projects: Record<string, [string, string | Buffer]> = {
      plain: ["readme.md", ""],
      scripts: ["package.json", '{"scripts":{"dev":"vite"}}'],
      engines: ["package.json", '{"engines":{"node":">=20"}}'],
      escaped: ["package.json", String.raw`{"\u0065ngines":{"node":">=20"}}`],
      utf16: ["package.json", Buffer.from('\ufeff{"engines":{"node":">=20"}}', "utf16le")],
      nvmrc: [".nvmrc", "20"],
      "node-version": [".node-version", "20"],
    };
    for (const [name, [file, content]] of Object.entries(projects)) {
      mkdirSync(join(temp, name));
      writeFileSync(join(temp, name, file), content);
    }
    writeFileSync(join(temp, "nvmrc", "package.json"), "{}");
    writeFileSync(join(temp, "node-version", "package.json"), "{}");

    const source = readFileSync(profile, "utf8");
    const start = source.indexOf("Invoke-Expression (&starship init powershell)");
    const end = source.indexOf("Invoke-Expression (& { (zoxide init powershell");
    expect(start).toBeGreaterThan(0);
    expect(end).toBeGreaterThan(start);
    const hook = join(temp, "hook.ps1");
    writeFileSync(hook, source.slice(start, end));
    const check = join(temp, "check.ps1");
    writeFileSync(check, String.raw`
param($Hook, $Projects)
$ErrorActionPreference = 'Stop'
function starship { '# no prompt' }
function fnm {
    if ($args[0] -eq 'env') {
        if ($skipInit) { return '# no new hook' }
        return 'function global:Set-FnmOnLoad { if ((Test-Path .nvmrc) -or (Test-Path .node-version) -or (Test-Path package.json)) { fnm use } }'
    }
    Split-Path -Leaf $PWD
}
$env:FNM_VERSION_FILE_STRATEGY = 'local'
. $Hook
. $Hook
$skipInit = $true
. $Hook
foreach ($name in $Projects -split '\|') {
    Set-Location -LiteralPath (Join-Path $PSScriptRoot $name)
    Set-FnmOnLoad
}
$skipInit = $false
$env:FNM_VERSION_FILE_STRATEGY = 'recursive'
. $Hook
Set-Location -LiteralPath (Join-Path $PSScriptRoot 'scripts')
Set-FnmOnLoad
`);
    const result = Bun.spawnSync(
      [pwsh!, "-NoLogo", "-NoProfile", "-NonInteractive", "-File", check, hook, Object.keys(projects).join("|")],
      { stdin: "ignore", timeout: 15000 },
    );
    expect(result.stderr.toString()).toBe("");
    expect(result.exitCode).toBe(0);
    expect(result.stdout.toString().trim().split(/\r?\n/)).toEqual([
      "engines", "escaped", "utf16", "nvmrc", "node-version", "scripts",
    ]);
  } finally {
    rmSync(temp, { recursive: true, force: true });
  }
}, 20000);
