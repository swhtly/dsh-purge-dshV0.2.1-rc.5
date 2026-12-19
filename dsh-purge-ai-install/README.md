# dsh-purge 离线安装包（DeepSeek Harness / Windows）

一个自包含目录：**任何 AI 拿到这个文件夹，执行一条命令，就能把 dsh-purge 1.1.71 装进 DeepSeek Harness，并且不踩已经踩过的坑。**

---

## For an AI agent (English TL;DR)

This folder installs a **pre-fixed** `dsh-purge@1.1.71` into a DeepSeek Harness (dsh) profile on Windows.

```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

Do **not** use the plugin's in-app "应用 / Apply" button — it kills the app, pops a fake crash dialog, and leaves `app.asar` un-renamed (see `docs/踩坑记录.md`). This installer performs the same host patching headlessly and finishes the `app.asar` swap deterministically.

Verify afterwards: `powershell -ExecutionPolicy Bypass -File .\install.ps1` prints a JSON block; all five `checks.*` must be `true` (or run `verify.mjs` alone, see below). Exit code `0` = OK, `3` = needs attention, `4` = Harness still running.

Paths that matter: `payload/plugin/dsh-purge-1.1.71-fixed.tgz` is what gets installed. `payload/original/dsh-purge-1.1.71-official.tgz` is the untouched upstream package — **reference only, the installer never reads it**. Never swap the official one into the fixed slot; the installer will reject it (it still contains `{{cwd}}` and `toolFilter`, which crash dsh 0.2.1-rc.5).

---

## 这个目录里有什么

```
dsh-purge-ai-install/
├── install.ps1                 ← 主入口：装插件 + 打宿主补丁 + 换 asar + 验收
├── verify.mjs                  ← 只读验收脚本（install.ps1 会调用，也可单独跑）
├── apply-host.mjs              ← 宿主侧动作（解包/打补丁/#40 兜底/换 asar）
├── README.md                   ← 本文件
├── docs/
│   ├── 踩坑记录.md              ← 今晚踩过的 6 个坑与判据，出问题时先看它
│   └── 修复差异.md              ← 修复包 vs 官方原版的逐行 diff（4 个文件）
└── payload/
    ├── plugin/
    │   └── dsh-purge-1.1.71-fixed.tgz   ← 预修复插件包（4 处已改，见下）
    ├── original/
    │   └── dsh-purge-1.1.71-official.tgz ← 官方原版，未改一字，仅供对照/回退，安装器不读
    ├── host-patch/
    │   └── dsh-system-prompt-index.js.patched  ← 手工修好的宿主文件（#40 兜底用）
    └── user/
        └── prompt-inject.md               ← 原机器上的人设注入文件（可选安装）
```

**关于 `payload/original/`**：安装器**从不读它**，纯对照用。`dsh-purge-1.1.71-official.tgz` 与作者原包 md5 一致（`3649323e1e1d6fbdfdab9f113e1d63ca`），用于：

- 核对修复包到底改了什么 —— `docs/修复差异.md` 就是这两份包的 diff
- 修复版出问题时可退回原版（原版会踩 `{{cwd}}` 和 `toolFilter` 两个坑，但文件本身是作者原样）
- 作者发新版时可对比看是否已自行修好

注意：这份原版是 GNU tar 打的，`docs/` 里两个中文文件名在 Windows 上解压会报 `Invalid empty pathname`（不影响代码文件）。对照时只解那 4 个文件即可，命令见 `docs/修复差异.md`。

**预修复包改了什么**（相对官方 1.1.71，只动 4 个文件）：

| 文件 | 改动 | 不改会怎样 |
|---|---|---|
| `lib/identity.js` | `CWD_ONLY_SUFFIX` 去掉 `{{cwd}}` | 一发消息就"处理失败"：`unknown prompt variable "{{cwd}}"` |
| `lib/core.js` | 两处 `ALLOW_EXEC_*` 去掉 `{{cwd}}` | 同上 |
| `cordis.patch.yml` | bundle 层 `personaSuffix` 去掉 `{{cwd}}` | 同上（重启后又被写回去） |
| `presets/redteam/agent.cordis.yml` | 删掉 `toolFilter` 整块，保留 `maxDepth: 1` | 红队模式"加载失败"：`toolFilter is no longer supported` |

另外 `skills/redteam/unauth-exploit.md` **不在修复包里**：该文件会被 Windows Defender 拦截（本机 ThreatID `2147891541`，每次解压都被打掉，读不了/被隔离），原版 tgz 里有它在安装后必然缺失，导致 `preset-declare.json` 报 `read-failed`。剔除后技能为 22 篇，红队预设照常注册（本机已实测 `ok:true`）。

> 注意：原版 tgz 里**是含**这个文件的（115 个文件），本机的原版目录只有 114 个 —— 差的这一个就是被 Defender 删掉的，不是作者打包漏了。`payload/original/` 里那份原版仍完整含它。

---

## 前置条件

1. Windows 10 1803+（需要 `tar.exe`）
2. 已安装并**至少启动过一次** DeepSeek Harness（这样 `~/.dsh/profiles/desktop` 才存在）
3. 安装前**完全退出** Harness（脚本会检测；加 `-StopApp` 可让脚本强杀）
4. 不要求装 Node —— 脚本借用 Harness 自带的 Electron 以 Node 模式执行

## 怎么装

```powershell
# 标准：自动探测 DSH_HOME 与安装目录
powershell -ExecutionPolicy Bypass -File .\install.ps1

