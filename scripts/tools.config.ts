export type PlatformTarget = {
  /** relative target path, POSIX-style (e.g. `".config/nvim"`). */
  targetPrefix: string;
};

export type ToolConfig = {
  /** unique tool identifier (e.g. `"nvim"`). */
  name: string;
  /** raw source directory, relative to `sourceStateRoot` (e.g. `".shared-configs/nvim"`). */
  source: string;
  targets: Record<"unix" | "windows", PlatformTarget>;
};

const nvim: ToolConfig = {
  name: "nvim",
  source: ".shared-configs/nvim",
  targets: {
    unix: {
      targetPrefix: ".config/nvim",
    },
    windows: {
      targetPrefix: "AppData/Local/nvim",
    },
  },
};

const yazi: ToolConfig = {
  name: "yazi",
  source: ".shared-configs/yazi",
  targets: {
    unix: {
      targetPrefix: ".config/yazi",
    },
    windows: {
      targetPrefix: "AppData/Roaming/yazi/config",
    },
  },
};

export const tools: ToolConfig[] = [nvim, yazi];

export function validateToolRegistry(toolList: ToolConfig[]): void {
  const names = new Set<string>();
  const sources = new Set<string>();
  const targetPrefixes = new Set<string>();

  for (const tool of toolList) {
    if (names.has(tool.name)) {
      throw new Error(`duplicate tool name: ${tool.name}`);
    }
    names.add(tool.name);

    if (sources.has(tool.source)) {
      throw new Error(`duplicate tool source: ${tool.source}`);
    }
    sources.add(tool.source);

    for (const [platform, target] of Object.entries(tool.targets)) {
      const prefixKey = `${platform}:${target.targetPrefix}`;
      if (targetPrefixes.has(prefixKey)) {
        throw new Error(`duplicate target prefix for ${platform}: ${target.targetPrefix}`);
      }
      targetPrefixes.add(prefixKey);
    }
  }
}