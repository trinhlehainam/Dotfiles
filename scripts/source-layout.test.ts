import { expect, test } from "bun:test";
import { execFileSync } from "node:child_process";
import { readdirSync, statSync } from "node:fs";
import { resolve, relative, posix, sep } from "node:path";
import { resolveSourceStateRoot } from "./chezmoi-paths";
import { tools } from "./tools.config";

const cwd = resolve(import.meta.dir, "..");
const sourceRoot = resolveSourceStateRoot(cwd);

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

test("the Git index contains sources, never generated wrappers or the removal manifest", () => {
  const source = relative(cwd, sourceRoot).split(sep).join("/");
  const generated = tools.flatMap(({ targets }) =>
    Object.values(targets).map(({ wrapperRoot }) => posix.join(source, wrapperRoot)),
  );
  generated.push(posix.join(source, ".chezmoiremove"));
  const files = execFileSync("git", ["ls-files", "-z", "--", ...generated], { cwd });
  expect(files.toString().split("\0").filter(Boolean)).toEqual([]);
});
