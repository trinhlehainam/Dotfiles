import { afterEach, beforeEach, expect, test } from "bun:test";
import { spawnSync } from "node:child_process";
import {
  copyFileSync, cpSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";

// Runs real chezmoi commands through the hook, with every chezmoi path inside a temporary directory.
const cwd = resolve(import.meta.dir, "..");
const windows = process.platform === "win32";
const targetRoot = windows ? "AppData/Local/nvim" : ".config/nvim";
const sourceDir = windows ? "home/AppData/Local/nvim" : "home/dot_config/nvim";
let temp: string;
let repo: string;

const raw = (name: string) => join(repo, "home/.shared-configs/nvim", name);
const target = (name: string) => join(temp, "home", targetRoot, name);
const read = (path: string) => readFileSync(path, "utf8");

function write(path: string, content: string | Buffer): void {
  mkdirSync(dirname(path), { recursive: true });
  writeFileSync(path, content);
}

function chezmoi(...args: string[]): { output: string; status: number | null } {
  const home = join(temp, "home");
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
  temp = mkdtempSync(join(tmpdir(), "reconcile-chezmoi-"));
  // Spaces and non-ASCII characters must survive in the generated URLs.
  repo = join(temp, "répo #1 100%");
  mkdirSync(join(temp, "home"));
  cpSync(join(cwd, "scripts"), join(repo, "scripts"), { recursive: true });
  for (const name of [".chezmoiroot", ".chezmoiversion", ".gitignore", "home/.chezmoiignore", "home/.chezmoiexternal.json.tmpl"]) {
    mkdirSync(dirname(join(repo, name)), { recursive: true });
    copyFileSync(join(cwd, name), join(repo, name));
  }
  write(join(repo, "home/.shared-configs/yazi/yazi.toml"), "");
  write(raw("init.lua"), "original\n");
  write(raw("other.lua"), "original\n");
  write(join(temp, "config/chezmoi.toml"), [
    `sourceDir = ${JSON.stringify(repo)}`,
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

test("a raw file can become a directory and back", () => {
  rmSync(raw("other.lua"));
  write(raw("other.lua/a"), "a\n");
  expect(chezmoi("apply", "--force")).toMatchObject({ status: 0 });
  expect(read(target("other.lua/a"))).toBe("a\n");

  rmSync(raw("other.lua"), { recursive: true });
  write(raw("other.lua"), "file\n");
  expect(chezmoi("apply", "--force")).toMatchObject({ status: 0 });
  expect(read(target("other.lua"))).toBe("file\n");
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

test("a file added beside the shared ones is visible to Git and survives the hook", () => {
  expect(spawnSync("git", ["init", "--quiet", "--template=", repo]).status).toBe(0);
  write(target("lua/mine.lua"), "mine\n");
  expect(chezmoi("add", target("lua/mine.lua"))).toMatchObject({ status: 0 });
  expect(chezmoi("apply")).toMatchObject({ status: 0 });
  const visible = spawnSync("git", ["ls-files", "--others", "--exclude-standard"], { cwd: repo, encoding: "utf8" });
  expect(visible.stdout.split("\n")).toContain(`${sourceDir}/lua/mine.lua`);
  expect(read(join(repo, sourceDir, "lua/mine.lua"))).toBe("mine\n");
});

test("adding a shared file stops with both sources named and loses neither", () => {
  write(target("init.lua"), "target edit\n");
  expect(chezmoi("add", "--force", target("init.lua"))).toMatchObject({ status: 0 });
  const result = chezmoi("apply", "--force");
  expect(result.status).not.toBe(0);
  expect(result.output).toContain("inconsistent state");
  expect(result.output).toContain(".shared-configs/nvim/init.lua");
  expect(read(join(repo, sourceDir, "init.lua"))).toBe("target edit\n");
  expect(read(target("init.lua"))).toBe("target edit\n");

  rmSync(join(repo, sourceDir, "init.lua"));
  expect(chezmoi("apply", "--force")).toMatchObject({ status: 0 });
  expect(read(target("init.lua"))).toBe("original\n");
});

// chezmoi before 2.68.0 deleted the whole source directory here.
test.each(["init.lua", "lua", "."])("destroy and forget on shared %s leave the source tree intact", (name) => {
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

test("a shared file can move to an ordinary source with attributes", () => {
  rmSync(raw("other.lua"));
  write(join(repo, sourceDir, "executable_other.lua"), "ordinary\n");
  expect(chezmoi("apply", "--force")).toMatchObject({ status: 0 });
  expect(read(target("other.lua"))).toBe("ordinary\n");
  if (!windows) expect(statSync(target("other.lua")).mode & 0o111).not.toBe(0);
});

test("a stray create_empty_ file stops chezmoi until it is deleted", () => {
  const stray = join(repo, sourceDir, "create_empty_");
  write(stray, "merged\n");
  const result = chezmoi("apply");
  expect(result.output).toContain("create_empty_");
  expect(result.status).not.toBe(0);
  rmSync(stray);
  expect(chezmoi("apply")).toMatchObject({ status: 0 });
});

test("file names and bytes deploy unchanged", () => {
  const files: Record<string, Buffer> = {
    "blob.bin": Buffer.from([0, 255, 13, 10, 123, 123, 32, 10]),
    "crlf.txt": Buffer.from("a\r\nb\r\n"),
    "text.tmpl": Buffer.from("{{ not a template }}\n"),
    "note.literal": Buffer.from("literal\n"),
    "dot_a": Buffer.from("dot\n"),
    "executable_b c#%é.sh": Buffer.from("spaces\n"),
    "empty": Buffer.alloc(0),
  };
  for (const [name, content] of Object.entries(files)) write(raw(name), content);
  expect(chezmoi("apply")).toMatchObject({ status: 0 });
  for (const [name, content] of Object.entries(files)) {
    expect(readFileSync(target(name)).equals(content)).toBe(true);
    if (!windows) expect(statSync(target(name)).mode & 0o111).toBe(0);
  }
});
