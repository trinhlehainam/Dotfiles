import { afterEach, beforeEach, expect, setDefaultTimeout, test } from "bun:test";
import { spawnSync } from "node:child_process";
import {
  chmodSync, copyFileSync, cpSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, realpathSync, rmSync, statSync, writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, relative, resolve } from "node:path";

// Each test starts several processes, which is slow on a busy machine.
setDefaultTimeout(60_000);

// Runs real chezmoi commands through the hook, with every chezmoi path inside a temporary directory.
const cwd = resolve(import.meta.dir, "..");
const windows = process.platform === "win32";
const targetRoot = windows ? "AppData/Local/nvim" : ".config/nvim";
const sourceDir = windows ? "home/AppData/Local/nvim" : "home/dot_config/nvim";
// Windows deploys through include templates, as described in shared-externals.ts.
const unixTest = test.skipIf(windows);
let temp: string;
let repo: string;

const raw = (name: string) => join(repo, "home/.shared-configs/nvim", name);
const target = (name: string) => join(temp, "ho me", targetRoot, name);
const read = (path: string) => readFileSync(path, "utf8");

function write(path: string, content: string | Buffer): void {
  mkdirSync(dirname(path), { recursive: true });
  writeFileSync(path, content);
}

function chezmoi(...args: string[]): { output: string; status: number | null } {
  const home = join(temp, "ho me");
  const result = spawnSync("chezmoi", [
    "--config", join(temp, "config/chezmoi.toml"), "--destination", home,
    "--cache", join(temp, "cache"), "--persistent-state", join(temp, "state.boltdb"), "--no-tty", ...args,
  ], {
    encoding: "utf8",
    env: { ...process.env, APPDATA: join(home, "AppData/Roaming"), HOME: home, LOCALAPPDATA: join(home, "AppData/Local"), USERPROFILE: home },
  });
  return { output: result.stdout + result.stderr, status: result.status };
}

beforeEach(() => {
  // Windows may report the temporary directory by its short name, such as RUNNER~1.
  temp = realpathSync.native(mkdtempSync(join(tmpdir(), "reconcile-chezmoi-")));
  // Spaces and non-ASCII characters must survive in the generated URLs.
  repo = join(temp, "répo #1 100%");
  mkdirSync(join(temp, "ho me"));
  cpSync(join(cwd, "scripts"), join(repo, "scripts"), { recursive: true });
  for (const name of [".chezmoiroot", ".chezmoiversion", ".gitignore", "home/.chezmoiignore", "home/.chezmoiexternal.json.tmpl"]) {
    mkdirSync(dirname(join(repo, name)), { recursive: true });
    copyFileSync(join(cwd, name), join(repo, name));
  }
  write(join(repo, "home/.shared-configs/yazi/yazi.toml"), "");
  write(raw("init.lua"), "original\n");
  write(raw("other.lua"), "original\n");
  // Stands in for an editor or merge tool, and saves to its last argument.
  write(join(temp, "tool.ts"), `
    import { mkdirSync, writeFileSync } from "node:fs";
    import { dirname } from "node:path";
    mkdirSync(dirname(process.argv.at(-1)!), { recursive: true });
    writeFileSync(process.argv.at(-1)!, "saved by tool\\n");
  `);
  write(join(temp, "config/chezmoi.toml"), [
    `sourceDir = ${JSON.stringify(repo)}`,
    "[edit]", `command = ${JSON.stringify(process.execPath)}`, `args = [${JSON.stringify(join(temp, "tool.ts"))}]`,
    "[merge]", `command = ${JSON.stringify(process.execPath)}`,
    `args = [${JSON.stringify(join(temp, "tool.ts"))}, "{{ .Destination }}", "{{ .Target }}", "{{ .Source }}"]`,
    "[hooks.read-source-state.pre]", `command = ${JSON.stringify(process.execPath)}`,
    `args = ["run", ${JSON.stringify(join(repo, "scripts/reconcile-configs.ts"))}]`, "",
  ].join("\n"));
  expect(chezmoi("apply")).toMatchObject({ status: 0 });
  expect(read(target("init.lua"))).toBe("original\n");
});

afterEach(() => rmSync(temp, { recursive: true, force: true }));

test("apply deploys raw edits and removes targets whose raw file is gone", () => {
  write(raw("lua/a.lua"), "a\n");
  write(raw("init.lua"), "raw edit\n");
  expect(chezmoi("apply")).toMatchObject({ status: 0 });
  expect(read(target("init.lua"))).toBe("raw edit\n");
  expect(read(target("lua/a.lua"))).toBe("a\n");

  rmSync(raw("lua"), { recursive: true });
  expect(chezmoi("apply", "--force")).toMatchObject({ status: 0 });
  expect(existsSync(target("lua/a.lua"))).toBe(false);
  expect(chezmoi("verify")).toMatchObject({ status: 0 });
});

