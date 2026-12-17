/**
 * Clue-style modal leader menu extension for Pi.
 *
 * Wraps configured Pi plugin modules through a Proxy so their shortcuts (and
 * optionally commands) can be consolidated under one or more clue-style
 * floating menus (inspired by mini.clue / which-key) without shortcut clashes.
 *
 * Configuration lives in `<agent-dir>/clue-menu.json`.
 * For each wrapped npm package, set `"extensions": []` on its entry in
 * `<agent-dir>/settings.json` so Pi still manages installs/updates while this
 * extension loads it through the Proxy.
 */

import { existsSync, readFileSync, statSync } from "node:fs";
import { dirname, isAbsolute, join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import type {
	ExtensionAPI,
	ExtensionCommandContext,
	ExtensionContext,
} from "@earendil-works/pi-coding-agent";
import {
	decodePrintableKey,
	matchesKey,
	truncateToWidth,
	visibleWidth,
} from "@earendil-works/pi-tui";

type OverlayAnchor =
	| "center"
	| "top-left"
	| "top-right"
	| "bottom-left"
	| "bottom-right"
	| "top-center"
	| "bottom-center"
	| "left-center"
	| "right-center";

interface SourceConfig {
	id: string;
	/** npm package name under `<agent-dir>/npm/node_modules/<pkg>` (resolves via package.json `pi.extensions`). */
	package?: string;
	/** Explicit module path (absolute or relative to `<agent-dir>`). Overrides `package` when set. */
	module?: string;
	/** Intercept `pi.registerShortcut()` calls instead of registering them globally. Default: true. */
	interceptShortcuts?: boolean;
	/** Keep `pi.registerCommand()` slash commands registered globally as well. Default: true. */
	keepCommands?: boolean;
}

interface MenuItemConfig {
	key: string;
	label?: string;
	description?: string;
	source?: string;
	/** Match a captured shortcut by key (e.g. "ctrl+shift+w") or description substring. */
	shortcut?: string;
	/** Match a captured slash command by name (without leading "/"). */
	command?: string;
	/** Optional args string passed when invoking a captured command. */
	args?: string;
	/** Automatically append any unmapped shortcuts captured from these source IDs into this submenu. */
	autoIncludeSources?: string[];
	/** Child items for a nested clue submenu. */
	items?: MenuItemConfig[];
}

interface MenuConfig {
	id: string;
	title: string;
	shortcut?: string;
	command?: string;
	anchor?: OverlayAnchor;
	/** Automatically append any unmapped shortcuts captured from these source IDs. */
	autoIncludeSources?: string[];
	items: MenuItemConfig[];
}

interface ClueConfig {
	sources?: SourceConfig[];
	menus?: MenuConfig[];
}

type ShortcutHandler = (ctx: ExtensionContext) => void | Promise<void>;
type CommandHandler = (args: string, ctx: ExtensionCommandContext) => void | Promise<void>;

interface CapturedShortcut {
	sourceId: string;
	shortcut: string;
	description: string;
	handler: ShortcutHandler;
}

interface CapturedCommand {
	sourceId: string;
	name: string;
	description: string;
	handler: CommandHandler;
}

interface CapturedSource {
	id: string;
	shortcuts: CapturedShortcut[];
	commands: Map<string, CapturedCommand>;
}

interface ResolvedActionItem {
	kind: "action";
	key: string;
	label: string;
	description: string;
	run: (ctx: ExtensionContext) => Promise<void>;
}

interface ResolvedSubmenuItem {
	kind: "submenu";
	key: string;
	label: string;
	description: string;
	items: ResolvedMenuItem[];
}

type ResolvedMenuItem = ResolvedActionItem | ResolvedSubmenuItem;

const AUTO_KEYS = "abcdefghijklmnopqrstuvwxyz1234567890";

function getAgentDir(): string {
	if (process.env.PI_CODING_AGENT_DIR) {
		return resolve(process.env.PI_CODING_AGENT_DIR);
	}
	return dirname(dirname(fileURLToPath(import.meta.url)));
}

function readClueConfig(agentDir: string): ClueConfig | undefined {
	const configPath = join(agentDir, "clue-menu.json");
	if (!existsSync(configPath)) return undefined;
	const raw = readFileSync(configPath, "utf-8");
	return JSON.parse(raw) as ClueConfig;
}

function resolveEntryFile(candidate: string): string | undefined {
	if (!existsSync(candidate)) return undefined;
	const stat = statSync(candidate);
	if (stat.isFile()) return candidate;
	if (stat.isDirectory()) {
		for (const indexName of ["index.js", "index.mjs", "index.ts"]) {
			const nested = join(candidate, indexName);
			if (existsSync(nested) && statSync(nested).isFile()) return nested;
		}
	}
	return undefined;
}

function resolveSourceModulePath(agentDir: string, source: SourceConfig): string | undefined {
	if (source.module) {
		const rawPath = isAbsolute(source.module) ? source.module : resolve(agentDir, source.module);
		return resolveEntryFile(rawPath);
	}

	if (source.package) {
		const pkgRoot = join(agentDir, "npm", "node_modules", source.package);
		const pkgJsonPath = join(pkgRoot, "package.json");
		if (!existsSync(pkgJsonPath)) return undefined;
		const pkg = JSON.parse(readFileSync(pkgJsonPath, "utf-8")) as {
			main?: string;
			pi?: { extensions?: string[] };
		};

		const candidates: string[] = [];
		if (Array.isArray(pkg.pi?.extensions)) {
			for (const entry of pkg.pi.extensions) {
				if (typeof entry === "string" && !entry.startsWith("!") && !entry.includes("*")) {
					candidates.push(resolve(pkgRoot, entry));
				}
			}
		}
		if (typeof pkg.main === "string") {
			candidates.push(resolve(pkgRoot, pkg.main));
		}
		candidates.push(join(pkgRoot, "dist"), join(pkgRoot, "extensions"));

		for (const candidate of candidates) {
			const resolved = resolveEntryFile(candidate);
			if (resolved) return resolved;
		}
	}

	return undefined;
}

function createCapturingProxy(
	pi: ExtensionAPI,
	source: SourceConfig,
	bucket: CapturedSource,
): ExtensionAPI {
	const interceptShortcuts = source.interceptShortcuts !== false;
	const keepCommands = source.keepCommands !== false;

	return new Proxy(pi, {
		get(target, prop) {
			if (prop === "registerShortcut") {
				return (shortcut: string, options: { description?: string; handler: ShortcutHandler }) => {
					bucket.shortcuts.push({
						sourceId: source.id,
						shortcut,
						description: options?.description ?? shortcut,
						handler: options.handler,
					});
					if (!interceptShortcuts) {
						return target.registerShortcut(shortcut as Parameters<ExtensionAPI["registerShortcut"]>[0], options);
					}
				};
			}

			if (prop === "registerCommand") {
				return (name: string, options: { description?: string; handler: CommandHandler }) => {
					bucket.commands.set(name, {
						sourceId: source.id,
						name,
						description: options?.description ?? `/${name}`,
						handler: options.handler,
					});
					if (keepCommands) {
						return target.registerCommand(name, options);
					}
				};
			}

			const value = Reflect.get(target, prop, target);
			return typeof value === "function" ? value.bind(target) : value;
		},
	});
}

function findShortcut(
	sources: Map<string, CapturedSource>,
	matcher: string,
	sourceId?: string,
): CapturedShortcut | undefined {
	const needle = matcher.trim().toLowerCase();
	const pool = sourceId
		? (sources.get(sourceId)?.shortcuts ?? [])
		: [...sources.values()].flatMap((s) => s.shortcuts);

	return (
		pool.find((s) => s.shortcut.toLowerCase() === needle) ??
		pool.find((s) => s.description.toLowerCase() === needle) ??
		pool.find((s) => s.description.toLowerCase().includes(needle))
	);
}

function findCommand(
	sources: Map<string, CapturedSource>,
	name: string,
	sourceId?: string,
): CapturedCommand | undefined {
	const clean = name.replace(/^\//, "");
	if (sourceId) {
		return sources.get(sourceId)?.commands.get(clean);
	}
	for (const source of sources.values()) {
		const cmd = source.commands.get(clean);
		if (cmd) return cmd;
	}
	return undefined;
}

function resolveMenuItems(
	items: MenuItemConfig[],
	sources: Map<string, CapturedSource>,
	matchedShortcuts: Set<CapturedShortcut>,
): ResolvedMenuItem[] {
	const resolved: ResolvedMenuItem[] = [];

	for (const item of items) {
		if (Array.isArray(item.items) && item.items.length > 0) {
			const explicitChildren = resolveMenuItems(item.items, sources, matchedShortcuts);
			const children = appendUnmappedShortcuts(
				explicitChildren,
				item.autoIncludeSources,
				sources,
				matchedShortcuts,
			);
			if (children.length > 0) {
				resolved.push({
					kind: "submenu",
					key: item.key,
					label: item.label ?? item.key,
					description: item.description ?? `+${children.length} actions`,
					items: children,
				});
			}
			continue;
		}

		if (item.shortcut) {
			const found = findShortcut(sources, item.shortcut, item.source);
			if (!found) continue;
			matchedShortcuts.add(found);
			resolved.push({
				kind: "action",
				key: item.key,
				label: item.label ?? found.description,
				description: item.description ?? found.description,
				run: async (ctx) => {
					await found.handler(ctx);
				},
			});
			continue;
		}

		if (item.command) {
			const found = findCommand(sources, item.command, item.source);
			if (!found) continue;
			const args = item.args ?? "";
			resolved.push({
				kind: "action",
				key: item.key,
				label: item.label ?? `/${found.name}`,
				description: item.description ?? found.description,
				run: async (ctx) => {
					await found.handler(args, ctx as ExtensionCommandContext);
				},
			});
		}
	}

	return resolved;
}

function appendUnmappedShortcuts(
	items: ResolvedMenuItem[],
	sourceIds: string[] | undefined,
	sources: Map<string, CapturedSource>,
	matchedShortcuts: Set<CapturedShortcut>,
): ResolvedMenuItem[] {
	if (!sourceIds || sourceIds.length === 0) return items;

	const usedKeys = new Set(items.map((item) => item.key.toLowerCase()));
	const result = [...items];

	for (const sourceId of sourceIds) {
		const bucket = sources.get(sourceId);
		if (!bucket) continue;
		for (const sc of bucket.shortcuts) {
			if (matchedShortcuts.has(sc)) continue;
			const nextKey = [...AUTO_KEYS].find((ch) => !usedKeys.has(ch));
			if (!nextKey) break;
			usedKeys.add(nextKey);
			result.push({
				kind: "action",
				key: nextKey,
				label: sc.description,
				description: sc.shortcut,
				run: async (ctx) => {
					await sc.handler(ctx);
				},
			});
		}
	}

	return result;
}

interface MenuFrame {
	title: string;
	items: ResolvedMenuItem[];
	selectedIndex: number;
}

function computeOverlayWidth(title: string, hint: string | undefined, items: ResolvedMenuItem[]): number {
	let widest = Math.max(46, visibleWidth(title) + (hint ? visibleWidth(hint) + 3 : 0) + 6);

	const visit = (breadcrumb: string, list: ResolvedMenuItem[]) => {
		widest = Math.max(widest, visibleWidth(breadcrumb) + 8);
		for (const item of list) {
			const labelWidth = visibleWidth(item.label) + (item.kind === "submenu" ? 2 : 0);
			const descWidth = item.description ? visibleWidth(item.description) + 3 : 0;
			const rowWidth = 2 + visibleWidth(item.key) + 3 + labelWidth + descWidth + 4;
			widest = Math.max(widest, rowWidth);
			if (item.kind === "submenu") {
				visit(`${breadcrumb} › ${item.label}`, item.items);
			}
		}
	};

	visit(title, items);
	return Math.max(44, Math.min(72, widest));
}

async function openClueMenu(
	ctx: ExtensionContext,
	menu: MenuConfig,
	items: ResolvedMenuItem[],
): Promise<void> {
	if (items.length === 0) {
		ctx.ui.notify(`Clue menu "${menu.title}" has no available actions`, "warning");
		return;
	}

	if (ctx.mode !== "tui") {
		const options = items.map((item) => `[${item.key}] ${item.label} — ${item.description}`);
		const picked = await ctx.ui.select(menu.title, options);
		if (!picked) return;
		const index = options.indexOf(picked);
		const chosen = items[index];
		if (chosen?.kind === "action") {
			await chosen.run(ctx);
		}
		return;
	}

	const preferredWidth = computeOverlayWidth(menu.title, menu.shortcut, items);

	const selectedAction = await ctx.ui.custom<ResolvedActionItem | undefined>(
		(tui, theme, keybindings, done) => {
			const stack: MenuFrame[] = [{ title: menu.title, items, selectedIndex: 0 }];
			let cachedWidth: number | undefined;
			let cachedLines: string[] | undefined;

			const invalidate = () => {
				cachedWidth = undefined;
				cachedLines = undefined;
			};

			const currentFrame = () => stack[stack.length - 1]!;

			return {
				render(width: number): string[] {
					if (cachedLines && cachedWidth === width) return cachedLines;
					cachedWidth = width;

					const frame = currentFrame();
					const innerWidth = Math.max(20, width - 2);
					const lines: string[] = [];

					const padRight = (text: string, target: number) => {
						const truncated = truncateToWidth(text, target);
						const pad = Math.max(0, target - visibleWidth(truncated));
						return truncated + " ".repeat(pad);
					};

					const row = (content: string) =>
						theme.fg("border", "│") + padRight(content, innerWidth) + theme.fg("border", "│");

					// Top border with title / breadcrumb and trigger hint
					const breadcrumb = stack.map((f) => f.title).join(" › ");
					const badge = stack.length === 1 && menu.shortcut ? ` (${menu.shortcut})` : "";
					const titleText = ` ${theme.fg("accent", breadcrumb)}${theme.fg("dim", badge)} `;
					const truncatedTitle = truncateToWidth(titleText, Math.max(0, innerWidth - 2));
					const rightRuleLen = Math.max(1, innerWidth - 1 - visibleWidth(truncatedTitle));
					lines.push(
						theme.fg("border", "╭─") +
							truncatedTitle +
							theme.fg("border", `${"─".repeat(rightRuleLen)}╮`),
					);

					// Compute column alignment for labels
					const maxLabelWidth = Math.min(
						Math.floor(innerWidth * 0.5),
						frame.items.reduce(
							(m, item) => Math.max(m, visibleWidth(item.label) + (item.kind === "submenu" ? 2 : 0)),
							0,
						),
					);

					for (let i = 0; i < frame.items.length; i++) {
						const item = frame.items[i]!;
						const isSelected = i === frame.selectedIndex;
						const pointer = isSelected ? theme.fg("accent", "▸") : " ";
						const keyStyled = theme.style(item.key, { fg: "accent", bold: true });
						const suffix = item.kind === "submenu" ? " ▸" : "";
						const rawLabel = truncateToWidth(item.label + suffix, maxLabelWidth);
						const labelPad = " ".repeat(Math.max(0, maxLabelWidth - visibleWidth(rawLabel)));
						const labelStyled = isSelected
							? theme.style(rawLabel, { fg: "accent", bold: true })
							: theme.fg("text", rawLabel);

						const leftPart = ` ${pointer} ${keyStyled}  ${labelStyled}${labelPad}`;
						const remaining = Math.max(0, innerWidth - visibleWidth(leftPart) - 3);
						const descPart =
							remaining > 2 && item.description
								? `  ${theme.fg("muted", truncateToWidth(item.description, remaining))}`
								: "";

						lines.push(row(leftPart + descPart));
					}

					lines.push(row(""));
					const footerHint =
						stack.length > 1
							? " key run · ⌫ back · ↑↓/enter · esc close"
							: " key run · ↑↓/enter · esc close";
					lines.push(row(theme.fg("dim", footerHint)));
					lines.push(theme.fg("border", `╰${"─".repeat(innerWidth)}╯`));

					cachedLines = lines;
					return lines;
				},

				handleInput(data: string): void {
					const frame = currentFrame();

					if (matchesKey(data, "escape") || keybindings.matches(data, "tui.select.cancel")) {
						done(undefined);
						return;
					}

					if (matchesKey(data, "backspace") && stack.length > 1) {
						stack.pop();
						invalidate();
						tui.requestRender();
						return;
					}

					if (keybindings.matches(data, "tui.select.up") || matchesKey(data, "up")) {
						frame.selectedIndex = (frame.selectedIndex - 1 + frame.items.length) % frame.items.length;
						invalidate();
						tui.requestRender();
						return;
					}

					if (keybindings.matches(data, "tui.select.down") || matchesKey(data, "down")) {
						frame.selectedIndex = (frame.selectedIndex + 1) % frame.items.length;
						invalidate();
						tui.requestRender();
						return;
					}

					if (keybindings.matches(data, "tui.select.confirm") || matchesKey(data, "return")) {
						const item = frame.items[frame.selectedIndex];
						if (!item) return;
						if (item.kind === "submenu") {
							stack.push({ title: item.label, items: item.items, selectedIndex: 0 });
							invalidate();
							tui.requestRender();
						} else {
							done(item);
						}
						return;
					}

					const printable =
						decodePrintableKey(data) ??
						(data.length === 1 && data.charCodeAt(0) >= 32 ? data : undefined);
					if (printable !== undefined) {
						const match =
							frame.items.find((item) => item.key === printable) ??
							frame.items.find((item) => item.key.toLowerCase() === printable.toLowerCase());
						if (!match) return;
						if (match.kind === "submenu") {
							stack.push({ title: match.label, items: match.items, selectedIndex: 0 });
							invalidate();
							tui.requestRender();
						} else {
							done(match);
						}
					}
				},

				invalidate,
			};
		},
		{
			overlay: true,
			overlayOptions: {
				anchor: menu.anchor ?? "bottom-right",
				width: preferredWidth,
				margin: { top: 1, right: 2, bottom: 2, left: 2 },
			},
			blocked: { kind: "question", message: menu.title },
		},
	);

	if (selectedAction) {
		await selectedAction.run(ctx);
	}
}

export default async function (pi: ExtensionAPI) {
	const agentDir = getAgentDir();
	let config: ClueConfig | undefined;

	try {
		config = readClueConfig(agentDir);
	} catch (error) {
		const message = error instanceof Error ? error.message : String(error);
		console.error(`[clue-menu] Failed to parse clue-menu.json: ${message}`);
		return;
	}

	if (!config) return;

	const capturedSources = new Map<string, CapturedSource>();

	for (const source of config.sources ?? []) {
		const modulePath = resolveSourceModulePath(agentDir, source);
		if (!modulePath) {
			console.error(`[clue-menu] Could not resolve module for source "${source.id}"`);
			continue;
		}

		const bucket: CapturedSource = {
			id: source.id,
			shortcuts: [],
			commands: new Map(),
		};
		capturedSources.set(source.id, bucket);

		try {
			const loaded = (await import(pathToFileURL(modulePath).href)) as {
				default?: (api: ExtensionAPI) => void | Promise<void>;
			};
			if (typeof loaded.default !== "function") {
				console.error(`[clue-menu] Source "${source.id}" has no default extension export`);
				continue;
			}
			const proxyPi = createCapturingProxy(pi, source, bucket);
			await loaded.default(proxyPi);
		} catch (error) {
			const message = error instanceof Error ? error.message : String(error);
			console.error(`[clue-menu] Failed to load source "${source.id}": ${message}`);
		}
	}

	for (const menu of config.menus ?? []) {
		const matchedShortcuts = new Set<CapturedShortcut>();
		const explicitItems = resolveMenuItems(menu.items ?? [], capturedSources, matchedShortcuts);
		const items = appendUnmappedShortcuts(
			explicitItems,
			menu.autoIncludeSources,
			capturedSources,
			matchedShortcuts,
		);

		if (menu.shortcut) {
			pi.registerShortcut(menu.shortcut as Parameters<ExtensionAPI["registerShortcut"]>[0], {
				description: `${menu.title} menu`,
				handler: async (ctx) => {
					await openClueMenu(ctx, menu, items);
				},
			});
		}

		if (menu.command) {
			pi.registerCommand(menu.command, {
				description: `Open ${menu.title} clue menu`,
				handler: async (_args, ctx) => {
					await openClueMenu(ctx, menu, items);
				},
			});
		}
	}
}
