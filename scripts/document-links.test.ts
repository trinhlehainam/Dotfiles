import { expect, test } from "bun:test";
import { execFileSync } from "node:child_process";
import { existsSync, readFileSync } from "node:fs";
import { basename, dirname, resolve } from "node:path";

test("local document links and Claude instruction imports resolve", () => {
  const cwd = resolve(import.meta.dir, "..");
  const paths = execFileSync("git", [
    "ls-files", "-coz", "--exclude-standard", "--", "*.md", "*.mdc",
  ], { cwd }).toString().split("\0").filter(Boolean);
  const broken: string[] = [];
  for (const path of paths) {
    const file = resolve(cwd, path);
    if (!existsSync(file)) continue; // Local runs can include unstaged deletions.
    const body = readFileSync(file, "utf8").replace(/^`{3,}[^\n]*\n[\s\S]*?^`{3,}\s*$/gm, "");
    const links = [...body.matchAll(/\]\((?:<([^>]+)>|([^\s)]+))(?:\s+"[^"]*")?\)/g)]
      .map(match => match[1] ?? match[2]!);
    if (basename(path) === "CLAUDE.md") {
      for (const match of body.matchAll(/^@([^\s]+\.md)$/gm)) links.push(match[1]!);
    }
    for (const link of links) {
      if (/^(?:[a-z][\w+.-]*:|\/\/|#)/i.test(link)) continue;
      const target = decodeURIComponent(link.split("#")[0]!);
      if (!existsSync(resolve(dirname(file), target))) broken.push(`${path} → ${link}`);
    }
  }
  expect(broken).toEqual([]);
});
