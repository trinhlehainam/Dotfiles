import { expect, test } from "bun:test";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { delimiter, join, resolve } from "node:path";

const pwsh = Bun.which("pwsh");
const profile = resolve(import.meta.dir, "../home/.chezmoitemplates/PowerShell/Microsoft.PowerShell_profile.ps1");

test.skipIf(!pwsh)("PowerShell eza aliases pass paths, flags and a quoted -- to eza", () => {
  const temp = mkdtempSync(join(tmpdir(), "eza-aliases-"));
  try {
    // A native command, because PowerShell scripts and functions consume a bare --.
    if (process.platform === "win32") writeFileSync(join(temp, "eza.cmd"), "@echo %*\r\n");
    else writeFileSync(join(temp, "eza"), "#!/bin/sh\nprintf '%s\\n' \"$*\"\n", { mode: 0o755 });
    const check = join(temp, "check.ps1");
    writeFileSync(check, String.raw`
param($ProfilePath)
$ast = [System.Management.Automation.Language.Parser]::ParseFile($ProfilePath, [ref]$null, [ref]$null)
$block = $ast.Find({
    param($node)
    $node -is [System.Management.Automation.Language.IfStatementAst] -and
        $node.Clauses[0].Item1.Extent.Text -eq 'Test-Command eza'
}, $true).Clauses[0].Item2.Extent.Text
. ([scriptblock]::Create($block.Substring(1, $block.Length - 2)))
foreach ($name in 'ls', 'll', 'llg', 'la', 'l', 'lt', 'ltg') { & $name --sort=size src }
ll '--' -a
ls -Force src -Recurse
ls -reCURse -FORCE -F
ls '--' -Force
`);
    const result = Bun.spawnSync([pwsh!, "-NoLogo", "-NoProfile", "-File", check, profile], {
      stdin: "ignore",
      env: { ...process.env, PATH: `${temp}${delimiter}${process.env.PATH}` },
    });
    expect(result.exitCode).toBe(0);
    expect(result.stderr.toString()).toBe("");
    expect(result.stdout.toString().trim().split(/\r?\n/)).toEqual([
      "--icons=auto --sort=size src",
      "-alF --icons=auto --sort=size src",
      "-alF --git --icons=auto --sort=size src",
      "-aF --icons=auto --sort=size src",
      "-F --icons=auto --sort=size src",
      "-alF --tree --level=2 --icons=auto --sort=size src",
      "-alF --tree --level=2 --git --icons=auto --sort=size src",
      "-alF --icons=auto -- -a",
      "--icons=auto --all src --recurse",
      "--icons=auto --recurse --all -F",
      "--icons=auto -- -Force",
    ]);
  } finally {
    rmSync(temp, { recursive: true, force: true });
  }
}, 30000);