unixTest("a raw file can become a directory and back", () => {
  rmSync(raw("other.lua"));
  write(raw("other.lua/a"), "a\n");
  expect(chezmoi("apply", "--force")).toMatchObject({ status: 0 });
  expect(read(target("other.lua/a"))).toBe("a\n");

  rmSync(raw("other.lua"), { recursive: true });
  write(raw("other.lua"), "file\n");
  expect(chezmoi("apply", "--force")).toMatchObject({ status: 0 });
  expect(read(target("other.lua"))).toBe("file\n");
});

test("the repository's own shared files deploy byte for byte", () => {
  const shared = join(cwd, "home/.shared-configs/nvim");
  cpSync(shared, raw("."), { recursive: true });
  expect(chezmoi("apply", "--force")).toMatchObject({ status: 0 });
  const names = readdirSync(shared, { recursive: true, withFileTypes: true })
    .filter(entry => entry.isFile() && !entry.name.startsWith("."))
    .map(entry => relative(shared, join(entry.parentPath, entry.name)));
  expect(names.length).toBeGreaterThan(100);
  for (const name of names) {
    expect(readFileSync(target(name)).equals(readFileSync(join(shared, name)))).toBe(true);
  }
  expect(chezmoi("verify")).toMatchObject({ status: 0 });
});

test("re-add between a pull and apply does not block or revert the pulled files", () => {
  write(raw("init.lua"), "pulled\n");
  write(raw("other.lua"), "pulled\n");
  expect(chezmoi("re-add")).toMatchObject({ status: 0 });
  expect(chezmoi("apply")).toMatchObject({ status: 0 });
  for (const name of ["init.lua", "other.lua"]) {
    expect(read(raw(name))).toBe("pulled\n");
    expect(read(target(name))).toBe("pulled\n");
  }
});

test("apply does not overwrite a target edit without a prompt, also after re-add", () => {
  write(target("init.lua"), "target edit\n");
  write(raw("init.lua"), "raw edit\n");
  expect(chezmoi("re-add", target("init.lua"))).toMatchObject({ status: 0 });
  expect(chezmoi("apply").status).not.toBe(0);
  expect(read(target("init.lua"))).toBe("target edit\n");
  expect(read(raw("init.lua"))).toBe("raw edit\n");
});

unixTest("a file added beside the shared ones is visible to Git and survives the hook", () => {
  expect(spawnSync("git", ["init", "--quiet", "--template=", repo]).status).toBe(0);
  write(target("lua/mine.lua"), "mine\n");
  expect(chezmoi("add", target("lua/mine.lua"))).toMatchObject({ status: 0 });
  expect(chezmoi("apply")).toMatchObject({ status: 0 });
  const visible = spawnSync("git", ["ls-files", "--others", "--exclude-standard"], { cwd: repo, encoding: "utf8" });
  expect(visible.stdout.split("\n")).toContain(`${sourceDir}/lua/mine.lua`);
  expect(read(join(repo, sourceDir, "lua/mine.lua"))).toBe("mine\n");
});

test("the hook does not depend on how many files a command names", () => {
  const args = Array.from({ length: 600 }, (_, index) => join(temp, "ho me/many", `some-file-name-${index}.txt`));
  for (const command of ["add", "edit", "merge"]) {
    const result = spawnSync(process.execPath, ["run", join(repo, "scripts/reconcile-configs.ts")], {
      encoding: "utf8",
      env: { ...process.env, CHEZMOI_ARGS: ["chezmoi", command, ...args].join(" "), CHEZMOI_COMMAND: command },
      timeout: 5_000,
    });
    expect(result).toMatchObject({ status: 0, stderr: "" });
  }
});

unixTest("add works on ordinary files and directories beside the shared ones", () => {
  write(target("init.lua backup"), "ordinary\n");
  write(target("new dir/a.lua"), "ordinary\n");
  for (const args of [[target("init.lua backup")], [target("new dir")], ["--recursive=false", target(".")]]) {
    expect(chezmoi("add", ...args)).toMatchObject({ status: 0 });
  }
  expect(chezmoi("apply")).toMatchObject({ status: 0 });
});

