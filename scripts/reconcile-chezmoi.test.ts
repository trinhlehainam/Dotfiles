import { afterEach, beforeEach, expect, test } from "bun:test";
import { spawnSync } from "node:child_process";
import {
  chmodSync, copyFileSync, cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, statSync, writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";

// Runs real chezmoi commands through the hook, with every chezmoi path inside a temporary directory.
const cwd = resolve(import.meta.dir, "..");
const windows = process.platform === "win32";
const targetRoot = windows ? "AppData/Local/nvim" : ".config/nvim";
const copyRoot = windows ? "home/AppData/Local/nvim" : "home/dot_config/nvim";
let temp: string;
let repo: string;

const raw = (name: string) => join(repo, "home/.shared-configs/nvim", name);
const copy = (name: string) => join(repo, copyRoot, name);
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

/** An editor or merge tool that writes `content` to the file given as its last argument. */
function writerCommand(content: string): string {
  const script = join(temp, "writer.ts");
  writeFileSync(script, `require("node:fs").writeFileSync(process.argv.at(-1), ${JSON.stringify(content)});`);
  return script;
}

function expectStopped(result: { output: string; status: number | null }, name = "init.lua"): void {
  expect(result.output).toContain(`${copyRoot}/${name} `);
  expect(result.output).toContain(`raw file: home/.shared-configs/nvim/${name}`);
  expect(result.status).not.toBe(0);
}

beforeEach(() => {
  temp = mkdtempSync(join(tmpdir(), "reconcile-chezmoi-"));
  repo = join(temp, "repo");
  mkdirSync(join(temp, "home"));
  cpSync(join(cwd, "scripts"), join(repo, "scripts"), { recursive: true });
  for (const name of [".chezmoiroot", ".gitignore", "home/.chezmoiignore"]) {
    mkdirSync(dirname(join(repo, name)), { recursive: true });
    copyFileSync(join(cwd, name), join(repo, name));
  }
  write(join(repo, "home/.shared-configs/yazi/yazi.toml"), "");
  write(raw("init.lua"), "original\n");
  write(join(temp, "config/chezmoi.toml"), [
    `sourceDir = ${JSON.stringify(repo)}`,
    "[edit]", `command = ${JSON.stringify(process.execPath)}`, `args = [${JSON.stringify(join(temp, "writer.ts"))}]`,
    "[merge]", `command = ${JSON.stringify(process.execPath)}`,
    `args = [${JSON.stringify(join(temp, "writer.ts"))}, "{{ .Destination }}", "{{ .Target }}", "{{ .Source }}"]`,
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
  expect(chezmoi("apply").status).toBe(0);
  expect(read(target("init.lua"))).toBe("raw edit\n");
  expect(read(target("lua/a.lua"))).toBe("a\n");

  rmSync(raw("lua"), { recursive: true });
  expect(chezmoi("apply", "--force").status).toBe(0);
  expect(existsSync(target("lua/a.lua"))).toBe(false);
  expect(chezmoi("status").status).toBe(0);
});

for (const [command, ...options] of [["re-add"], ["add", "--force"], ["merge"]] as [string, ...string[]][]) {
  for (const rawEdited of [false, true]) {
    test(`an edit that ${command} saves to a copy survives ${rawEdited ? "with" : "without"} a raw edit`, () => {
      write(target("init.lua"), "target edit\n");
      writerCommand("target edit\n");
      expect(chezmoi(command, ...options, target("init.lua"))).toMatchObject({ status: 0 });
      expect(read(copy("init.lua"))).toBe("target edit\n");
      if (rawEdited) write(raw("init.lua"), "raw edit\n");

      expectStopped(chezmoi("apply", "--force"));
      expect(read(copy("init.lua"))).toBe("target edit\n");
      expect(read(target("init.lua"))).toBe("target edit\n");

      copyFileSync(copy("init.lua"), raw("init.lua"));
      expect(chezmoi("apply", "--force").status).toBe(0);
      expect(read(target("init.lua"))).toBe("target edit\n");
    });
  }
}

test("an edit made with chezmoi edit survives, with and without --apply", () => {
  writerCommand("edited\n");
  expect(chezmoi("edit", target("init.lua")).status).toBe(0);
  expectStopped(chezmoi("status"));
  expect(read(copy("init.lua"))).toBe("edited\n");

  rmSync(copy("init.lua"));
  expectStopped(chezmoi("edit", "--apply", target("init.lua")));
  expect(read(copy("init.lua"))).toBe("edited\n");
  expect(read(target("init.lua"))).toBe("original\n");
});

test("names, permissions and bytes deploy as they did through include templates", () => {
  const blob = Buffer.from([0, 255, 13, 10, 123, 123, 32, 10]);
  write(raw("blob.bin"), blob);
  write(raw("crlf.txt"), "a\r\nb\r\n");
  write(raw("text.tmpl"), "{{ not a template }}\n");
  write(raw("note.literal"), "literal\n");
  write(raw("dot_hidden"), "hidden\n");
  write(raw("private_executable_tool.sh"), "tool\n");
  write(raw("plain.sh"), "plain\n");
  chmodSync(raw("plain.sh"), 0o755);
  expect(chezmoi("apply")).toMatchObject({ status: 0 });

  expect(readFileSync(target("blob.bin")).equals(blob)).toBe(true);
  expect(read(target("crlf.txt"))).toBe("a\r\nb\r\n");
  expect(read(target("text.tmpl"))).toBe("{{ not a template }}\n");
  expect(read(target("note"))).toBe("literal\n");
  expect(read(target(".hidden"))).toBe("hidden\n");
  if (!windows) {
    expect(statSync(target("tool.sh")).mode & 0o777).toBe(0o700);
    expect(statSync(target("plain.sh")).mode & 0o111).toBe(0);
  }
});

test.skipIf(windows)("re-add after chmod +x stops instead of dropping either file", () => {
  chmodSync(target("init.lua"), 0o755);
  expect(chezmoi("re-add").status).toBe(0);
  const result = chezmoi("status");
  expect(result.output).toContain(`${copyRoot}/executable_init.lua was not generated`);
  expect(result.status).not.toBe(0);
});
