import Foundation

/// The global skill locations of common AI coding tools.
///
/// The registry intentionally only covers machine-wide (home) locations, not
/// per-project `.claude/skills`-style folders inside a repository.
public enum SkillProviderRegistry {
    public static func providers(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> [SkillProviderDefinition] {
        let configHome = environment["XDG_CONFIG_HOME"]
            .flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            ?? home.appending(path: ".config")
        let claudeHome = environment["CLAUDE_CONFIG_DIR"]
            .flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            ?? home.appending(path: ".claude")
        let codexHome = environment["CODEX_HOME"]
            .flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            ?? home.appending(path: ".codex")
        let vibeHome = environment["VIBE_HOME"]
            .flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            ?? home.appending(path: ".vibe")
        let hermesHome = environment["HERMES_HOME"]
            .flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            ?? home.appending(path: ".hermes")
        let autohandHome = environment["AUTOHAND_HOME"]
            .flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            ?? home.appending(path: ".autohand")

        // Shared `.agents/skills` is listed once under "Agent Skills" instead of
        // repeating under every tool that reads it (Amp, Cline, Warp, Zed...).
        return [
            provider("claude-code", "Claude Code", [
                root(claudeHome, "skills/synced", .synced),
                root(claudeHome, "skills"),
            ], configFiles: [
                config(claudeHome, "settings.json", "Settings"),
                config(claudeHome, "settings.local.json", "Local settings"),
            ], projectSources: [
                .claudeProjects(claudeHome.appending(path: "projects")),
            ]),
            provider("codex", "OpenAI Codex", [
                root(codexHome, "skills"),
                root(codexHome, "skills/.system", .builtIn),
            ], configFiles: [
                config(codexHome, "config.toml", "Config"),
            ], projectSources: [
                .codexSessions(codexHome.appending(path: "sessions")),
            ]),
            provider("cursor", "Cursor", [
                root(home, ".cursor/skills"),
                root(home, ".cursor/skills-cursor", .builtIn),
            ], configFiles: [
                config(home, ".cursor/mcp.json", "MCP"),
                config(home, ".cursor/argv.json", "Editor args"),
            ], projectSources: [
                .encodedDirectories(home.appending(path: ".cursor/projects")),
            ]),
            provider("gemini-cli", "Gemini CLI", [
                root(home, ".gemini/skills"),
            ], configFiles: [
                config(home, ".gemini/config/config.json", "Config"),
                config(home, ".gemini/config/mcp_config.json", "MCP"),
            ], projectSources: [
                .geminiProjects(home.appending(path: ".gemini/config/projects")),
            ]),
            provider("antigravity", "Antigravity", [
                root(home, ".gemini/antigravity/skills"),
                root(home, ".gemini/antigravity/builtin/skills", .builtIn),
                root(home, ".gemini/antigravity/builtin/contrib/skills", .builtIn),
            ], configFiles: [
                config(home, ".gemini/antigravity/mcp_config.json", "MCP"),
            ]),
            provider("antigravity-cli", "Antigravity CLI", [
                root(home, ".gemini/antigravity-cli/skills"),
            ]),
            provider("opencode", "OpenCode", [
                root(configHome, "opencode/skills"),
            ], configFiles: [
                config(configHome, "opencode/opencode.jsonc", "Config"),
                config(configHome, "opencode/opencode.json", "Config (JSON)"),
            ]),
            provider("github-copilot", "GitHub Copilot", [
                root(home, ".copilot/skills"),
            ], configFiles: [
                config(home, ".copilot/config.json", "Config"),
            ]),
            provider("windsurf", "Windsurf", [
                root(home, ".codeium/windsurf/skills"),
            ], configFiles: [
                config(home, ".codeium/windsurf/mcp_config.json", "MCP"),
            ]),
            provider("cline", "Cline", [
                root(home, ".cline/skills"),
            ]),
            provider("roo", "Roo Code", [
                root(home, ".roo/skills"),
            ]),
            provider("kilocode", "Kilo Code", [
                root(home, ".kilocode/skills"),
            ]),
            provider("amp", "Amp", [
                root(configHome, "agents/skills"),
            ]),
            provider("continue", "Continue", [
                root(home, ".continue/skills"),
            ], configFiles: [
                config(home, ".continue/config.json", "Config"),
                config(home, ".continue/config.yaml", "Config (YAML)"),
            ]),
            provider("qwen", "Qwen Code", [
                root(home, ".qwen/skills"),
            ], configFiles: [
                config(home, ".qwen/settings.json", "Settings"),
            ]),
            provider("goose", "Goose", [
                root(configHome, "goose/skills"),
            ], configFiles: [
                config(configHome, "goose/config.yaml", "Config"),
            ]),
            provider("junie", "Junie", [
                root(home, ".junie/skills"),
            ]),
            provider("kiro", "Kiro", [
                root(home, ".kiro/skills"),
            ]),
            provider("trae", "Trae", [
                root(home, ".trae/skills"),
            ]),
            provider("trae-cn", "Trae CN", [
                root(home, ".trae-cn/skills"),
            ]),
            provider("vibe", "Mistral Vibe", [
                root(vibeHome, "skills"),
            ]),
            provider("openhands", "OpenHands", [
                root(home, ".openhands/skills"),
            ]),
            provider("droid", "Droid", [
                root(home, ".factory/skills"),
            ]),
            provider("neovate", "Neovate", [
                root(home, ".neovate/skills"),
            ]),
            provider("pochi", "Pochi", [
                root(home, ".pochi/skills"),
            ]),
            provider("tabnine", "Tabnine", [
                root(home, ".tabnine/agent/skills"),
            ]),
            provider("zencoder", "Zencoder", [
                root(home, ".zencoder/skills"),
            ]),
            provider("devin", "Devin", [
                root(configHome, "devin/skills"),
            ]),
            provider("pi", "Pi", [
                root(home, ".pi/agent/skills"),
            ]),
            provider("qoder", "Qoder", [
                root(home, ".qoder/skills"),
            ]),
            provider("qoder-cn", "Qoder CN", [
                root(home, ".qoder-cn/skills"),
            ]),
            provider("crush", "Crush", [
                root(configHome, "crush/skills"),
            ]),
            provider("mux", "Mux", [
                root(home, ".mux/skills"),
            ]),
            provider("aider-desk", "AiderDesk", [
                root(home, ".aider-desk/skills"),
            ]),
            provider("augment", "Augment", [
                root(home, ".augment/skills"),
            ]),
            provider("codebuddy", "CodeBuddy", [
                root(home, ".codebuddy/skills"),
            ]),
            provider("command-code", "Command Code", [
                root(home, ".commandcode/skills"),
            ]),
            provider("cortex", "Cortex Code", [
                root(home, ".snowflake/cortex/skills"),
            ]),
            provider("firebender", "Firebender", [
                root(home, ".firebender/skills"),
            ]),
            provider("forge", "ForgeCode", [
                root(home, ".forge/skills"),
            ]),
            provider("hermes", "Hermes Agent", [
                root(hermesHome, "skills"),
            ]),
            provider("iflow", "iFlow CLI", [
                root(home, ".iflow/skills"),
            ]),
            provider("jazz", "Jazz", [
                root(home, ".jazz/skills"),
            ]),
            provider("kode", "Kode", [
                root(home, ".kode/skills"),
            ]),
            provider("lingma", "Lingma", [
                root(home, ".lingma/skills"),
            ]),
            provider("mcpjam", "MCPJam", [
                root(home, ".mcpjam/skills"),
            ]),
            provider("moxby", "Moxby", [
                root(home, ".moxby/skills"),
            ]),
            provider("ona", "Ona", [
                root(home, ".ona/skills"),
            ]),
            provider("reasonix", "Reasonix", [
                root(home, ".reasonix/skills"),
            ]),
            provider("rovodev", "Rovo Dev", [
                root(home, ".rovodev/skills"),
            ]),
            provider("terramind", "Terramind", [
                root(home, ".terramind/skills"),
            ]),
            provider("tinycloud", "Tinycloud", [
                root(home, ".tinycloud/skills"),
            ]),
            provider("zcode", "ZCode", [
                root(home, ".zcode/skills"),
            ]),
            provider("autohand", "Autohand Code", [
                root(autohandHome, "skills"),
            ]),
            provider("bob", "IBM Bob", [
                root(home, ".bob/skills"),
            ]),
            provider("codemaker", "Codemaker", [
                root(home, ".codemaker/skills"),
            ]),
            provider("codestudio", "Code Studio", [
                root(home, ".codestudio/skills"),
            ]),
            provider("codearts", "CodeArts Agent", [
                root(home, ".codeartsdoer/skills"),
            ]),
            provider("astrbot", "AstrBot", [
                root(home, ".astrbot/data/skills"),
            ]),
            provider("deepagents", "Deep Agents", [
                root(home, ".deepagents/agent/skills"),
            ]),
            provider("openclaw", "OpenClaw", [
                root(home, ".openclaw/skills"),
                root(home, ".clawdbot/skills"),
                root(home, ".moltbot/skills"),
            ]),
            provider("agents", "Agent Skills", [
                root(home, ".agents/skills", .shared),
            ]),
        ]
    }

    /// Roots a person can create new skills in (everything writable).
    public static func editableRoots(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> [(provider: SkillProviderDefinition, root: SkillRootDefinition)] {
        var seen = Set<String>()
        var result: [(SkillProviderDefinition, SkillRootDefinition)] = []

        for provider in providers(home: home, environment: environment) {
            for root in provider.roots where root.kind == .user || root.kind == .shared {
                guard seen.insert(root.url.standardizedFileURL.path).inserted else { continue }
                result.append((provider, root))
            }
        }

        return result
    }

    private static func provider(
        _ id: String,
        _ name: String,
        _ roots: [SkillRootDefinition],
        configFiles: [ProviderConfigFile] = [],
        projectSources: [ProviderProjectSource] = []
    ) -> SkillProviderDefinition {
        SkillProviderDefinition(
            id: id,
            name: name,
            roots: roots,
            configFiles: configFiles,
            projectSources: projectSources
        )
    }

    private static func config(
        _ base: URL,
        _ relative: String,
        _ title: String
    ) -> ProviderConfigFile {
        ProviderConfigFile(title: title, url: base.appending(path: relative))
    }

    private static func root(
        _ base: URL,
        _ relative: String,
        _ kind: SkillRootKind = .user
    ) -> SkillRootDefinition {
        SkillRootDefinition(url: base.appending(path: relative), kind: kind)
    }
}