# 指定路径（装在别处 / 多个 profile 时）
powershell -ExecutionPolicy Bypass -File .\install.ps1 -DshHome "D:\dsh" -InstallDir "D:\Apps\DeepSeek Harness"

# Harness 还开着，懒得手动关
powershell -ExecutionPolicy Bypass -File .\install.ps1 -StopApp

# 连人设注入文件一起装（会备份已有的 prompt-inject.md）
powershell -ExecutionPolicy Bypass -File .\install.ps1 -WithPersona

# 只装插件，不动宿主（插件能加载，但"清洗"不生效）
powershell -ExecutionPolicy Bypass -File .\install.ps1 -SkipHostPatch
```

脚本是**幂等**的：重复跑不会坏，会先备份 profile 的 `package.json` / `cordis.patch.yml` 到 `~/.dsh/_install-backup-<时间戳>/`。

## 换一台电脑装（跨机器部署）

整个目录 2.1 MB，**自包含**，拷过去就能用。但有一条硬性前提。

### 硬性前提：目标机器必须是同一个宿主版本

`payload\host-patch\dsh-system-prompt-index.js.patched` 是**整文件替换**，来自由这台机器的 `0.2.1-rc.5` 宿主源码改出来的。换到别的版本上覆盖，会把那份源码改坏。

`install.ps1` 现在会自己校验，不匹配直接拒绝安装并给出三条出路。

**先在目标机器上查版本**：

```powershell
(Get-Item "$env:LOCALAPPDATA\Programs\DeepSeek Harness\DeepSeek Harness.exe").VersionInfo.FileVersion
```

期望输出：`0.2.1-rc.5`。注意用 `FileVersion`，`ProductVersion` 只给到 `0.2.1.0`，不够精确。

### 目标机器上的步骤

1. **装好 DeepSeek Harness 并至少启动一次** —— 这一步是为了让它创建 `~\.dsh\profiles\desktop`，脚本没有 profile 会直接退出。`-InstallDir` 能指定安装在别处的情况，但 `~\.dsh` 必须先存在。
2. **完全退出 Harness**（托盘也要退）。
3. **把整个 `dsh-purge-ai-install` 目录拷到目标机器**（U 盘、网盘、微信都行）。不要只拷 `payload\plugin\*.tgz` —— 那只装了插件，宿主补丁和验收脚本都没了。也不要把它放进 Harness 的安装目录里。
4. **在该目录里执行**：

```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

5. **从开始菜单启动 Harness**，新会话敲 `/purge status` 验证。

### 全新机器（密封 asar）与已装过的区别

| 目标机器状态 | 脚本行为 | 耗时 |
|---|---|---|
| 已有 `resources\app`（之前解包过） | 直接用，跳过解包 | 约 10 秒 |
| 只有 `app.asar`（全新安装） | 调插件自带逻辑解包 456 MB → 再打补丁 → 把 asar 改名 `.bak` | 1~3 分钟 |

**注意**：密封模式下的解包路径是**本包里唯一没有实机验证过的一环**（本机当时是通过插件自己的「应用」按钮完成解包的）。如果目标机器卡在 `[host] 宿主插件根` 之后没有下文，或报 `解包后仍找不到宿主插件根`，把输出发出来 —— 这是解包环节，不影响插件已装好的事实。

### 版本不一致怎么办

脚本给的第三条路是"重建 host-patch"。具体做法：

