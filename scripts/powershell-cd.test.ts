import { expect, test } from "bun:test";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";

const pwsh = Bun.which("pwsh");
const profile = resolve(import.meta.dir, "../home/.chezmoitemplates/PowerShell/Microsoft.PowerShell_profile.ps1");

// The stubs are shell scripts, so native Windows needs the real tools instead.
test.skipIf(!pwsh || process.platform === "win32")("cd starts fnm only when needed and does not wait for zoxide", () => {
  const temp = mkdtempSync(join(tmpdir(), "powershell cd-"));
  try {
    const bin = join(temp, "bin");
    mkdirSync(bin);
    writeFileSync(join(bin, "zoxide"), String.raw`#!/bin/sh
if [ "$1" = init ]; then
  echo "$*" >> "$STUB_DIR/init"
  echo 'function global:__zoxide_z { "$args|" + (@(Get-Content -LiteralPath "$env:STUB_DIR/added")[-1]) }; function global:__zoxide_zi { "zi $args" }'
else
  sleep 1
  [ "$1 $2" = "add --" ] && printf '%s\n' "$3" >> "$STUB_DIR/added"
fi
`, { mode: 0o755 });
    writeFileSync(join(bin, "fnm"), String.raw`#!/bin/sh
if [ "$1" = env ]; then
  echo '$env:FNM_VERSION_FILE_STRATEGY = "local"'
  echo 'function global:Set-FnmOnLoad { If ((Test-Path .nvmrc) -Or (Test-Path .node-version) -Or (Test-Path package.json)) { & fnm use --silent-if-unchanged } }'
else
  basename "$PWD" >> "$STUB_DIR/used"
fi
`, { mode: 0o755 });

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
    // A version file counts even next to a package.json without "engines".
    writeFileSync(join(temp, "nvmrc", "package.json"), "{}");
    const folders = ["with space", "it's", "[brackets] $x `y", "日本語", "last"].map((name) => join(temp, name));
    for (const folder of folders) mkdirSync(folder);

    const source = readFileSync(profile, "utf8");
    const tail = join(temp, "tail.ps1");
    const start = source.indexOf("fnm env --use-on-cd");
    expect(start).toBeGreaterThan(0);
    writeFileSync(tail, source.slice(start));
    const check = join(temp, "check.ps1");
    writeFileSync(check, String.raw`
param($Tail, $Projects, $Folders)
$ErrorActionPreference = 'Stop'
function global:prompt { 'prompt>' }
. $Tail
. $Tail
foreach ($name in $Projects -split '\|') { Set-Location -LiteralPath (Join-Path $PSScriptRoot $name); Set-FnmOnLoad }
$zoxideLast = $global:zoxideLast = $PWD.ProviderPath
$global:LASTEXITCODE = 7
$watch = [Diagnostics.Stopwatch]::StartNew()
$first = $true
foreach ($folder in $Folders -split '\|')
{
	Set-Location -LiteralPath $folder
	$text = prompt
	if ($first) { $firstPrompt = $watch.ElapsedMilliseconds; $first = $false }
}
$null = prompt
$exitCode = $LASTEXITCODE
$found = z some words
$foundInteractive = zi words
# Loading the profile again must not forget an add that still runs, and one that hangs may cost its wait only once.
$hung = $global:zoxideAdd = Start-Process sleep 30 -PassThru
. $Tail
$keptAdd = $global:zoxideAdd -eq $hung
$null = z words
$watch.Restart()
$null = z words
$afterHung = $watch.ElapsedMilliseconds
$hung.Kill()
Set-Location Env:
$null = prompt
$global:zoxidePath = Join-Path $PSScriptRoot 'missing'
Set-Location -LiteralPath $PSScriptRoot
$missing = prompt
@{ firstPrompt = $firstPrompt; text = $text; exitCode = $exitCode; found = $found; foundInteractive = $foundInteractive; missing = $missing; keptAdd = $keptAdd; afterHung = $afterHung } | ConvertTo-Json -Compress
`);
    const result = Bun.spawnSync(
      [pwsh!, "-NoLogo", "-NoProfile", "-File", check, tail, Object.keys(projects).join("|"), folders.join("|")],
      { stdin: "ignore", env: { ...process.env, STUB_DIR: temp, PATH: `${bin}:${process.env.PATH}` } },
    );
    expect(result.stderr.toString()).toBe("");
    const state = JSON.parse(result.stdout.toString());
    const lines = (name: string) => readFileSync(join(temp, name), "utf8").trim().split("\n");
    expect(lines("used")).toEqual(["engines", "escaped", "utf16", "nvmrc", "node-version"]);
    expect(lines("init")[0]).toBe("init powershell --hook none --no-cmd");
    // The stub needs a second to record a folder.
    expect(state.firstPrompt).toBeLessThan(900);
    expect(lines("added")).toEqual(folders);
    expect(state.found).toBe(`some words|${folders.at(-1)}`);
    expect(state.foundInteractive).toBe("zi words");
    expect(state.keptAdd).toBe(true);
    expect(state.afterHung).toBeLessThan(2000);
    expect(state.text).toBe("prompt>");
    expect(state.missing).toBe("prompt>");
    expect(state.exitCode).toBe(7);
  } finally {
    rmSync(temp, { recursive: true, force: true });
  }
}, 30000);
