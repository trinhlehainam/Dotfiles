import { expect, test } from "bun:test";
import { execFileSync } from "node:child_process";
import { existsSync, readFileSync } from "node:fs";
import { posix, resolve } from "node:path";

function brokenLinks(file: string, markdown: string, paths: Set<string>): string[] {
  const links: string[] = [];
  Bun.markdown.render(markdown, {
    link(_label, { href }) { links.push(href); return " "; },
    image(_label, { src }) { links.push(src); return " "; },
    codespan: () => " ",
    paragraph(text) {
      if (posix.basename(file) === "CLAUDE.md") {
        for (const match of text.matchAll(/^@([^\s]+\.md)$/gm)) links.push(match[1]!);
      }
      return "";
    },
  });

  return links.filter(link => {
    const path = link.split(/[?#]/, 1)[0]!;
    if (!path || /^(?:[a-z][\w+.-]*:|\/\/)/i.test(path)) return false;
    try {
      const decoded = decodeURIComponent(path);
      const target = decoded.startsWith("/")
        ? posix.normalize(decoded.slice(1))
        : posix.join(posix.dirname(file), decoded);
      return !paths.has(target.replace(/\/$/, "") || ".");
    } catch (error) {
      if (error instanceof URIError) return true;
      throw error;
    }
  });
}

test("local Markdown links and Claude imports point to tracked files or directories", () => {
  const cwd = resolve(import.meta.dir, "..");
  const files = execFileSync("git", ["ls-files", "-z"], { cwd }).toString().split("\0")
    .filter(file => file && existsSync(resolve(cwd, file)));
  const paths = new Set(["."]);
  for (const file of files) {
    let path = file;
    while (!paths.has(path)) {
      paths.add(path);
      path = posix.dirname(path);
    }
  }
  const broken = files.filter(file => /\.mdc?$/i.test(file)).flatMap(file =>
    brokenLinks(file, readFileSync(resolve(cwd, file), "utf8"), paths)
      .map(link => `${file} → ${link}`),
  );
  expect(broken).toEqual([]);
});

test("checks real links, images and imports while ignoring Markdown code examples", () => {
  const markdown = [
    "`[inline](literal.md)`", "", "    [indented](literal.md)", "",
    "~~~~", "[tilde](literal.md)", "@literal.md", "~~~~", "",
    "````", "```", "[nested](literal.md)", "```", "````", "",
    "[@label](missing.md) ![image][asset] [ok](some%20file.md?plain=1#example)",
    "[folder](/docs/) [external](https://example.org) [anchor](#local) [bad encoding](bad%xx)",
    "", "[asset]: absent.png", "", "`@inline.md`", "", "@AGENTS.md", "@missing-import.md",
  ].join("\n");
  const paths = new Set([".", "docs", "docs/some file.md", "docs/AGENTS.md"]);
  expect(brokenLinks("docs/CLAUDE.md", markdown, paths)).toEqual([
    "missing.md", "absent.png", "bad%xx", "missing-import.md",
  ]);
});
