---
name: release
description: kira 发版：核查状态、更新版本与日志/README，提交打标推送并核验 GitHub Actions 构建与 Release。
argument-hint: "[版本号或续发说明]"
disable-model-invocation: true
---

# kira 发布

本 skill 是项目发布流程的统一入口。原则：**安全校验不省，繁琐多轮审批全砍**——只在版本号或渠道尚未明确时做一次轻量确认；一旦用户已明确版本/渠道或直接要求发版，即可一站式完成核查、更新文档、提交、打标、推送与构建核验，不再中途反复打断要求二次审查或三次批准。

## 1. 明确版本与渠道（最多一次确认）

- 核查当前 `pubspec.yaml`、当前分支、`git fetch origin --tags` 后的最新标签与相关 workflow（注意 `release.yml` 正式版会自动将 `arm64-v8a` APK 与日志同步到固定 `CI` 预发布，通常无需另发独立 beta）。
- 若用户尚未指定目标版本号或渠道，调用一次 `ask_question`（推荐合理的新标签放在首位）确认版本与渠道。
- 若用户已在请求中明确给出版本号/渠道或直接要求发版，直接跳过询问进入执行。

## 2. 核查与发布准备

1. **状态与环境校验**：
   - 核对本地 Flutter 版本、`.flutter-version` 与 `.github/actions/setup-flutter` 一致。
   - 检查工作区干净或仅包含本次待发布改动；无关未提交内容先停下说明，不擅自 stash/reset。
   - 校验目标标签格式 `^v\d+\.\d+\.\d+(-[\w.]+)?$` 且远端尚不存在（不覆盖已发布标签）。
   - 执行 `git diff --exit-code -- pubspec.lock`、`flutter analyze --no-pub` 与本次改动相关的测试（全量测试仅在用户明确要求时运行）。任何检查失败即停止发版并报告。
2. **版本号与文档同步**：
   - 正式版更新 `pubspec.yaml` 版本主体为目标版本，且保证 `+NNN`（`versionCode`）严格单调递增（浅克隆环境下不可用 `git rev-list --count HEAD` 倒退构建号，应基于既有 `+NNN` 递增；若本地启用了 Windows pre-commit hook 且为完整克隆，以 hook 递增结果为准）。
   - 更新 `docs/CHANGELOG.md`：以「上一个正式版标签 → 本次目标代码」为基线，按 `fix → feat → style → perf` 提炼本次用户可见改动，整体覆盖 `docs/CHANGELOG.md`（不追加历史）。
   - 正式版同步更新 `README.md` 中的新特性说明（如有用户可见核心特性变更）。

## 3. 提交、打标与推送

1. 暂存本次发布准备文件，提交 `🚀 chore: release <tag>`（确保工作区随后干净）。
2. 在最终 `main` 提交上创建 annotated tag：`git tag -a <tag> -m "Release <tag>"`。
3. 推送前核实远端分支未领先、标签尚不存在、标签解引用等于当前 `HEAD`，使用 `git push --atomic origin main <tag>` 原子推送。推送失败保留真实报错，不强制推送、不盲重试。

## 4. 触发构建与发布核验

推送标签不等于成品已发布，且通过 GitHub App / 受限 OAuth 凭证推送标签时，GitHub Actions 往往不会自动触发 `push: tags` 事件（本仓库常规发版需显式 `workflow_dispatch`）。必须按以下顺序触发并跟踪验证：

1. **检查自动触发并按需显式触发**：
   - 推送后等待约 5~10 秒，按目标提交完整 SHA（`git rev-parse HEAD`）或标签名查询对应 workflow 是否已有新 run 生成。
   - 若未检测到自动触发的 run，立即显式通过 `workflow_dispatch` 拉起构建，不再盲等或误判为“已自动发包”：
     - 正式版：`gh workflow run release.yml --ref main -f tag_name=<tag>`
     - Beta 预发布：`gh workflow run build-ci.yml --ref <tag>`
   - 注意：`workflow_dispatch` 拉起的 `release.yml` 其 `headBranch` 为 `main` 而非 `<tag>`，定位 `run-id` 时应以 `headSha == <HEAD_SHA>` 为准。
2. 获取触发的 workflow run ID、URL，后台运行 `gh run watch <run-id> --exit-status` 等待完成。
3. 构建失败时直接报告失败 job 与真实报错日志，不谎称成功。
4. 正式版构建成功后，核对：
   - GitHub Release 非 draft、非 prerelease，包含单一 Android `arm64-v8a` 安装包（不再发布 `armeabi-v7a` / `x86_64`）及 `release.json`；
   - Release 正文与 `docs/CHANGELOG.md` 一致；
   - `sync-ci-release` 已将对应 build number 的 `arm64-v8a` APK 与日志同步至固定 `CI` 预发布。
5. 交付时明确汇报：**commit 短 SHA、版本号/标签、本次核心改动摘要、Release 链接与构建产物状态**。

## 续发与补救

- **已推送/Actions 已启动**：已推送标签保持不可变，不删标重打。
- **仅正文遗漏**：补交 `main` 上的 `docs/CHANGELOG.md`，等原构建完成后用 `gh release edit <tag> --notes-file docs/CHANGELOG.md` 同步并核验，不为改文案重复触发构建。