unixTest.each([
  ["edit", ["edit"], "create_empty_"],
  ["add", ["add", "--force"], "init.lua"],
])("text that %s saves for a shared file survives, and the next command reports it", (_, command, leftover) => {
  write(target("init.lua"), "target edit\n");
  const path = join(repo, sourceDir, leftover);
  const saved = chezmoi(...command, target("init.lua"));
  if (saved.output.includes("create_empty_: invalid path")) {
    // Newer versions refuse to edit the file. Nothing is saved, so nothing can be lost.
    expect(existsSync(path)).toBe(false);
    return;
  }
  expect(saved).toMatchObject({ status: 0 });
  const text = read(path);
  expect(text).toBe(leftover === "init.lua" ? "target edit\n" : "saved by tool\n");

  for (const next of [["status"], ["apply", "--force"], ["merge-all"]]) {
    const result = chezmoi(...next);
    expect(result.status).not.toBe(0);
    expect(result.output).toContain(path);
    expect(read(path)).toBe(text);
  }
  rmSync(path);
  expect(chezmoi("status")).toMatchObject({ status: 0 });
});

// chezmoi gives all externals of one directory the same source path, so each merge result would
// overwrite the one before. It also merges files that differ only in their mode.
unixTest.each([
  ["merge-all", ["merge-all"]],
  ["merge-all on a directory", ["merge-all", "."]],
  ["merge on two files", ["merge", "init.lua", "other.lua"]],
])("%s never opens a merge tool for shared files", (_, [command, ...names]) => {
  write(target("init.lua"), "target edit\n");
  chmodSync(target("other.lua"), 0o600);
  const result = chezmoi(command!, ...names.map(target));
  expect(result.output).not.toContain("create_empty_");
  expect(existsSync(join(repo, sourceDir))).toBe(false);
  expect(read(target("init.lua"))).toBe("target edit\n");
  expect(chezmoi("status").output).toContain("init.lua");
});

unixTest.each([
  ["merge-all", () => ["merge-all"]],
  ["merge-all with a path", (path: string) => ["merge-all", path]],
  ["merge", (path: string) => ["merge", path]],
])("%s merges ordinary files while several shared files are pending", (_, command) => {
  const ordinary = join(repo, "home/dot_ordinary");
  const deployed = join(temp, "ho me/.ordinary");
  write(ordinary, "source\n");
  expect(chezmoi("apply")).toMatchObject({ status: 0 });
  write(deployed, "target edit\n");
  write(raw("init.lua"), "pulled\n");
  write(raw("other.lua"), "pulled\n");
  expect(chezmoi(...command(deployed))).toMatchObject({ status: 0 });
  expect(read(ordinary)).toBe("saved by tool\n");
  expect(existsSync(join(repo, sourceDir))).toBe(false);
});

unixTest.each([
  ["a file", "init.lua"],
  ["only .keep", ".keep"],
])("a shared file can become an ordinary directory with %s", (_, name) => {
  write(raw("lua/example.lua"), "shared\n");
  write(raw("lua/stale.lua"), "shared\n");
  expect(chezmoi("apply")).toMatchObject({ status: 0 });
  rmSync(raw("lua"), { recursive: true });
  write(join(repo, sourceDir, "lua/example.lua", name), name === ".keep" ? "" : "ordinary\n");
  expect(chezmoi("apply", "--force")).toMatchObject({ status: 0 });
  expect(statSync(target("lua/example.lua")).isDirectory()).toBe(true);
  expect(existsSync(target("lua/stale.lua"))).toBe(false);
  expect(chezmoi("verify")).toMatchObject({ status: 0 });
});

