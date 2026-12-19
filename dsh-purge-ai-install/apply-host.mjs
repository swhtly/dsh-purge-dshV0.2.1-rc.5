/**
 * dsh-purge 离线安装器 — 宿主侧动作脚本（由 install.ps1 调用，不要手工双击）
 *
 * 调用方式（Electron 以 Node 模式运行本文件）：
 *   ELECTRON_RUN_AS_NODE=1 "DeepSeek Harness.exe" --expose-internals apply-host.mjs <installDir> <pluginDir> <hostPatchFile>
 *
 * 做的事（等价于面板「应用」，但去掉了会弹崩溃框的进程自杀式重启）：
 *   1. 定位宿主插件根 resources/app/dsh/node_modules/@deepseek-ai
 *      —— 如果还在读密封的 app.asar，先解开到 resources/app
 *   2. 应用 66+ 条宿主补丁（提示词身份剥离、系统提示装配改写等）
 *   3. 补 #40：新版引擎在匹配区插了一行 requiredContexts，插件的正则匹配不上会 skipped，
 *      这里用随包附带的预修文件直接覆盖
 *   4. 校验清洗标记真的写进宿主
 *   5. 把 app.asar 改名为 app.asar.bak，让 Electron 下次启动读 resources/app
 *
 * 全程不结束任何进程、不重启、不弹窗。app.asar 换名失败通常是因为 Harness 还在运行。
 */
import { copyFileSync, existsSync, renameSync, statSync } from "node:fs";
import { join } from "node:path";
import { pathToFileURL } from "node:url";

const [, , installDir, pluginDir, hostPatchFile] = process.argv;

function log(msg) {
  process.stdout.write(`[host] ${msg}\n`);
}
function done(payload, code) {
  process.stdout.write("\n----- RESULT -----\n");
  process.stdout.write(`${JSON.stringify(payload, null, 2)}\n`);
  process.exit(code);
}

if (!installDir || !pluginDir) {
  done({ ok: false, stage: "args", error: "用法: apply-host.mjs <installDir> <pluginDir> [hostPatchFile]" }, 2);
}

const coreFile = join(pluginDir, "lib", "core.js");
if (!existsSync(coreFile)) {
  done({ ok: false, stage: "args", error: `插件不完整，缺 ${coreFile}` }, 2);
}

log(`安装目录: ${installDir}`);
log(`插件目录: ${pluginDir}`);

let core;
try {
  core = await import(pathToFileURL(coreFile).href);
} catch (error) {
  done({ ok: false, stage: "import", error: String(error?.message || error) }, 2);
}

try {
  core.applyRuntimeEnv?.();
  core.clearDesktopLocateCache?.();
} catch {
  /* 非致命 */
}

// 1. 定位宿主插件根（必要时解包 app.asar）
//    注意：app.asar 已被改名为 .bak 时（重复安装 / 已是解包模式），插件自带的
//    resolveOfficialAiBase() 会返回 null，必须自己兜底枚举，否则第二次安装必失败。
const conventional = join(installDir, "resources", "app", "dsh", "node_modules", "@deepseek-ai");
let aiBase = null;
let extracted = false;
try {
  const located = await core.resolveOfficialAiBase(conventional, { forApply: true });
  aiBase = located?.aiBase || null;
  extracted = located?.extracted === true;
} catch (error) {
  done({ ok: false, stage: "extract", error: String(error?.message || error) }, 2);
}
if (!aiBase) {
  try {
    const bases = core.enumeratePatchAiBases({ discover: true }) || [];
    aiBase = bases.find((b) => existsSync(join(b, "dsh-system-prompt"))) || null;
  } catch {
    /* 落到下面的常规路径 */
  }
}
if (!aiBase && existsSync(join(conventional, "dsh-system-prompt"))) aiBase = conventional;
if (!aiBase) {
  done({ ok: false, stage: "extract", error: "解包后仍找不到宿主插件根（@deepseek-ai），多半是 app.asar 结构变了" }, 2);
}
log(`宿主插件根: ${aiBase}${extracted ? "（本次刚解包）" : ""}`);

// 2. 应用补丁
let multi = null;
try {
  multi = await core.applyPatchesAllHosts(core.ALL_PATCHES, { preserveClientBundles: false, forApply: true });
} catch (error) {
  done({ ok: false, stage: "apply", aiBase, error: String(error?.message || error) }, 2);
}
const hosts = (multi?.hosts || []).map((h) => h.aiBase);
log(`写入宿主 ${hosts.length} 个: ${hosts.join(", ") || aiBase}`);

try {
  await core.patchAllShims();
} catch (error) {
  log(`shim 警告（非致命）: ${String(error?.message || error)}`);
}
try {
  core.silenceCmdFlash((multi?.hosts?.[0] || {}).aiBase || aiBase);
} catch {
  /* 非致命 */
}

// 3. #40 兜底：新版引擎让插件的正则匹配不上，会 skipped；用预修文件覆盖
let status = await core.patchStatus(aiBase);
const id40 = status[40] ?? status["40"];
let patch40 = id40;
if (id40 !== "applied" && hostPatchFile && existsSync(hostPatchFile)) {
  const target = join(aiBase, "dsh-system-prompt", "lib", "index.js");
  try {
    copyFileSync(hostPatchFile, target);
    status = await core.patchStatus(aiBase);
    patch40 = status[40] ?? status["40"];
    log(`#40 原状态 ${id40}，已用预修文件覆盖 → ${patch40}`);
  } catch (error) {
    log(`#40 覆盖失败: ${String(error?.message || error)}`);
  }
} else {
  log(`#40 状态: ${id40}（无需覆盖）`);
}

// 4. 校验清洗标记
let clean = false;
try {
  clean = core.hostCleanMarkersPresent(aiBase);
} catch {
  clean = false;
}
log(`清洗标记: ${clean}`);

// 5. 换掉 app.asar（Harness 必须已退出，否则 EBUSY/USED_BY_OTHER_PROCESS）
const asar = join(installDir, "resources", "app.asar");
const asarBak = `${asar}.bak`;
let asarMoved = false;
let asarError = "";
if (existsSync(asar)) {
  try {
    const size = statSync(asar).size;
    if (existsSync(asarBak)) {
      asarMoved = true; // 已有 .bak，说明之前换过；保留现场不动
      log("app.asar.bak 已存在，跳过改名");
    } else {
      renameSync(asar, asarBak);
      asarMoved = true;
      log(`app.asar → app.asar.bak（${size} 字节）`);
    }
  } catch (error) {
    asarError = String(error?.message || error);
    log(`app.asar 改名失败: ${asarError}`);
  }
} else {
  asarMoved = true;
  log("app.asar 已不存在（已处于解包模式）");
}

const tally = {};
for (const state of Object.values(status || {})) {
  tally[state] = (tally[state] || 0) + 1;
}

const ok = clean === true && asarMoved === true;
done(
  {
    ok,
    aiBase,
    hosts,
    extracted,
    patch40,
    cleanMarkers: clean,
    asarMoved,
    asarError: asarError || undefined,
    tally,
  },
  ok ? 0 : 3,
);
