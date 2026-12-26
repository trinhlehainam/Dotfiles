import { expect, test } from "bun:test";
import { execFileSync } from "node:child_process";
import { copyFileSync, mkdirSync, mkdtempSync, readdirSync, rmSync, statSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, posix, relative, resolve, sep } from "node:path";
import { resolveSourceStateRoot } from "./chezmoi-paths";
import { targetNameFor } from "./shared-externals";
import { tools } from "./tools.config";

const cwd = resolve(import.meta.dir, "..");
const sourceRoot = resolveSourceStateRoot(cwd);
const source = relative(cwd, sourceRoot).split(sep).join("/");
const wrapperRoots = tools.flatMap(({ targets }) =>
  Object.values(targets).map(({ wrapperRoot }) => posix.join(source, wrapperRoot)),
);

test("the deployment registry covers the shared tools and points to existing source directories", () => {
  const shared = readdirSync(resolve(sourceRoot, ".shared-configs"), { withFileTypes: true });
  const directories = shared.filter(entry => entry.isDirectory()).map(entry => entry.name);
  const registered = new Set(tools.map(tool => tool.source));
  expect(directories.filter(name => !registered.has(`.shared-configs/${name}`))).toEqual([]);
  const missing = [...registered].filter(path =>
    !statSync(resolve(sourceRoot, path), { throwIfNoEntry: false })?.isDirectory(),
  );
  expect(missing).toEqual([]);
});

// Windows reads attributes in these names, and removes empty files. Linux and macOS do neither.
test("shared files deploy under the same names and contents on every platform", () => {
  const shared = join(sourceRoot, ".shared-configs");
  const files = readdirSync(shared, { recursive: true, withFileTypes: true })
    .filter(entry => entry.isFile() && !entry.name.startsWith("."))
    .map(entry => relative(shared, join(entry.parentPath, entry.name)).split(sep).join("/"));
  expect(files.length).toBeGreaterThan(0);
  expect(files.filter(file => targetNameFor(`${file}.tmpl`) !== file)).toEqual([]);
  expect(files.filter(file => /(?:^|\/)\./.test(file))).toEqual([]);
  expect(files.filter(file => statSync(join(shared, file)).size === 0)).toEqual([]);
});

test("the Git index contains sources, never generated wrappers, the file list or the removal manifest", () => {
  const generated = [
    ...wrapperRoots.map(root => posix.join(root, "*.tmpl")),
    ...[".chezmoiremove", ".shared-configs.json"].map(name => posix.join(source, name)),
  ];
  const files = execFileSync("git", ["ls-files", "-z", "--", ...generated], { cwd });
  expect(files.toString().split("\0").filter(Boolean)).toEqual([]);
});

test("tracked Bun tests stay under the discovery root in bunfig.toml", () => {
  const tracked = execFileSync("git", ["ls-files", "-z"], { cwd, encoding: "utf8" }).split("\0");
  const testFile = /[._](?:test|spec)\.(?:[cm]?[jt]s|[jt]sx)$/;
  expect(tracked.filter(file => testFile.test(file) && !file.startsWith("scripts/"))).toEqual([]);
});

test("Git ignores generated wrappers and chezmoi deploys only the intended platform's files", () => {
  const temp = mkdtempSync(join(tmpdir(), "shared-tool-layout-"));
  const repo = join(temp, "repo");
  const dest = join(temp, "dest");
  const config = join(temp, "config.toml");
  const probe = "layout-probe.txt";
  try {
    mkdirSync(join(repo, source), { recursive: true });
    mkdirSync(dest);
    copyFileSync(join(cwd, ".gitignore"), join(repo, ".gitignore"));
    copyFileSync(join(cwd, ".chezmoiroot"), join(repo, ".chezmoiroot"));
    copyFileSync(join(sourceRoot, ".chezmoiignore"), join(repo, source, ".chezmoiignore"));
    execFileSync("git", ["init", "--quiet", "--template=", repo]);

    const wrappers = wrapperRoots.map(root => posix.join(root, probe + ".tmpl"));
    for (const wrapper of wrappers) {
      const file = join(repo, wrapper);
      mkdirSync(dirname(file), { recursive: true });
      writeFileSync(file, "shared content\n");
    }
    const visible = execFileSync("git", [
      "ls-files", "--others", "--exclude-per-directory=.gitignore", "--", ...wrappers,
    ], { cwd: repo, encoding: "utf8" });
    expect(visible).toBe("");

    for (const os of ["linux", "darwin", "windows"]) {
      writeFileSync(config, `[data.chezmoi]\nos = "${os}"\n`);
      const managed = execFileSync("chezmoi", [
        "--config", config, "--source", repo, "--destination", dest,
        "--cache", join(temp, "cache"), "--persistent-state", join(temp, "state.boltdb"),
        "managed", "--include=files",
      ], { encoding: "utf8" });
      const platform = os === "windows" ? "windows" : "unix";
      const expected = tools.map(tool => posix.join(tool.targets[platform].targetPrefix, probe));
      const paths = managed.trim().split(/\r?\n/).filter(Boolean).map(path => path.split(sep).join("/"));
      expect(paths.sort()).toEqual(expected.sort());
    }
  } finally {
    rmSync(temp, { recursive: true, force: true });
  }
});