unixTest("without the hook, chezmoi says how to install it", () => {
  rmSync(join(repo, "home/.shared-configs.json"));
  const config = join(temp, "config/chezmoi.toml");
  write(config, read(config).replace(/\[hooks[^]*/, ""));
  const result = chezmoi("status");
  expect(result.status).not.toBe(0);
  expect(result.output).toContain("run chezmoi init");
});

unixTest("edit and merge still open ordinary files beside the shared ones", () => {
  const ordinary = join(repo, sourceDir, "mine.lua");
  write(ordinary, "mine\n");
  expect(chezmoi("apply")).toMatchObject({ status: 0 });
  for (const command of ["edit", "merge"]) {
    write(ordinary, "mine\n");
    expect(chezmoi(command, target("mine.lua"))).toMatchObject({ status: 0 });
    expect(read(ordinary)).toBe("saved by tool\n");
  }
});

unixTest.each([
  ["create_empty_", "home/.shared-configs/nvim"],
  ["init.lua", "home/.shared-configs/nvim/init.lua"],
  ["private_executable_init.lua", "home/.shared-configs/nvim/init.lua"],
  ["init.lua.tmpl", "home/.shared-configs/nvim/init.lua"],
])("a leftover %s keeps its text and is reported with its raw file and a command", (name, rawName) => {
  const leftover = join(repo, sourceDir, name);
  write(leftover, "my text\n");
  const result = chezmoi("apply", "--force");
  expect(result.status).not.toBe(0);
  expect(result.output).toContain(`${join(repo, rawName)}\n`);
  expect(result.output).toContain(`rm '${leftover}'\n`);
  expect(result.output).not.toContain("    at ");
  expect(read(leftover)).toBe("my text\n");
  rmSync(leftover);
  expect(chezmoi("apply", "--force")).toMatchObject({ status: 0 });
});

unixTest("chezmoi before 2.68.0 stops before it can delete the source directory", () => {
  const config = join(temp, "config/chezmoi.toml");
  const original = read(config);
  const sources = () => readdirSync(repo, { recursive: true }).map(String).sort();
  const before = sources();
  for (const version of ["2.50.0", "2.67.1"]) {
    write(config, `${original}[data.chezmoi.version]\nversion = "${version}"\n`);
    for (const args of [["destroy", "--force", target(".")], ["apply", "--force"], ["status"]]) {
      const result = chezmoi(...args);
      expect(result.output).toContain("chezmoi 2.68.0 or later is required on Linux and macOS");
      expect(result.status).not.toBe(0);
      expect(sources()).toEqual(before);
    }
  }
});

// chezmoi before 2.68.0 deleted the whole source directory here.
unixTest.each(["init.lua", "lua", "."])("destroy and forget on shared %s leave the source tree intact", (name) => {
  write(raw("lua/a.lua"), "a\n");
  write(join(repo, "home/untracked-draft"), "draft\n");
  expect(chezmoi("apply")).toMatchObject({ status: 0 });
  const files = () => readdirSync(repo, { recursive: true }).map(String).sort();
  const before = files();
  for (const args of [["destroy", "--force"], ["destroy"], ["forget", "--force"]]) {
    expect(chezmoi(...args, target(name)).output).toContain("external");
    expect(files()).toEqual(before);
  }
  expect(read(target("lua/a.lua"))).toBe("a\n");
});

unixTest("a shared file can move to an ordinary source with attributes", () => {
  rmSync(raw("other.lua"));
  write(join(repo, sourceDir, "executable_other.lua"), "ordinary\n");
  expect(chezmoi("apply", "--force")).toMatchObject({ status: 0 });
  expect(read(target("other.lua"))).toBe("ordinary\n");
  if (!windows) expect(statSync(target("other.lua")).mode & 0o111).not.toBe(0);
});

unixTest("file names and bytes deploy unchanged", () => {
  const files: Record<string, Buffer> = {
    "blob.bin": Buffer.from([0, 255, 13, 10, 123, 123, 32, 10]),
    "crlf.txt": Buffer.from("a\r\nb\r\n"),
    "text.tmpl": Buffer.from("{{ not a template }}\n"),
    "b c#%é.sh": Buffer.from("spaces\n"),
    "empty": Buffer.alloc(0),
  };
  for (const [name, content] of Object.entries(files)) write(raw(name), content);
  expect(chezmoi("apply")).toMatchObject({ status: 0 });
  for (const [name, content] of Object.entries(files)) {
    expect(readFileSync(target(name)).equals(content)).toBe(true);
    if (!windows) expect(statSync(target(name)).mode & 0o111).toBe(0);
  }
});

test.skipIf(!windows)("Windows deploys through include templates, as before", () => {
  const files = { "crlf.txt": "a\r\nb\r\n", "lua/a b.lua": "nested\n", "text.tmpl": "{{ not a template }}\n", "executable_run.sh": "run\n" };
  for (const [name, content] of Object.entries(files)) write(raw(name), content);
  expect(chezmoi("apply")).toMatchObject({ status: 0 });
  for (const [name, content] of Object.entries(files)) {
    expect(read(join(repo, sourceDir, `${name}.tmpl`))).toBe(`{{- include ".shared-configs/nvim/${name}" -}}`);
    expect(read(target(name.replace("executable_", "")))).toBe(content);
  }
  expect(existsSync(join(repo, "home/.shared-configs.json"))).toBe(false);
  expect(existsSync(join(repo, "home/dot_config/nvim"))).toBe(false);
  expect(chezmoi("managed", "--include=externals").output.split("\n").filter(line => !line.includes("INFO:")).join("")).toBe("");
});
