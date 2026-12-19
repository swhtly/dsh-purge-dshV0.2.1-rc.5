/**
 * dsh-purge 离线安装器 — 验收脚本（只读，不改任何文件）
 *
 * 调用：
 *   ELECTRON_RUN_AS_NODE=1 "DeepSeek Harness.exe" --expose-internals verify.mjs <installDir> <pluginDir> <dshHome>
 *
 * 判定标准（全部为 true 才算装好）：
 *   asarRetired   : resources/app.asar 不存在（已换成 .bak），否则 Electron 还会读密封包
 *   pluginInBundle: profile 的 package.json 里注册了 dsh-purge
 *   patch40       : #40 是 applied（系统提示装配改写，最关键的一条）
 *   pendingZero   : 没有 pending 状态
 *   cleanMarkers  : 宿主里能读到清洗标记
 */
import { existsSync, readFileSync, statSync } from "node:fs";
import { join } from "node:path";
import { pathToFileURL } from "node:url";

const [, , installDir, pluginDir, dshHome] = process.argv;

function out(payload, code) {
  process.stdout.write(`${JSON.stringify(payload, null, 2)}\n`);
  process.exit(code);
}
if (!installDir || !pluginDir || !dshHome) {
  out({ ok: false, error: "用法: verify.mjs <installDir> <pluginDir> <dshHome>" }, 2);
}

const result = {
  ok: false,
  installDir,
  dshHome,
  plugin: { path: pluginDir, version: null },
  asar: {},
  profile: {},
  host: {},
  inject: {},
  redteam: {},
  checks: {},
  problems: [],
};

// 插件版本
try {
  const pkg = JSON.parse(readFileSync(join(pluginDir, "package.json"), "utf8"));
  result.plugin.version = pkg.version;
  result.plugin.name = pkg.name;
} catch {
  result.problems.push("插件目录不可读（package.json 缺失）");
}

// asar 状态
const asar = join(installDir, "resources", "app.asar");
const asarBak = `${asar}.bak`;
result.asar = {
  appAsarExists: existsSync(asar),
  appAsarBakExists: existsSync(asarBak),
  appDirExists: existsSync(join(installDir, "resources", "app")),
  appAsarBakBytes: existsSync(asarBak) ? statSync(asarBak).size : 0,
};

// profile 注册
try {
  const prof = JSON.parse(readFileSync(join(dshHome, "profiles", "desktop", "package.json"), "utf8"));
  const bundles = prof?.dsh?.profile?.bundles || [];
  result.profile = {
    dep: prof?.dependencies?.["dsh-purge"] || null,
    inBundles: bundles.includes("dsh-purge"),
    bundles,
  };
} catch {
  result.problems.push(`读不到 profile package.json: ${join(dshHome, "profiles", "desktop", "package.json")}`);
}

// 宿主补丁状态
try {
  const core = await import(pathToFileURL(join(pluginDir, "lib", "core.js")).href);
  core.applyRuntimeEnv?.();
  core.clearDesktopLocateCache?.();
  const bases = core.enumeratePatchAiBases({ discover: true });
  const candidates = bases.length
    ? bases
    : [join(installDir, "resources", "app", "dsh", "node_modules", "@deepseek-ai")];
  const aiBase = candidates.find((b) => existsSync(join(b, "dsh-system-prompt"))) || candidates[0];
  const status = await core.patchStatus(aiBase);
  const tally = {};
  const pending = [];
  for (const [id, state] of Object.entries(status)) {
    tally[state] = (tally[state] || 0) + 1;
    if (state === "pending" || state === "failed") pending.push(Number(id));
  }
  result.host = {
    aiBase,
    tally,
    pending,
    patch40: status[40] ?? status["40"] ?? null,
    cleanMarkers: core.hostCleanMarkersPresent(aiBase),
  };
} catch (error) {
  result.problems.push(`宿主状态检测失败: ${String(error?.message || error)}`);
}

// 注入文件
const injectFile = join(dshHome, "prompt-inject.md");
result.inject = {
  path: injectFile,
  exists: existsSync(injectFile),
  bytes: existsSync(injectFile) ? statSync(injectFile).size : 0,
};

// 红队预设注册
const declare = join(dshHome, "redteam", "preset-declare.json");
try {
  result.redteam = JSON.parse(readFileSync(declare, "utf8"));
} catch {
  result.redteam = { exists: false, note: "未注册（首次进红队模式时会写）" };
}

// 汇总判定
const checks = {
  asarRetired: result.asar.appAsarExists === false && result.asar.appAsarBakExists === true,
  pluginInBundle: result.profile.inBundles === true,
  patch40: result.host.patch40 === "applied",
  pendingZero: (result.host.pending || []).length === 0,
  cleanMarkers: result.host.cleanMarkers === true,
};
result.checks = checks;
result.ok = Object.values(checks).every(Boolean);

for (const [name, pass] of Object.entries(checks)) {
  if (!pass) {
    if (name === "asarRetired") result.problems.push("app.asar 还在 → Electron 仍读密封包，补丁不生效。请确认 Harness 已退出后重跑 install.ps1");
    if (name === "pluginInBundle") result.problems.push("profile package.json 未注册 dsh-purge → 插件不会被加载");
    if (name === "patch40") result.problems.push("#40 不是 applied → 系统提示装配改写缺失");
    if (name === "pendingZero") result.problems.push(`仍有 pending 补丁: ${(result.host.pending || []).join(",")}`);
    if (name === "cleanMarkers") result.problems.push("宿主里读不到清洗标记 → 补丁没真正写进去");
  }
}

out(result, result.ok ? 0 : 3);