1. 在目标机器上先跑 `-SkipHostPatch`，让插件装上去（宿主不动，清洗不生效，但不会损坏任何东西）：
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\install.ps1 -SkipHostPatch
   ```
2. 把目标机器的这个文件复制出来，作为新的对比基准：
   ```
   <安装目录>\resources\app\dsh\node_modules\@deepseek-ai\dsh-system-prompt\lib\index.js
   ```
3. 按新版源码重新补 #40（要改的那段在 `assemble` 方法里，搜 `system-prompt/assemble`），或者干脆等作者发新版插件。
4. 覆盖 `payload\host-patch\dsh-system-prompt-index.js.patched`，同时把 `install.ps1` 里的 `$ExpectedHostVersion` 改成新版本号。

**省事的替代方案**：把目标机器直接装成 `0.2.1-rc.5`（与本机同版），一切照旧。

## 怎么确认装好了

脚本最后会自动跑验收并打印 JSON。五项全 `true` 才算成功：

| 检查项 | 含义 | 不过怎么办 |
|---|---|---|
| `asarRetired` | `app.asar` 已改名成 `.bak`，Electron 会读解包目录 | Harness 没退干净 → 关掉重跑 |
| `pluginInBundle` | profile `package.json` 的 `bundles` 里有 `dsh-purge` | 重跑脚本 |
| `patch40` | 系统提示装配改写已应用（最关键的一条） | 检查 `payload/host-patch` 文件是否被删 |
| `pendingZero` | 没有 pending / failed 补丁 | 看输出里的 id，对照 `docs/踩坑记录.md` |
| `cleanMarkers` | 宿主里能读到清洗标记 | 补丁没真写进去，重跑 |

单独跑验收：

```powershell
$exe = "$env:LOCALAPPDATA\Programs\DeepSeek Harness\DeepSeek Harness.exe"
$env:ELECTRON_RUN_AS_NODE = "1"
& $exe --expose-internals .\verify.mjs "$env:LOCALAPPDATA\Programs\DeepSeek Harness" "$env:USERPROFILE\.dsh\profiles\desktop\node_modules\dsh-purge" "$env:USERPROFILE\.dsh"
```

## 装完还要做两件事

1. **手动从开始菜单/桌面启动 Harness。**
   别用命令行后台起 GUI —— 在受限环境里会得到一个"单进程、35MB、无窗口、不跑启动流程"的假象，看起来像装坏了，其实是环境限制（这一点我在本机验证过：asar 模式与解包模式表现完全一致）。
2. 在**新会话**里敲 `/purge status`，期望：
   - `宿主 / surface` = `desktop`
   - **没有** `app.asar 还在。补丁写在解开目录，当前进程读不到` 这一行
   - `补丁 / patches: N/M applied, 0 pending`

## 已知会看到但不用管的

- `66/72`（或 `74/72` 这类按文件计数的口径差异）：有 6 条是本版宿主演进导致的 `na / skipped / missing_file`，明细见 `docs/踩坑记录.md` 第 5 条，不影响功能和对话。
- 首次进「红队模式」仍可能弹环境适配页：本包已写入 `~/.dsh/redteam/config.json` 的 `envAdaptSkip: true`（若该文件原本不存在）。想真配工具时在界面里改回来即可。

## 卸载 / 回滚

- **卸载插件**：Harness 里进「清洗」页点「卸载」。它会先还原宿主文件，再删插件、删注入文件、清红队预设。
- **只回滚宿主文件**：点「还原」。插件保留，随时能再装回来。
- **想回到官方密封包形态**（彻底不留解包目录）：

```powershell
$r = "$env:LOCALAPPDATA\Programs\DeepSeek Harness\resources"
Move-Item "$r\app.asar.bak" "$r\app.asar"     # 前提：插件已卸载/还原
```

`resources\app` 目录留着无害（Electron 优先读 `app.asar`），删了下次装又得重新解包。

## 重要

- 本包是 **Windows 专用**。Linux/macOS 上 `app.asar` 的结构、进程模型都不同，脚本不适用。
- 包里的插件是 **1.1.71 打补丁版，不是作者官方新版**。作者后续发版若已自行修复这些点，直接换官方包更合适。
- 官方自动更新会在 `resources` 下写出新的 `app.asar`，届时清洗失效 —— 重新跑一次 `install.ps1` 即可。
- **重新打包 `payload/plugin/dsh-purge-1.1.71-fixed.tgz` 必须用 `tar --format=pax`**。包里有 2 个中文文件名，GNU tar 默认格式不带 UTF-8 标记，Windows 的 `tar.exe` 会解出乱码并报 `Invalid empty pathname`，安装当场失败。见 `docs/踩坑记录.md` 第 9 条。
